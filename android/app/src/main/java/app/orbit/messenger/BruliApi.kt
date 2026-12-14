package app.orbit.messenger

import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.util.concurrent.TimeUnit

data class BgSession(
    val accessToken: String,
    val refreshToken: String,
    val userId: String,
    val internalId: Long
)

object BruliApi {
    private val http = OkHttpClient.Builder()
        .connectTimeout(20, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .writeTimeout(30, TimeUnit.SECONDS)
        .build()
    private val jsonType = "application/json; charset=utf-8".toMediaType()
    private val baseUrl get() = BuildConfig.SUPABASE_URL.trimEnd('/')
    private val apiKey get() = BuildConfig.SUPABASE_PUBLISHABLE_KEY

    private fun checkConfig() {
        if (baseUrl.isBlank() || apiKey.isBlank()) {
            throw IOException("Не задан публичный ключ Supabase. Он будет добавлен в конфигурацию сборки BruliGram.")
        }
    }

    private fun execute(
        url: String,
        method: String,
        payload: JSONObject? = null,
        token: String? = null,
        prefer: String? = null
    ): String {
        checkConfig()
        val builder = Request.Builder().url(url)
            .header("apikey", apiKey)
            .header("Accept", "application/json")
        if (token != null) builder.header("Authorization", "Bearer $token")
        if (prefer != null) builder.header("Prefer", prefer)
        val body = payload?.toString()?.toRequestBody(jsonType)
        when (method) {
            "POST" -> builder.post(body ?: "{}".toRequestBody(jsonType))
            "PATCH" -> builder.patch(body ?: "{}".toRequestBody(jsonType))
            "DELETE" -> builder.delete(body)
            else -> builder.get()
        }
        http.newCall(builder.build()).execute().use { response ->
            val text = response.body?.string().orEmpty()
            if (!response.isSuccessful) {
                val detail = try { JSONObject(text).optString("message").ifBlank { JSONObject(text).optString("msg") } } catch (_: Exception) { text }
                throw IOException(detail.ifBlank { "Supabase вернул ошибку ${response.code}" })
            }
            return text
        }
    }

    private fun auth(path: String, payload: JSONObject): JSONObject =
        JSONObject(execute("$baseUrl/auth/v1/$path", "POST", payload))

    fun signUp(email: String, password: String, username: String): BgSession {
        require(username.matches(Regex("^[a-z][a-z0-9_]{2,31}$"))) {
            "Username: 3–32 символа, латиница, цифры и _, первый символ — буква."
        }
        val payload = JSONObject()
            .put("email", email)
            .put("password", password)
            .put("data", JSONObject().put("login", username).put("name", username))
        val signupResponse = auth("signup", payload)
        // When Supabase creates the Auth user but omits a session, try a password
        // sign-in immediately. This handles an already-created account response
        // and avoids telling users to toggle Confirm email when it is already off.
        if (signupResponse.optString("access_token").isBlank()) {
            val user = signupResponse.optJSONObject("user") ?: signupResponse.takeIf { it.has("id") }
            if (user?.optString("id").isNullOrBlank()) {
                val detail = signupResponse.optString("msg").ifBlank { signupResponse.optString("message") }
                throw IOException(detail.ifBlank { "Supabase не вернул данные созданного пользователя." })
            }
            return try {
                signIn(email, password)
            } catch (loginError: Exception) {
                throw IOException(
                    "Аккаунт создан в Supabase, но сессия не выдана и автоматический вход не прошёл. " +
                        "Проверь Auth → Users и журналы Auth. Причина входа: ${loginError.message ?: "неизвестная ошибка"}",
                    loginError
                )
            }
        }
        return session(signupResponse)
    }

    fun signIn(email: String, password: String): BgSession =
        session(auth("token?grant_type=password", JSONObject().put("email", email).put("password", password)))

    fun restoreSession(refreshToken: String): BgSession =
        session(auth("token?grant_type=refresh_token", JSONObject().put("refresh_token", refreshToken)))

    private fun session(data: JSONObject): BgSession {
        val token = data.optString("access_token").trim()
        // GoTrue may return either AuthResponse { user: {...}, access_token: ... }
        // or a flat User object when email confirmation is required.
        val user = data.optJSONObject("user") ?: data.takeIf { it.has("id") }
        val userId = user?.optString("id").orEmpty()
        if (userId.isBlank()) {
            val detail = data.optString("msg").ifBlank { data.optString("message") }
            throw IOException(detail.ifBlank { "Supabase ответил без объекта пользователя. Проверь URL и Publishable key проекта." })
        }
        if (token.isBlank()) {
            throw IOException("Supabase создал пользователя, но не выдал сессию. Проверь статус аккаунта в Authentication → Users и журналы Supabase Auth. Если аккаунт уже создан, попробуй войти с тем же email и паролем.")
        }
        val temporary = BgSession(token, data.optString("refresh_token"), userId, -1L)
        val profile = profile(temporary)
        val id = profile?.optLong("id", -1L) ?: -1L
        if (id <= 0) throw IOException("Вход в Supabase успешен, но профиль BruliGram не найден. Проверь, что обе миграции применены в этом же Supabase-проекте.")
        return temporary.copy(internalId = id)
    }

    private fun url(table: String, params: List<Pair<String, String>>): String {
        val builder = "$baseUrl/rest/v1/$table".toHttpUrl().newBuilder()
        params.forEach { (key, value) -> builder.addQueryParameter(key, value) }
        return builder.build().toString()
    }

    private fun rows(text: String): List<JSONObject> {
        val array = JSONArray(text)
        return (0 until array.length()).mapNotNull { array.optJSONObject(it) }
    }

    private fun get(table: String, session: BgSession, vararg params: Pair<String, String>): List<JSONObject> =
        rows(execute(url(table, params.toList()), "GET", token = session.accessToken))

    private fun post(table: String, session: BgSession, payload: JSONObject): List<JSONObject> =
        rows(execute(url(table, listOf("select" to "*")), "POST", payload, session.accessToken, "return=representation"))

    fun touchPresence(session: BgSession) {
        rpc(session, "touch_bruligram_presence", JSONObject())
    }

    fun profile(session: BgSession): JSONObject? {
        val result = rows(execute(
            url("users", listOf("supabase_uid" to "eq.${session.userId}", "select" to "id,login,name,bio,avatar,stars,verified,email,supabase_uid")),
            "GET", token = session.accessToken
        )).firstOrNull() ?: return null
        val id = result.optLong("id")
        val roles = get("admin_roles", session, "user_id" to "eq.$id", "select" to "role")
        result.put("admin_role", roles.firstOrNull()?.optString("role").orEmpty())
        return result
    }

    fun publicProfile(session: BgSession, userId: Long): JSONObject? {
        if (userId <= 0) return null
        val user = get("users", session, "id" to "eq.$userId",
            "select" to "id,login,name,bio,avatar,verified").firstOrNull() ?: return null
        val gifts = get("gifts", session, "owner" to "eq.$userId",
            "hidden" to "eq.false", "select" to "*", "order" to "pinned.desc,id.desc")
        user.put("gifts", JSONArray().apply { gifts.forEach { put(it) } })
        return user
    }

    fun chats(session: BgSession): List<JSONObject> {
        val rows = get(
            "members", session,
            "user_id" to "eq.${session.internalId}",
            "select" to "chat_id,role,pinned,muted,archived,chats(id,type,title,about,avatar,owner,username,created)",
            "order" to "chat_id.desc"
        )
        return rows.mapNotNull { row ->
            row.optJSONObject("chats")?.apply {
                put("_role", row.optString("role"))
                put("_pinned", row.optInt("pinned"))
                put("_muted", row.optInt("muted"))
                put("_archived", row.optInt("archived"))
                put("_last_read", row.optLong("last_read"))
            }
        }
    }

    fun chatMembers(session: BgSession, chatId: Long): List<JSONObject> =
        get("members", session, "chat_id" to "eq.$chatId",
            "select" to "user_id,role,users(id,login,name,verified)", "order" to "role.asc,user_id.asc")

    fun addChatMember(session: BgSession, chatId: Long, username: String) {
        val login = username.removePrefix("@").trim().lowercase()
        val user = get("users", session, "login" to "eq.$login", "select" to "id").firstOrNull()
            ?: throw IOException("Пользователь не найден")
        post("members", session, JSONObject().put("chat_id", chatId).put("user_id", user.optLong("id")).put("role", "member"))
    }

    fun setChatMemberRole(session: BgSession, chatId: Long, userId: Long, role: String) {
        rpc(session, "set_chat_member_role", JSONObject()
            .put("p_chat_id", chatId).put("p_target_user_id", userId).put("p_role", role))
    }

    fun removeChatMember(session: BgSession, chatId: Long, userId: Long) {
        execute(url("members", listOf("chat_id" to "eq.$chatId", "user_id" to "eq.$userId")),
            "DELETE", token = session.accessToken)
    }

    fun setChatFlag(session: BgSession, chatId: Long, flag: String, enabled: Boolean) {
        require(flag in setOf("pinned","muted","archived"))
        execute(url("members", listOf("chat_id" to "eq.$chatId", "user_id" to "eq.${session.internalId}")),
            "PATCH", JSONObject().put(flag, if (enabled) 1 else 0), session.accessToken, "return=minimal")
    }

    fun messages(session: BgSession, chatId: Long): List<JSONObject> =
        get("messages", session, "chat_id" to "eq.$chatId", "select" to "id,chat_id,sender,kind,text,file_id,reply_to,fwd,edited,created,pinned,extra,files(name,mime,size),reactions(user_id,emoji)", "order" to "id.desc", "limit" to "100")

    fun createChat(session: BgSession, type: String, title: String, about: String, username: String?): JSONObject {
        require(type == "group" || type == "channel") { "Неверный тип чата" }
        val payload = JSONObject()
            .put("type", type).put("title", title.take(64)).put("about", about.take(500))
            .put("owner", session.internalId).put("created", System.currentTimeMillis() / 1000)
        if (!username.isNullOrBlank()) payload.put("username", username.lowercase())
        val chat = post("chats", session, payload).firstOrNull() ?: throw IOException("Не удалось создать чат")
        post("members", session, JSONObject().put("chat_id", chat.optLong("id")).put("user_id", session.internalId).put("role", "owner"))
        return chat
    }

    fun searchPublicChannels(session: BgSession, query: String): List<JSONObject> {
        val params = mutableListOf(
            "select" to "id,type,title,about,username,owner,created",
            "type" to "eq.channel",
            "username" to "not.is.null",
            "limit" to "30",
            "order" to "created.desc"
        )
        if (query.trim().length >= 2) params.add("or" to "(title.ilike.*${query.trim()}*,username.ilike.*${query.trim().removePrefix("@")}*)")
        return get("chats", session, *params.toTypedArray())
    }

    fun joinChat(session: BgSession, chatId: Long) {
        post("members", session, JSONObject().put("chat_id", chatId).put("user_id", session.internalId).put("role", "member"))
    }

    fun leaveChat(session: BgSession, chatId: Long) {
        execute(url("members", listOf("chat_id" to "eq.$chatId", "user_id" to "eq.${session.internalId}")), "DELETE", token = session.accessToken)
    }

    fun sendMessage(session: BgSession, chatId: Long, text: String, replyTo: Long? = null) {
        val payload = JSONObject()
            .put("chat_id", chatId).put("sender", session.internalId)
            .put("kind", "text").put("text", text).put("created", System.currentTimeMillis() / 1000)
            .put("extra", "{}")
        if (replyTo != null) payload.put("reply_to", replyTo)
        post("messages", session, payload)
    }

    fun markRead(session: BgSession, chatId: Long, messageId: Long) {
        execute(url("members", listOf("chat_id" to "eq.$chatId", "user_id" to "eq.${session.internalId}")),
            "PATCH", JSONObject().put("last_read", messageId), session.accessToken, "return=minimal")
    }

    fun hideMessage(session: BgSession, messageId: Long) {
        post("hidden", session, JSONObject().put("message_id", messageId).put("user_id", session.internalId))
    }

    fun forwardMessage(session: BgSession, source: JSONObject, targetChatId: Long) {
        val senderName = get("users", session, "id" to "eq.${source.optLong("sender")}", "select" to "name").firstOrNull()?.optString("name").orEmpty()
        val payload = JSONObject()
            .put("chat_id", targetChatId).put("sender", session.internalId)
            .put("kind", source.optString("kind")).put("text", source.optString("text"))
            .put("fwd", senderName).put("created", System.currentTimeMillis() / 1000)
            .put("extra", source.optString("extra", "{}"))
        if (source.optLong("file_id") > 0) payload.put("file_id", source.optLong("file_id"))
        post("messages", session, payload)
    }

    fun sendSticker(session: BgSession, chatId: Long, sticker: Int) {
        require(sticker in 0..11)
        post("messages", session, JSONObject()
            .put("chat_id", chatId).put("sender", session.internalId)
            .put("kind", "sticker").put("text", "")
            .put("created", System.currentTimeMillis() / 1000)
            .put("extra", JSONObject().put("sticker", sticker).toString()))
    }

    fun sendPoll(session: BgSession, chatId: Long, question: String, options: List<String>) {
        require(question.isNotBlank() && options.size in 2..10 && options.all { it.isNotBlank() && it.length <= 100 }) { "Опрос: вопрос и 2–10 вариантов" }
        val extra = JSONObject().put("options", JSONArray(options.map { it.trim() }))
        post("messages", session, JSONObject()
            .put("chat_id", chatId).put("sender", session.internalId)
            .put("kind", "poll").put("text", question.trim().take(4096))
            .put("created", System.currentTimeMillis() / 1000).put("extra", extra.toString()))
    }

    fun votePoll(session: BgSession, messageId: Long, option: Int) {
        execute(url("votes", listOf("message_id" to "eq.$messageId", "user_id" to "eq.${session.internalId}")),
            "DELETE", token = session.accessToken)
        post("votes", session, JSONObject().put("message_id", messageId).put("user_id", session.internalId).put("option", option))
    }

    fun editMessage(session: BgSession, messageId: Long, text: String) {
        execute(url("messages", listOf("id" to "eq.$messageId")), "PATCH",
            JSONObject().put("text", text.take(4096)).put("edited", System.currentTimeMillis() / 1000),
            session.accessToken, "return=minimal")
    }

    fun deleteMessage(session: BgSession, messageId: Long) {
        execute(url("messages", listOf("id" to "eq.$messageId")), "DELETE", token = session.accessToken)
    }

    fun pinMessage(session: BgSession, messageId: Long, pinned: Boolean) {
        rpc(session, "pin_message", JSONObject().put("p_message_id", messageId).put("p_on", pinned))
    }

    fun reactMessage(session: BgSession, messageId: Long, emoji: String) {
        val old = get("reactions", session, "message_id" to "eq.$messageId", "user_id" to "eq.${session.internalId}", "select" to "emoji").firstOrNull()?.optString("emoji")
        execute(url("reactions", listOf("message_id" to "eq.$messageId", "user_id" to "eq.${session.internalId}")),
            "DELETE", token = session.accessToken)
        if (old != emoji) post("reactions", session, JSONObject().put("message_id", messageId).put("user_id", session.internalId).put("emoji", emoji))
    }

    fun uploadFile(session: BgSession, bytes: ByteArray, name: String, mime: String): Long {
        require(bytes.isNotEmpty() && bytes.size <= 25 * 1024 * 1024) { "Файл должен быть от 1 байта до 25 МБ" }
        val objectName = java.util.UUID.randomUUID().toString().replace("-", "")
        val objectPath = "${session.internalId}/$objectName"
        val request = Request.Builder()
            .url("$baseUrl/storage/v1/object/bruligram-media/$objectPath")
            .header("apikey", apiKey)
            .header("Authorization", "Bearer ${session.accessToken}")
            .header("Content-Type", mime)
            .post(bytes.toRequestBody(mime.toMediaType()))
            .build()
        http.newCall(request).execute().use { response ->
            if (!response.isSuccessful) throw IOException("Не удалось загрузить файл в Supabase Storage: ${response.code}")
        }
        val row = post("files", session, JSONObject()
            .put("owner", session.internalId).put("name", name.take(128))
            .put("mime", mime).put("size", bytes.size).put("path", objectPath)).firstOrNull()
            ?: throw IOException("Файл загружен, но запись не создана")
        return row.optLong("id")
    }

    fun downloadFile(session: BgSession, fileId: Long): ByteArray {
        val file = get("files", session, "id" to "eq.$fileId", "select" to "name,mime,path").firstOrNull()
            ?: throw IOException("Файл не найден или нет доступа")
        val path = file.optString("path")
        val encoded = path.split("/").joinToString("/") { java.net.URLEncoder.encode(it, "UTF-8").replace("+", "%20") }
        val request = Request.Builder()
            .url("$baseUrl/storage/v1/object/authenticated/bruligram-media/$encoded")
            .header("apikey", apiKey)
            .header("Authorization", "Bearer ${session.accessToken}")
            .get().build()
        http.newCall(request).execute().use { response ->
            if (!response.isSuccessful) throw IOException("Не удалось скачать файл: ${response.code}")
            return response.body?.bytes() ?: throw IOException("Пустой файл")
        }
    }

    fun sendFileMessage(session: BgSession, chatId: Long, fileId: Long, mime: String, caption: String = "") {
        val kind = when {
            mime.startsWith("image/") -> "photo"
            mime.startsWith("video/") -> "video"
            mime.startsWith("audio/") -> "voice"
            else -> "file"
        }
        post("messages", session, JSONObject()
            .put("chat_id", chatId).put("sender", session.internalId)
            .put("kind", kind).put("text", caption.take(4096))
            .put("file_id", fileId).put("created", System.currentTimeMillis() / 1000)
            .put("extra", "{}"))
    }

    fun searchUsers(session: BgSession, query: String): List<JSONObject> {
        val q = query.removePrefix("@").trim()
        if (q.length < 2) return emptyList()
        return get(
            "users", session,
            "select" to "id,login,name,bio,avatar,verified",
            "or" to "(login.ilike.*$q*,name.ilike.*$q*)",
            "limit" to "30",
            "order" to "login.asc"
        ).filter { it.optLong("id") != session.internalId }
    }

    fun openPrivate(session: BgSession, otherUserId: Long): JSONObject {
        val response = execute(
            url("rpc/open_private_chat", emptyList()), "POST",
            JSONObject().put("p_other_user_id", otherUserId), session.accessToken
        )
        val id = try { JSONObject(response).optLong("open_private_chat") } catch (_: Exception) { response.trim().trim('"').toLongOrNull() ?: -1L }
        if (id <= 0) throw IOException("Не удалось создать личный чат")
        return JSONObject().put("id", id).put("type", "private").put("title", "Личный чат")
    }

    fun updateProfile(session: BgSession, name: String, bio: String): JSONObject {
        execute(
            url("users", listOf("id" to "eq.${session.internalId}", "select" to "*")),
            "PATCH", JSONObject().put("name", name.take(64)).put("bio", bio.take(500)),
            session.accessToken, "return=representation"
        )
        return profile(session) ?: throw IOException("Профиль не найден")
    }

    fun stories(session: BgSession): List<JSONObject> =
        get("stories", session, "created" to "gt.${System.currentTimeMillis() / 1000 - 86400}",
            "select" to "id,user_id,file_id,caption,created,users(name,login),files(name,mime,size)",
            "order" to "created.desc", "limit" to "100")

    fun addStory(session: BgSession, fileId: Long, caption: String) {
        post("stories", session, JSONObject().put("user_id", session.internalId)
            .put("file_id", fileId).put("caption", caption.take(300))
            .put("created", System.currentTimeMillis() / 1000))
    }

    fun viewStory(session: BgSession, storyId: Long) {
        execute(url("story_views", listOf("on_conflict" to "story_id,user_id")), "POST",
            JSONObject().put("story_id", storyId).put("user_id", session.internalId),
            session.accessToken, "resolution=merge-duplicates,return=minimal")
    }

    fun deleteStory(session: BgSession, storyId: Long) {
        execute(url("stories", listOf("id" to "eq.$storyId")), "DELETE", token = session.accessToken)
    }

    fun nameMarket(session: BgSession): List<JSONObject> {
        rpc(session, "settle_name_auctions", JSONObject())
        return get("names", session, "price" to "not.is.null", "select" to "*", "order" to "price.asc", "limit" to "100")
    }

    fun myNames(session: BgSession): List<JSONObject> =
        get("names", session, "owner" to "eq.${session.internalId}", "select" to "*", "order" to "id.desc")

    fun mintName(session: BgSession, value: String) {
        rpc(session, "mint_name", JSONObject().put("p_value", value))
    }

    fun buyName(session: BgSession, id: Long, price: Long) {
        rpc(session, "buy_name", JSONObject().put("p_id", id).put("p_expected_price", price))
    }

    fun bidName(session: BgSession, id: Long, amount: Long) {
        rpc(session, "bid_name", JSONObject().put("p_id", id).put("p_amount", amount))
    }

    fun setNameSale(session: BgSession, id: Long, price: Long?, auctionHours: Int? = null) {
        val payload = JSONObject().put("p_id", id).put("p_price", price ?: JSONObject.NULL)
        if (auctionHours != null) payload.put("p_auction_hours", auctionHours)
        else payload.put("p_auction_hours", JSONObject.NULL)
        rpc(session, "set_name_sale", payload)
    }

    fun toggleName(session: BgSession, id: Long, active: Boolean) {
        rpc(session, "toggle_name", JSONObject().put("p_id", id).put("p_on", active))
    }

    fun updateAvatar(session: BgSession, fileId: Long) {
        execute(url("users", listOf("id" to "eq.${session.internalId}")), "PATCH",
            JSONObject().put("avatar", fileId), session.accessToken, "return=minimal")
    }

    fun sendRegularGift(session: BgSession, target: Long, kind: String, note: String, anonymous: Boolean) {
        rpc(session, "send_regular_gift", JSONObject()
            .put("p_target_user_id", target).put("p_kind", kind)
            .put("p_note", note.take(128)).put("p_anonymous", anonymous))
    }

    fun transferGift(session: BgSession, giftId: Long, targetUsername: String) {
        val username = targetUsername.removePrefix("@").trim().lowercase()
        val target = get("users", session, "login" to "eq.$username", "select" to "id").firstOrNull()
            ?: throw IOException("Пользователь не найден")
        rpc(session, "transfer_gift", JSONObject().put("p_gift_id", giftId).put("p_target_user_id", target.optLong("id")))
    }

    fun convertGift(session: BgSession, giftId: Long) {
        rpc(session, "convert_regular_gift", JSONObject().put("p_gift_id", giftId))
    }

    fun transactions(session: BgSession): List<JSONObject> =
        get("tx", session, "user_id" to "eq.${session.internalId}",
            "select" to "id,delta,reason,created", "order" to "id.desc", "limit" to "50")

    fun giftById(session: BgSession, giftId: Long): JSONObject? =
        get("gifts", session, "id" to "eq.$giftId", "select" to "*").firstOrNull()

    fun collection(session: BgSession): List<JSONObject> =
        get("gifts", session, "owner" to "eq.${session.internalId}", "select" to "*", "order" to "id.desc")

    fun market(session: BgSession): List<JSONObject> =
        get("gifts", session, "price" to "gt.0", "select" to "*", "order" to "id.desc", "limit" to "100")

    fun shop(session: BgSession): List<JSONObject> =
        get("gift_catalog", session, "select" to "*", "order" to "base_price.asc")

    fun purchaseOfficialNft(session: BgSession, kind: String) {
        rpc(session, "purchase_official_nft", JSONObject().put("p_kind", kind))
    }

    fun buyMarketGift(session: BgSession, giftId: Long) {
        rpc(session, "buy_gift", JSONObject().put("p_gift_id", giftId))
    }

    fun listGift(session: BgSession, giftId: Long, price: Long?) {
        rpc(session, "list_gift_for_sale", JSONObject().put("p_gift_id", giftId).put("p_price", price ?: JSONObject.NULL))
    }

    fun upgradeGift(session: BgSession, giftId: Long) {
        rpc(session, "upgrade_gift_to_nft", JSONObject().put("p_gift_id", giftId))
    }

    fun setGiftFlag(session: BgSession, giftId: Long, flag: String, enabled: Boolean) {
        rpc(session, "set_gift_flag", JSONObject().put("p_gift_id", giftId).put("p_flag", flag).put("p_enabled", enabled))
    }

    fun claimDaily(session: BgSession) {
        rpc(session, "claim_daily_bruli", JSONObject())
    }

    private fun rpc(session: BgSession, function: String, payload: JSONObject): String =
        execute(url("rpc/$function", emptyList()), "POST", payload, session.accessToken)

    fun adminUsers(session: BgSession, query: String): List<JSONObject> {
        val q = query.trim()
        if (q.length < 2) return emptyList()
        return get("users", session, "select" to "id,login,name,stars,verified", "or" to "(login.ilike.*$q*,name.ilike.*$q*)", "limit" to "50").map { user ->
            val id = user.optLong("id")
            user.put("admin_role", get("admin_roles", session, "user_id" to "eq.$id", "select" to "role").firstOrNull()?.optString("role").orEmpty())
            val freeze = get("freezes", session, "user_id" to "eq.$id", "select" to "reason,expires").firstOrNull()
            user.put("frozen", freeze != null && (freeze.isNull("expires") || freeze.optLong("expires") > System.currentTimeMillis() / 1000))
            user.put("freeze_reason", freeze?.optString("reason").orEmpty())
            val badges = get("user_badges", session, "user_id" to "eq.$id", "select" to "badge").map { it.optString("badge") }
            user.put("badges", JSONArray(badges))
            user
        }
    }

    fun adminSetRole(session: BgSession, target: Long, role: String) {
        rpc(session, "admin_set_role", JSONObject().put("p_target", target).put("p_role", role))
    }

    fun adminFreeze(session: BgSession, target: Long, reason: String, duration: Long?) {
        val payload = JSONObject().put("p_target", target).put("p_reason", reason)
        if (duration != null) payload.put("p_duration", duration)
        rpc(session, "admin_freeze_user", payload)
    }

    fun adminUnfreeze(session: BgSession, target: Long) {
        rpc(session, "admin_unfreeze_user", JSONObject().put("p_target", target))
    }

    fun adminAdjust(session: BgSession, target: Long, amount: Long, action: String) {
        rpc(session, "admin_adjust_stars", JSONObject().put("p_target", target).put("p_amount", amount).put("p_action", action))
    }

    fun adminVerify(session: BgSession, target: Long, verified: Boolean) {
        rpc(session, "admin_set_verified", JSONObject().put("p_target", target).put("p_verified", verified))
    }

    fun adminMintGift(session: BgSession, target: Long, kind: String = "star", model: Int = 0, backdrop: Int = 3, symbol: Int = 5) {
        rpc(session, "admin_mint_gift", JSONObject()
            .put("p_target", target).put("p_kind", kind)
            .put("p_model", model).put("p_backdrop", backdrop).put("p_symbol", symbol))
    }

    fun adminBadge(session: BgSession, target: Long, badge: String, remove: Boolean = false) {
        rpc(session, "admin_set_badge", JSONObject().put("p_target", target).put("p_badge", badge).put("p_remove", remove))
    }

    fun adminAudit(session: BgSession): List<JSONObject> =
        get("audit_log", session, "select" to "id,actor,action,target,details,created", "order" to "id.desc", "limit" to "100")
}
