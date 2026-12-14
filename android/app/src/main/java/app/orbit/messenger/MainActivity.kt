package app.orbit.messenger

import android.os.Bundle
import android.content.Context
import android.net.Uri
import android.graphics.BitmapFactory
import android.media.MediaRecorder
import android.media.MediaPlayer
import android.Manifest
import android.content.pm.PackageManager
import java.io.File
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

private val Bg = Color(0xFF0E1420)
private val Panel = Color(0xFF171F2E)
private val Soft = Color(0xFF222C3F)
private val Ink = Color(0xFFE9EEF7)
private val Dim = Color(0xFF8B98AE)
private val Accent = Color(0xFF6C7BFF)
private val Mine = Color(0xFF3D47A8)

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.statusBarColor = android.graphics.Color.rgb(14, 20, 32)
        window.navigationBarColor = android.graphics.Color.rgb(14, 20, 32)
        setContent { BruliGramApp() }
    }
}

@Composable
private fun BruliGramApp() {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val prefs = remember { context.getSharedPreferences("bruligram_auth", Context.MODE_PRIVATE) }
    var session by remember { mutableStateOf<BgSession?>(null) }
    var profile by remember { mutableStateOf<JSONObject?>(null) }
    var error by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }

    LaunchedEffect(Unit) {
        val refreshToken = prefs.getString("refresh_token", null)
        if (!refreshToken.isNullOrBlank()) {
            busy = true
            try {
                val restored = withContext(Dispatchers.IO) { BruliApi.restoreSession(refreshToken) }
                session = restored
                profile = withContext(Dispatchers.IO) { BruliApi.profile(restored) }
                prefs.edit().putString("refresh_token", restored.refreshToken).apply()
            } catch (_: Exception) {
                prefs.edit().clear().apply()
            } finally { busy = false }
        }
    }

    MaterialTheme(
        colorScheme = darkColorScheme(
            primary = Accent, background = Bg, surface = Panel,
            onBackground = Ink, onSurface = Ink, secondary = Dim
        )
    ) {
        if (session == null) {
            AuthScreen(
                busy = busy,
                error = error,
                onAuth = { email, password, username, register ->
                    busy = true
                    error = ""
                    scope.launch {
                        try {
                            val newSession = withContext(Dispatchers.IO) {
                                if (register) BruliApi.signUp(email, password, username)
                                else BruliApi.signIn(email, password)
                            }
                            session = newSession
                            prefs.edit().putString("refresh_token", newSession.refreshToken).apply()
                            profile = withContext(Dispatchers.IO) { BruliApi.profile(newSession) }
                        } catch (e: Exception) {
                            error = e.message ?: "Не удалось войти"
                        } finally { busy = false }
                    }
                }
            )
        } else {
            MainShell(
                session = session!!,
                profile = profile,
                onProfile = { profile = it },
                onLogout = { prefs.edit().clear().apply(); session = null; profile = null }
            )
        }
    }
}

@Composable
private fun AuthScreen(
    busy: Boolean,
    error: String,
    onAuth: (String, String, String, Boolean) -> Unit
) {
    var register by remember { mutableStateOf(false) }
    var email by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var username by remember { mutableStateOf("") }
    Box(Modifier.fillMaxSize().background(Bg).padding(24.dp), contentAlignment = Alignment.Center) {
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Text("B", color = Accent, fontSize = 68.sp, fontWeight = FontWeight.Black)
            Text("BRULIGRAM", color = Ink, fontSize = 25.sp, fontWeight = FontWeight.Bold)
            Text("Твои чаты. Твоя коллекция.", color = Dim)
            Spacer(Modifier.height(12.dp))
            if (register) BgField(username, { username = it.lowercase().filter { ch -> ch.isLetterOrDigit() || ch == '_' }.take(32) }, "Уникальный username")
            if (register) Text("3–32 символа: латиница, цифры и _, первая буква", color = Dim, fontSize = 10.sp)
            BgField(email, { email = it }, "Электронная почта")
            BgField(password, { password = it }, "Пароль", secret = true)
            if (error.isNotBlank()) Text(error, color = Color(0xFFFF7185), fontSize = 13.sp)
            Button(
                onClick = { onAuth(email.trim(), password, username.trim().lowercase(), register) },
                enabled = !busy && email.isNotBlank() && password.length >= 8 && (!register || username.matches(Regex("^[a-z][a-z0-9_]{2,31}$"))),
                modifier = Modifier.fillMaxWidth().height(52.dp),
                colors = ButtonDefaults.buttonColors(containerColor = Accent)
            ) { Text(if (busy) "Подключение…" else if (register) "Создать аккаунт" else "Войти") }
            TextButton(onClick = { register = !register }) {
                Text(if (register) "Уже есть аккаунт? Войти" else "Нет аккаунта? Регистрация", color = Ink)
            }
            Text("Регистрация и вход через Supabase Auth", color = Dim, fontSize = 11.sp)
        }
    }
}

@Composable
private fun BgField(value: String, onChange: (String) -> Unit, label: String, secret: Boolean = false) {
    OutlinedTextField(
        value = value, onValueChange = onChange, label = { Text(label) },
        modifier = Modifier.fillMaxWidth(),
        singleLine = true,
        visualTransformation = if (secret) PasswordVisualTransformation() else androidx.compose.ui.text.input.VisualTransformation.None,
        colors = OutlinedTextFieldDefaults.colors(
            focusedBorderColor = Accent, unfocusedBorderColor = Soft,
            focusedTextColor = Ink, unfocusedTextColor = Ink,
            focusedLabelColor = Accent, unfocusedLabelColor = Dim,
            cursorColor = Accent
        )
    )
}

private enum class MainTab(val label: String, val symbol: String) {
    CHATS("Чаты", "◉"), SEARCH("Поиск", "⌕"), NFT("NFT", "◇"), NAMES("Имена", "@"), PROFILE("Профиль", "○"), ADMIN("Админ", "⚙")
}

@Composable
private fun MainShell(
    session: BgSession,
    profile: JSONObject?,
    onProfile: (JSONObject?) -> Unit,
    onLogout: () -> Unit
) {
    var tab by remember { mutableStateOf(MainTab.CHATS) }
    var selectedChat by remember { mutableStateOf<JSONObject?>(null) }
    var refresh by remember { mutableIntStateOf(0) }
    val isAdmin = profile?.optString("admin_role").let { it == "owner" || it == "admin" || it == "moderator" }
    val tabs = if (isAdmin) MainTab.entries else MainTab.entries.filter { it != MainTab.ADMIN }
    LaunchedEffect(session.userId) {
        while (true) {
            try { withContext(Dispatchers.IO) { BruliApi.touchPresence(session) } } catch (_: Exception) {}
            delay(30000)
        }
    }
    Column(Modifier.fillMaxSize().background(Bg)) {
        Row(
            Modifier.fillMaxWidth().background(Panel).padding(horizontal = 18.dp, vertical = 13.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text("BRULIGRAM", color = Ink, fontWeight = FontWeight.ExtraBold, fontSize = 18.sp)
            Spacer(Modifier.weight(1f))
            Text("✦ ${profile?.optLong("stars", 0L) ?: 0L}", color = Color(0xFFFFD36E), fontWeight = FontWeight.Bold)
        }
        Box(Modifier.weight(1f).fillMaxWidth()) {
            when {
                selectedChat != null -> ConversationScreen(session, selectedChat!!, onBack = { selectedChat = null })
                tab == MainTab.CHATS -> ChatListScreen(session, refresh) { selectedChat = it }
                tab == MainTab.SEARCH -> SearchScreen(session) { selectedChat = it }
                tab == MainTab.NFT -> NftScreen(session, refresh)
                tab == MainTab.NAMES -> NamesScreen(session)
                tab == MainTab.PROFILE -> ProfileScreen(session, profile, onProfile, onLogout)
                tab == MainTab.ADMIN -> AdminScreen(session)
            }
        }
        if (selectedChat == null) {
            NavigationBar(containerColor = Panel, contentColor = Ink) {
                tabs.forEach { item ->
                    NavigationBarItem(
                        selected = tab == item,
                        onClick = { tab = item; refresh++ },
                        icon = { Text(item.symbol, fontSize = 20.sp) },
                        label = { Text(item.label, fontSize = 10.sp) },
                        colors = NavigationBarItemDefaults.colors(selectedIconColor = Accent, selectedTextColor = Accent, indicatorColor = Soft)
                    )
                }
            }
        }
    }
}

@Composable
private fun ChatListScreen(session: BgSession, refresh: Int, onOpen: (JSONObject) -> Unit) {
    var chats by remember { mutableStateOf<List<JSONObject>>(emptyList()) }
    var stories by remember { mutableStateOf<List<JSONObject>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf("") }
    var showCreate by remember { mutableStateOf(false) }
    var showStories by remember { mutableStateOf(false) }
    var viewingStory by remember { mutableStateOf<JSONObject?>(null) }
    var storyBitmap by remember { mutableStateOf<androidx.compose.ui.graphics.ImageBitmap?>(null) }
    var title by remember { mutableStateOf("") }
    var about by remember { mutableStateOf("") }
    var username by remember { mutableStateOf("") }
    var type by remember { mutableStateOf("group") }
    var filter by remember { mutableStateOf("Все") }
    var reload by remember { mutableIntStateOf(0) }
    var creating by remember { mutableStateOf(false) }
    var uploadingStory by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val storyPicker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri: Uri? ->
        if (uri != null) scope.launch {
            uploadingStory = true
            try {
                val bytes = withContext(Dispatchers.IO) {
                    context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
                        ?: throw java.io.IOException("Не удалось прочитать изображение")
                }
                val mime = context.contentResolver.getType(uri) ?: "image/jpeg"
                require(mime.startsWith("image/")) { "Для истории выбери изображение" }
                val fileId = withContext(Dispatchers.IO) { BruliApi.uploadFile(session, bytes, "story-${System.currentTimeMillis()}", mime) }
                withContext(Dispatchers.IO) { BruliApi.addStory(session, fileId, "") }
                reload++
                error = "История опубликована"
            } catch (e: Exception) { error = e.message ?: "Не удалось опубликовать историю" }
            finally { uploadingStory = false }
        }
    }
    LaunchedEffect(session.userId, refresh, reload) {
        while (true) {
            try {
                chats = withContext(Dispatchers.IO) { BruliApi.chats(session) }
                stories = withContext(Dispatchers.IO) { BruliApi.stories(session) }
                if (error == "История опубликована") error = ""
            } catch (e: Exception) { error = e.message ?: "Ошибка загрузки" }
            finally { loading = false }
            delay(7000)
        }
    }
    Column(Modifier.fillMaxSize().padding(16.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text("Сообщения", color = Ink, fontSize = 26.sp, fontWeight = FontWeight.Bold)
                Text("Личные чаты, группы и каналы", color = Dim, fontSize = 13.sp)
            }
            TextButton(onClick = { showStories = true }) { Text("Истории ${stories.size}", color = Accent) }
            TextButton(enabled = !uploadingStory, onClick = { storyPicker.launch("image/*") }) { Text(if (uploadingStory) "…" else "＋", color = Accent) }
            Button(onClick = { showCreate = true }, colors = ButtonDefaults.buttonColors(containerColor = Accent)) { Text("＋") }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            listOf("Все", "Личные", "Группы", "Каналы", "Архив").forEach { label ->
                FilterChip(selected = filter == label, onClick = { filter = label }, label = { Text(label, fontSize = 10.sp) })
            }
        }
        Spacer(Modifier.height(12.dp))
        when {
            loading -> CircularProgressIndicator(color = Accent)
            error.isNotBlank() && chats.isEmpty() -> Text(error, color = Color(0xFFFF7185))
            chats.isEmpty() -> EmptyState("Пока нет чатов", "Найди пользователя через поиск или создай группу/канал.")
            else -> LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                val shown = chats.filter { chat ->
                    when (filter) {
                        "Личные" -> chat.optString("type") == "private" && chat.optInt("_archived") != 1
                        "Группы" -> chat.optString("type") == "group" && chat.optInt("_archived") != 1
                        "Каналы" -> chat.optString("type") == "channel" && chat.optInt("_archived") != 1
                        "Архив" -> chat.optInt("_archived") == 1
                        else -> true
                    }
                }.sortedByDescending { it.optInt("_pinned") }
                items(shown) { chat ->
                    ChatRow(
                        chat,
                        onClick = { onOpen(chat) },
                        onPin = { enabled -> scope.launch { try { withContext(Dispatchers.IO) { BruliApi.setChatFlag(session, chat.optLong("id"), "pinned", enabled) }; reload++ } catch (e: Exception) { error = e.message ?: "Ошибка" } } },
                        onArchive = { enabled -> scope.launch { try { withContext(Dispatchers.IO) { BruliApi.setChatFlag(session, chat.optLong("id"), "archived", enabled) }; reload++ } catch (e: Exception) { error = e.message ?: "Ошибка" } } },
                        onMute = { enabled -> scope.launch { try { withContext(Dispatchers.IO) { BruliApi.setChatFlag(session, chat.optLong("id"), "muted", enabled) }; reload++ } catch (e: Exception) { error = e.message ?: "Ошибка" } } }
                    )
                }
            }
        }
    }
    if (showCreate) {
        AlertDialog(
            onDismissRequest = { showCreate = false },
            title = { Text("Создать") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        FilterChip(selected = type == "group", onClick = { type = "group" }, label = { Text("Группа") })
                        FilterChip(selected = type == "channel", onClick = { type = "channel" }, label = { Text("Канал") })
                    }
                    OutlinedTextField(value = title, onValueChange = { title = it }, label = { Text("Название") }, singleLine = true)
                    OutlinedTextField(value = about, onValueChange = { about = it }, label = { Text("Описание") })
                    if (type == "channel") OutlinedTextField(value = username, onValueChange = { username = it.lowercase().filter { ch -> ch.isLetterOrDigit() || ch == '_' }.take(32) }, label = { Text("Публичный username") }, singleLine = true)
                }
            },
            confirmButton = {
                TextButton(enabled = !creating && title.isNotBlank() && (type != "channel" || username.length >= 3), onClick = {
                    scope.launch {
                        creating = true
                        try {
                            val created = withContext(Dispatchers.IO) { BruliApi.createChat(session, type, title, about, username.takeIf { type == "channel" }) }
                            showCreate = false; title = ""; about = ""; username = ""; reload++; onOpen(created)
                        } catch (e: Exception) { error = e.message ?: "Не удалось создать" }
                        finally { creating = false }
                    }
                }) { Text("Создать") }
            },
            dismissButton = { TextButton(onClick = { showCreate = false }) { Text("Отмена") } }
        )
    }
    if (showStories) {
        AlertDialog(
            onDismissRequest = { showStories = false },
            title = { Text("Истории за 24 часа") },
            text = {
                if (stories.isEmpty()) Text("Пока нет историй", color = Dim)
                else LazyColumn(Modifier.heightIn(max = 440.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(stories) { story ->
                        val author = story.optJSONObject("users")
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f)) {
                                Text(author?.optString("name") ?: "Пользователь", color = Ink, fontWeight = FontWeight.SemiBold)
                                Text(story.optString("caption").ifBlank { story.optJSONObject("files")?.optString("name") ?: "Фотоистория" }, color = Dim, fontSize = 12.sp)
                            }
                            TextButton(onClick = {
                                scope.launch {
                                    try {
                                        withContext(Dispatchers.IO) { BruliApi.viewStory(session, story.optLong("id")) }
                                        val bytes = withContext(Dispatchers.IO) { BruliApi.downloadFile(session, story.optLong("file_id")) }
                                        storyBitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap()
                                        viewingStory = story
                                    } catch (e: Exception) { error = e.message ?: "Не удалось открыть историю" }
                                }
                            }) { Text("Открыть", color = Accent) }
                            if (story.optLong("user_id") == session.internalId) TextButton(onClick = {
                                scope.launch {
                                    try { withContext(Dispatchers.IO) { BruliApi.deleteStory(session, story.optLong("id")) }; reload++ }
                                    catch (e: Exception) { error = e.message ?: "Не удалось удалить историю" }
                                }
                            }) { Text("×", color = Color(0xFFFF7185)) }
                        }
                    }
                }
            },
            confirmButton = { TextButton(onClick = { showStories = false }) { Text("Закрыть") } }
        )
    }
    if (viewingStory != null) {
        AlertDialog(
            onDismissRequest = { viewingStory = null; storyBitmap = null },
            title = { Text(viewingStory?.optJSONObject("users")?.optString("name") ?: "История") },
            text = {
                Column {
                    if (storyBitmap != null) Image(storyBitmap!!, contentDescription = "История", modifier = Modifier.fillMaxWidth().heightIn(max = 420.dp), contentScale = ContentScale.Fit)
                    Text(viewingStory?.optString("caption").orEmpty(), color = Dim)
                }
            },
            confirmButton = { TextButton(onClick = { viewingStory = null; storyBitmap = null }) { Text("Закрыть") } }
        )
    }
}

@Composable
private fun ChatRow(
    chat: JSONObject,
    onClick: () -> Unit,
    onPin: (Boolean) -> Unit,
    onArchive: (Boolean) -> Unit,
    onMute: (Boolean) -> Unit
) {
    Column(Modifier.fillMaxWidth().background(Panel, RoundedCornerShape(16.dp)).padding(10.dp)) {
        Row(Modifier.fillMaxWidth().clickable(onClick = onClick), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(48.dp).background(Soft, CircleShape), contentAlignment = Alignment.Center) {
                Text(if (chat.optString("type") == "channel") "◈" else if (chat.optString("type") == "group") "♧" else "●", color = Accent, fontSize = 22.sp)
            }
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(chat.optString("title").ifBlank { "Чат" } + if (chat.optInt("_pinned") == 1) "  📌" else "", color = Ink, fontWeight = FontWeight.SemiBold)
                Text(chat.optString("about").ifBlank { when (chat.optString("type")) { "channel" -> "Канал"; "group" -> "Группа"; else -> "Личный чат" } }, color = Dim, fontSize = 12.sp, maxLines = 1)
            }
            Text("›", color = Dim, fontSize = 24.sp)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            TextButton(onClick = { onPin(chat.optInt("_pinned") != 1) }) { Text(if (chat.optInt("_pinned") == 1) "Открепить" else "Закрепить", color = Accent, fontSize = 10.sp) }
            TextButton(onClick = { onArchive(chat.optInt("_archived") != 1) }) { Text(if (chat.optInt("_archived") == 1) "Вернуть" else "В архив", color = Dim, fontSize = 10.sp) }
            TextButton(onClick = { onMute(chat.optInt("_muted") != 1) }) { Text(if (chat.optInt("_muted") == 1) "Со звуком" else "Без звука", color = Dim, fontSize = 10.sp) }
        }
    }
}

@Composable
private fun ConversationScreen(session: BgSession, chat: JSONObject, onBack: () -> Unit) {
    var messages by remember { mutableStateOf<List<JSONObject>>(emptyList()) }
    var draft by remember { mutableStateOf("") }
    var error by remember { mutableStateOf("") }
    var loading by remember { mutableStateOf(true) }
    var uploading by remember { mutableStateOf(false) }
    var recording by remember { mutableStateOf(false) }
    var recorder by remember { mutableStateOf<MediaRecorder?>(null) }
    var recordingFile by remember { mutableStateOf<File?>(null) }
    var player by remember { mutableStateOf<MediaPlayer?>(null) }
    var playingMessageId by remember { mutableLongStateOf(0L) }
    var actionMessage by remember { mutableStateOf<JSONObject?>(null) }
    var showMembers by remember { mutableStateOf(false) }
    var chatMembers by remember { mutableStateOf<List<JSONObject>>(emptyList()) }
    var viewedProfile by remember { mutableStateOf<JSONObject?>(null) }
    var viewedProfileAvatar by remember { mutableStateOf<androidx.compose.ui.graphics.ImageBitmap?>(null) }
    var loadingViewedProfile by remember { mutableStateOf(false) }
    var memberQuery by remember { mutableStateOf("") }
    var editTarget by remember { mutableStateOf<JSONObject?>(null) }
    var editText by remember { mutableStateOf("") }
    var replyTo by remember { mutableStateOf<JSONObject?>(null) }
    var forwardMessage by remember { mutableStateOf<JSONObject?>(null) }
    var forwardChats by remember { mutableStateOf<List<JSONObject>>(emptyList()) }
    var showPollDialog by remember { mutableStateOf(false) }
    var showStickerDialog by remember { mutableStateOf(false) }
    var selectedSticker by remember { mutableIntStateOf(0) }
    var pollQuestion by remember { mutableStateOf("") }
    var pollOption1 by remember { mutableStateOf("") }
    var pollOption2 by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val chatId = chat.optLong("id")
    var photoBitmaps by remember { mutableStateOf<Map<Long, androidx.compose.ui.graphics.ImageBitmap>>(emptyMap()) }
    var giftCards by remember { mutableStateOf<Map<Long, JSONObject>>(emptyMap()) }
    var lastReadId by remember { mutableLongStateOf(0L) }
    suspend fun reload() {
        messages = withContext(Dispatchers.IO) { BruliApi.messages(session, chatId) }
        val latest = messages.firstOrNull()?.optLong("id") ?: 0L
        if (latest > lastReadId) {
            withContext(Dispatchers.IO) { BruliApi.markRead(session, chatId, latest) }
            lastReadId = latest
        }
    }

    fun startVoiceRecording() {
        try {
            val file = File(context.cacheDir, "voice-${System.currentTimeMillis()}.m4a")
            val r = if (android.os.Build.VERSION.SDK_INT >= 31) MediaRecorder(context) else MediaRecorder()
            r.setAudioSource(MediaRecorder.AudioSource.MIC)
            r.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            r.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            r.setAudioSamplingRate(44100)
            r.setOutputFile(file.absolutePath)
            r.prepare()
            r.start()
            recorder = r
            recordingFile = file
            recording = true
            error = "Идёт запись голосового сообщения…"
        } catch (e: Exception) { error = e.message ?: "Не удалось начать запись" }
    }
    fun stopVoiceRecording() {
        val r = recorder
        val file = recordingFile
        try { r?.stop() } catch (_: Exception) {}
        r?.release()
        recorder = null
        recording = false
        if (file != null && file.exists() && file.length() > 0) scope.launch {
            uploading = true
            try {
                val bytes = withContext(Dispatchers.IO) { file.readBytes() }
                val id = withContext(Dispatchers.IO) { BruliApi.uploadFile(session, bytes, file.name, "audio/mp4") }
                withContext(Dispatchers.IO) { BruliApi.sendFileMessage(session, chatId, id, "audio/mp4") }
                reload()
                error = ""
            } catch (e: Exception) { error = e.message ?: "Не удалось отправить голосовое" }
            finally { uploading = false; file.delete() }
        }
    }
    fun playVoice(messageId: Long, fileId: Long) {
        if (playingMessageId == messageId) {
            player?.stop()
            player?.release()
            player = null
            playingMessageId = 0L
            return
        }
        scope.launch {
            try {
                player?.release()
                player = null
                val bytes = withContext(Dispatchers.IO) { BruliApi.downloadFile(session, fileId) }
                val file = File(context.cacheDir, "play-${messageId}.m4a")
                withContext(Dispatchers.IO) { file.writeBytes(bytes) }
                val mp = MediaPlayer()
                mp.setDataSource(file.absolutePath)
                mp.setOnCompletionListener {
                    it.release()
                    player = null
                    playingMessageId = 0L
                    file.delete()
                }
                mp.prepare()
                mp.start()
                player = mp
                playingMessageId = messageId
            } catch (e: Exception) { error = e.message ?: "Не удалось воспроизвести аудио" }
        }
    }
    val micPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) startVoiceRecording() else error = "Нужно разрешение на микрофон"
    }
    DisposableEffect(Unit) {
        onDispose {
            try { recorder?.stop() } catch (_: Exception) {}
            recorder?.release()
            player?.release()
        }
    }
    LaunchedEffect(messages) {
        messages.filter { it.optString("kind") == "gift" }.forEach { msg ->
            try {
                val giftId = JSONObject(msg.optString("extra", "{}")).optLong("gift_id")
                if (giftId > 0 && !giftCards.containsKey(giftId)) {
                    val gift = withContext(Dispatchers.IO) { BruliApi.giftById(session, giftId) }
                    if (gift != null) giftCards = giftCards + (giftId to gift)
                }
            } catch (_: Exception) {}
        }
        messages.forEach { msg ->
            val file = msg.optJSONObject("files")
            if (msg.optString("kind") == "photo" && msg.optLong("file_id") > 0 && !photoBitmaps.containsKey(msg.optLong("id"))) {
                try {
                    val bitmap = withContext(Dispatchers.IO) {
                        val bytes = BruliApi.downloadFile(session, msg.optLong("file_id"))
                        BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap()
                    }
                    if (bitmap != null) photoBitmaps = photoBitmaps + (msg.optLong("id") to bitmap)
                } catch (_: Exception) {}
            }
        }
    }
    val filePicker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri: Uri? ->
        if (uri != null) scope.launch {
            uploading = true
            try {
                val bytes = withContext(Dispatchers.IO) {
                    context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
                        ?: throw java.io.IOException("Не удалось прочитать файл")
                }
                val mime = context.contentResolver.getType(uri) ?: "application/octet-stream"
                val fileId = withContext(Dispatchers.IO) { BruliApi.uploadFile(session, bytes, "BruliGram-${System.currentTimeMillis()}", mime) }
                withContext(Dispatchers.IO) { BruliApi.sendFileMessage(session, chatId, fileId, mime) }
                reload()
                error = ""
            } catch (e: Exception) { error = e.message ?: "Не удалось отправить файл" }
            finally { uploading = false }
        }
    }
    LaunchedEffect(chatId) {
        while (true) {
            try { reload(); error = "" } catch (e: Exception) { error = e.message ?: "Ошибка" }
            loading = false
            delay(2500)
        }
    }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().background(Panel).padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Text("‹", color = Accent, fontSize = 30.sp, modifier = Modifier.clickable { onBack() }.padding(end = 12.dp))
            Column(
                Modifier.weight(1f).then(
                    if (chat.optString("type") == "private") Modifier.clickable {
                        scope.launch {
                            loadingViewedProfile = true
                            try {
                                val members = withContext(Dispatchers.IO) { BruliApi.chatMembers(session, chatId) }
                                val peerId = members.firstOrNull { it.optLong("user_id") != session.internalId }?.optLong("user_id") ?: 0L
                                viewedProfile = withContext(Dispatchers.IO) { BruliApi.publicProfile(session, peerId) }
                                val avatarId = viewedProfile?.optLong("avatar") ?: 0L
                                viewedProfileAvatar = if (avatarId > 0) {
                                    val bytes = withContext(Dispatchers.IO) { BruliApi.downloadFile(session, avatarId) }
                                    BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap()
                                } else null
                                if (viewedProfile == null) error = "Профиль пользователя не найден"
                            } catch (e: Exception) {
                                error = e.message ?: "Не удалось открыть профиль"
                            } finally { loadingViewedProfile = false }
                        }
                    } else Modifier
                ),
                verticalArrangement = Arrangement.Center
            ) {
                Text(chat.optString("title").ifBlank { "Чат" }, color = Ink, fontWeight = FontWeight.Bold)
                Text(
                    if (loadingViewedProfile) "Загрузка профиля…" else chat.optString("type").let { if (it == "channel") "Канал" else if (it == "group") "Группа" else "Нажми, чтобы открыть профиль" },
                    color = if (chat.optString("type") == "private") Accent else Dim, fontSize = 11.sp
                )
            }
            if (chat.optString("type") == "group" || chat.optString("type") == "channel") {
                TextButton(onClick = {
                    scope.launch {
                        try { chatMembers = withContext(Dispatchers.IO) { BruliApi.chatMembers(session, chatId) }; showMembers = true }
                        catch (e: Exception) { error = e.message ?: "Не удалось загрузить участников" }
                    }
                }) { Text("👥", color = Accent) }
            }
        }
        if (loading) CircularProgressIndicator(color = Accent, modifier = Modifier.padding(20.dp))
        if (error.isNotBlank()) Text(error, color = Color(0xFFFF7185), modifier = Modifier.padding(12.dp))
        LazyColumn(Modifier.weight(1f).fillMaxWidth().padding(horizontal = 12.dp), reverseLayout = true, verticalArrangement = Arrangement.spacedBy(7.dp)) {
            items(messages) { msg ->
                val mine = msg.optLong("sender") == session.internalId
                Row(Modifier.fillMaxWidth(), horizontalArrangement = if (mine) Arrangement.End else Arrangement.Start) {
                    Column(Modifier.widthIn(max = 300.dp).background(if (mine) Mine else Panel, RoundedCornerShape(16.dp)).padding(11.dp)) {
                        if (msg.optLong("reply_to") > 0) Text("↪ Ответ на сообщение #${msg.optLong("reply_to")}", color = Accent, fontSize = 11.sp)
                        if (msg.optLong("file_id") > 0) {
                            val file = msg.optJSONObject("files")
                            if (msg.optString("kind") == "photo") {
                                val bitmap = photoBitmaps[msg.optLong("id")]
                                if (bitmap != null) Image(bitmap, contentDescription = "Изображение", modifier = Modifier.widthIn(max = 260.dp).heightIn(max = 240.dp), contentScale = ContentScale.Crop)
                                else Text("Загрузка изображения…", color = Dim, fontSize = 12.sp)
                            } else if (msg.optString("kind") == "voice") {
                                TextButton(onClick = { playVoice(msg.optLong("id"), msg.optLong("file_id")) }) {
                                    Text(if (playingMessageId == msg.optLong("id")) "■ Остановить" else "▶ Голосовое сообщение", color = Accent)
                                }
                            } else {
                                Text("📎 ${file?.optString("name")?.ifBlank { "Вложение" } ?: "Вложение"}", color = Accent)
                            }
                        }
                        if (msg.optString("text").isNotBlank()) Text(msg.optString("text"), color = Ink)
                        if (msg.optString("kind") == "gift") {
                            val giftId = try { JSONObject(msg.optString("extra", "{}")).optLong("gift_id") } catch (_: Exception) { 0L }
                            val gift = giftCards[giftId]
                            if (gift != null) {
                                GiftArtwork(gift, Modifier.size(142.dp))
                                Text("Подарок · ${gift.optString("kind")}", color = Color(0xFFFFD36E), fontSize = 11.sp)
                            } else Text("🎁 Подарок", color = Color(0xFFFFD36E))
                        }
                        if (msg.optString("kind") == "sticker") {
                            val stickerId = try { JSONObject(msg.optString("extra", "{}")).optInt("sticker", 0) } catch (_: Exception) { 0 }
                            StickerArtwork(stickerId, Modifier.size(132.dp))
                        }
                        if (msg.optString("kind") == "poll") {
                            val options = try { JSONObject(msg.optString("extra", "{}")).optJSONArray("options") ?: JSONArray() } catch (_: Exception) { JSONArray() }
                            val votes = msg.optJSONArray("votes") ?: JSONArray()
                            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                Text("📊 ОПРОС", color = Accent, fontWeight = FontWeight.Bold, fontSize = 11.sp)
                                for (index in 0 until options.length()) {
                                    val count = (0 until votes.length()).count { votes.optJSONObject(it)?.optInt("option", -1) == index }
                                    val mineVote = (0 until votes.length()).any { votes.optJSONObject(it)?.optLong("user_id") == session.internalId && votes.optJSONObject(it)?.optInt("option") == index }
                                    TextButton(onClick = {
                                        scope.launch {
                                            try { withContext(Dispatchers.IO) { BruliApi.votePoll(session, msg.optLong("id"), index) }; reload() }
                                            catch (e: Exception) { error = e.message ?: "Не удалось проголосовать" }
                                        }
                                    }) { Text((if (mineVote) "✓ " else "") + options.optString(index) + " · " + count, color = if (mineVote) Accent else Ink) }
                                }
                            }
                        }
                        val reactions = msg.optJSONArray("reactions")
                        if (reactions != null && reactions.length() > 0) {
                            val labels = (0 until reactions.length()).mapNotNull { reactions.optJSONObject(it)?.optString("emoji") }.joinToString(" ")
                            Text(labels, color = Color(0xFFFFD36E), fontSize = 13.sp)
                        }
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(msg.optLong("created").let { if (it > 0) java.text.SimpleDateFormat("HH:mm", java.util.Locale("ru")).format(java.util.Date(it * 1000)) else "" }, color = Dim, fontSize = 10.sp)
                            if (msg.optInt("pinned") == 1) Text("  📌", fontSize = 10.sp)
                            Spacer(Modifier.width(6.dp))
                            TextButton(onClick = { actionMessage = msg }, contentPadding = PaddingValues(0.dp)) { Text("⋯", color = Dim) }
                        }
                    }
                }
            }
        }
        if (chat.optString("type") != "channel" || chat.optLong("owner") == session.internalId) {
            Column(Modifier.fillMaxWidth().background(Panel).padding(8.dp)) {
                if (replyTo != null) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text("Ответ: ${replyTo?.optString("text")?.take(50)}", color = Accent, fontSize = 12.sp, modifier = Modifier.weight(1f))
                        TextButton(onClick = { replyTo = null }) { Text("×", color = Dim) }
                    }
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    TextButton(enabled = !uploading, onClick = { filePicker.launch("*/*") }) { Text(if (uploading) "…" else "＋", color = Accent, fontSize = 22.sp) }
                    TextButton(enabled = !uploading, onClick = {
                        if (recording) stopVoiceRecording()
                        else if (context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) startVoiceRecording()
                        else micPermission.launch(Manifest.permission.RECORD_AUDIO)
                    }) { Text(if (recording) "■" else "🎙", color = if (recording) Color(0xFFFF7185) else Accent) }
                    TextButton(onClick = { showStickerDialog = true }) { Text("☺", color = Accent) }
                    TextButton(onClick = { showPollDialog = true }) { Text("▤", color = Accent) }
                    OutlinedTextField(
                        value = draft, onValueChange = { draft = it }, modifier = Modifier.weight(1f),
                        placeholder = { Text("Сообщение…", color = Dim) }, maxLines = 4,
                        colors = OutlinedTextFieldDefaults.colors(focusedBorderColor = Accent, unfocusedBorderColor = Soft, focusedTextColor = Ink, unfocusedTextColor = Ink)
                    )
                    TextButton(onClick = {
                        val text = draft.trim()
                        if (text.isNotEmpty()) scope.launch {
                            try {
                                withContext(Dispatchers.IO) { BruliApi.sendMessage(session, chatId, text, replyTo?.optLong("id")) }
                                draft = ""; replyTo = null; reload()
                            } catch (e: Exception) { error = e.message ?: "Не отправлено" }
                        }
                    }) { Text("➤", color = Accent, fontSize = 22.sp) }
                }
            }
        }
    }
    if (viewedProfile != null) {
        val person = viewedProfile!!
        val gifts = person.optJSONArray("gifts") ?: JSONArray()
        AlertDialog(
            onDismissRequest = { viewedProfile = null; viewedProfileAvatar = null },
            title = { Text("Профиль пользователя") },
            text = {
                Column(Modifier.heightIn(max = 540.dp)) {
                    LazyColumn(verticalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
                        item {
                            Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                Box(Modifier.size(92.dp).background(Accent, CircleShape).clip(CircleShape), contentAlignment = Alignment.Center) {
                                    if (viewedProfileAvatar != null) Image(viewedProfileAvatar!!, contentDescription = "Аватар пользователя",
                                        modifier = Modifier.fillMaxSize().clip(CircleShape), contentScale = ContentScale.Crop)
                                    else Text(person.optString("name").firstOrNull()?.uppercase() ?: "B",
                                        color = Color.White, fontSize = 34.sp, fontWeight = FontWeight.Bold)
                                }
                                Text(person.optString("name").ifBlank { "Пользователь" }, color = Ink, fontSize = 20.sp, fontWeight = FontWeight.Bold)
                                Text("@${person.optString("login")}", color = Accent, fontSize = 13.sp)
                                if (person.optBoolean("verified")) Text("✓ Подтверждённый профиль", color = Color(0xFF76D6A5), fontSize = 11.sp)
                            }
                        }
                        item {
                            Column(Modifier.fillMaxWidth().background(Panel, RoundedCornerShape(14.dp)).padding(12.dp),
                                verticalArrangement = Arrangement.spacedBy(5.dp)) {
                                Text("О себе", color = Dim, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                                Text(person.optString("bio").ifBlank { "Пользователь пока ничего не рассказал о себе." }, color = Ink)
                            }
                        }
                        item {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text("NFT-подарки", color = Ink, fontWeight = FontWeight.Bold, fontSize = 16.sp)
                                Spacer(Modifier.weight(1f))
                                Text(gifts.length().toString(), color = Dim, fontSize = 12.sp)
                            }
                        }
                        if (gifts.length() == 0) item {
                            Text("У пользователя пока нет открытых NFT-подарков.", color = Dim, fontSize = 12.sp)
                        } else items(gifts.length()) { index ->
                            val gift = gifts.optJSONObject(index)
                            if (gift != null) Row(Modifier.fillMaxWidth().background(Panel, RoundedCornerShape(14.dp)).padding(9.dp),
                                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                GiftArtwork(gift, Modifier.size(112.dp))
                                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                    Text(gift.optString("kind").replace('_', ' ').ifBlank { "NFT-подарок" }, color = Ink, fontWeight = FontWeight.SemiBold)
                                    Text(gift.optString("rarity").ifBlank { "Коллекционный предмет" }, color = Color(0xFFFFD36E), fontSize = 11.sp)
                                    if (gift.optLong("serial") > 0) Text("#${gift.optLong("serial")}", color = Dim, fontSize = 11.sp)
                                }
                            }
                        }
                    }
                }
            },
            confirmButton = { TextButton(onClick = { viewedProfile = null; viewedProfileAvatar = null }) { Text("Закрыть") } }
        )
    }
    if (showMembers) {
        val canManage = chat.optLong("owner") == session.internalId || chat.optString("_role") in listOf("owner","admin")
        AlertDialog(
            onDismissRequest = { showMembers = false },
            title = { Text("Участники · ${chatMembers.size}") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    if (canManage) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            OutlinedTextField(value = memberQuery, onValueChange = { memberQuery = it.lowercase().removePrefix("@").filter { ch -> ch.isLetterOrDigit() || ch == '_' }.take(32) }, modifier = Modifier.weight(1f), label = { Text("Username") }, singleLine = true)
                            TextButton(enabled = memberQuery.length >= 3, onClick = {
                                scope.launch {
                                    try {
                                        withContext(Dispatchers.IO) { BruliApi.addChatMember(session, chatId, memberQuery) }
                                        chatMembers = withContext(Dispatchers.IO) { BruliApi.chatMembers(session, chatId) }
                                        memberQuery = ""
                                    } catch (e: Exception) { error = e.message ?: "Не удалось добавить участника" }
                                }
                            }) { Text("＋", color = Accent) }
                        }
                    }
                    LazyColumn(Modifier.heightIn(max = 360.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        items(chatMembers) { member ->
                            val user = member.optJSONObject("users")
                            val userId = member.optLong("user_id")
                            val role = member.optString("role")
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Column(Modifier.weight(1f)) {
                                    Text(user?.optString("name") ?: "Пользователь", color = Ink, fontWeight = FontWeight.SemiBold)
                                    Text("@${user?.optString("login")} · $role", color = Dim, fontSize = 11.sp)
                                }
                                if (chat.optLong("owner") == session.internalId && userId != chat.optLong("owner")) {
                                    TextButton(onClick = {
                                        scope.launch {
                                            try {
                                                withContext(Dispatchers.IO) { BruliApi.setChatMemberRole(session, chatId, userId, if (role == "admin") "member" else "admin") }
                                                chatMembers = withContext(Dispatchers.IO) { BruliApi.chatMembers(session, chatId) }
                                            } catch (e: Exception) { error = e.message ?: "Не удалось изменить роль" }
                                        }
                                    }) { Text(if (role == "admin") "Снять админа" else "Админ", color = Accent, fontSize = 10.sp) }
                                }
                                if (canManage && userId != chat.optLong("owner")) {
                                    TextButton(onClick = {
                                        scope.launch {
                                            try {
                                                withContext(Dispatchers.IO) { BruliApi.removeChatMember(session, chatId, userId) }
                                                chatMembers = withContext(Dispatchers.IO) { BruliApi.chatMembers(session, chatId) }
                                            } catch (e: Exception) { error = e.message ?: "Не удалось удалить участника" }
                                        }
                                    }) { Text("×", color = Color(0xFFFF7185)) }
                                }
                            }
                        }
                    }
                }
            },
            confirmButton = { TextButton(onClick = { showMembers = false }) { Text("Закрыть") } }
        )
    }
    if (actionMessage != null) {
        val target = actionMessage!!
        val mine = target.optLong("sender") == session.internalId
        AlertDialog(
            onDismissRequest = { actionMessage = null },
            title = { Text("Действия с сообщением") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    TextButton(onClick = { replyTo = target; actionMessage = null }) { Text("Ответить") }
                    TextButton(onClick = {
                        scope.launch {
                            try { forwardChats = withContext(Dispatchers.IO) { BruliApi.chats(session) }; forwardMessage = target; actionMessage = null }
                            catch (e: Exception) { error = e.message ?: "Не удалось загрузить чаты" }
                        }
                    }) { Text("Переслать") }
                    TextButton(onClick = {
                        scope.launch {
                            try { withContext(Dispatchers.IO) { BruliApi.hideMessage(session, target.optLong("id")) }; reload() }
                            catch (e: Exception) { error = e.message ?: "Не удалось скрыть сообщение" }
                            actionMessage = null
                        }
                    }) { Text("Удалить у себя", color = Color(0xFFFFA86B)) }
                    TextButton(onClick = {
                        scope.launch {
                            try { withContext(Dispatchers.IO) { BruliApi.reactMessage(session, target.optLong("id"), "👍") }; reload() }
                            catch (e: Exception) { error = e.message ?: "Реакция не добавлена" }
                            actionMessage = null
                        }
                    }) { Text("Поставить 👍") }
                    if (mine) TextButton(onClick = { editTarget = target; editText = target.optString("text"); actionMessage = null }) { Text("Изменить") }
                    if (mine || chat.optLong("owner") == session.internalId) {
                        TextButton(onClick = {
                            scope.launch {
                                try { withContext(Dispatchers.IO) { BruliApi.pinMessage(session, target.optLong("id"), target.optInt("pinned") != 1) }; reload() }
                                catch (e: Exception) { error = e.message ?: "Не удалось закрепить" }
                                actionMessage = null
                            }
                        }) { Text(if (target.optInt("pinned") == 1) "Открепить" else "Закрепить") }
                    }
                    if (mine || chat.optLong("owner") == session.internalId) TextButton(onClick = {
                        scope.launch {
                            try { withContext(Dispatchers.IO) { BruliApi.deleteMessage(session, target.optLong("id")) }; reload() }
                            catch (e: Exception) { error = e.message ?: "Не удалось удалить" }
                            actionMessage = null
                        }
                    }) { Text("Удалить", color = Color(0xFFFF7185)) }
                }
            },
            confirmButton = { TextButton(onClick = { actionMessage = null }) { Text("Закрыть") } }
        )
    }
    if (forwardMessage != null) {
        AlertDialog(
            onDismissRequest = { forwardMessage = null },
            title = { Text("Переслать в чат") },
            text = {
                LazyColumn(Modifier.heightIn(max = 420.dp)) {
                    items(forwardChats) { targetChat ->
                        TextButton(onClick = {
                            scope.launch {
                                try {
                                    withContext(Dispatchers.IO) { BruliApi.forwardMessage(session, forwardMessage!!, targetChat.optLong("id")) }
                                    forwardMessage = null; reload()
                                } catch (e: Exception) { error = e.message ?: "Не удалось переслать" }
                            }
                        }) { Text(targetChat.optString("title").ifBlank { "Личный чат" }, color = Ink) }
                    }
                }
            },
            confirmButton = { TextButton(onClick = { forwardMessage = null }) { Text("Отмена") } }
        )
    }
    if (showStickerDialog) {
        AlertDialog(
            onDismissRequest = { showStickerDialog = false },
            title = { Text("Стикеры BruliGram") },
            text = {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    StickerArtwork(selectedSticker, Modifier.size(180.dp))
                    for (row in 0..2) {
                        Row(horizontalArrangement = Arrangement.Center) {
                            for (column in 0..3) {
                                val id = row * 4 + column
                                TextButton(onClick = { selectedSticker = id }) { Text(if (selectedSticker == id) "●" else (id + 1).toString(), color = Accent) }
                            }
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    scope.launch {
                        try { withContext(Dispatchers.IO) { BruliApi.sendSticker(session, chatId, selectedSticker) }; showStickerDialog = false; reload() }
                        catch (e: Exception) { error = e.message ?: "Не удалось отправить стикер" }
                    }
                }) { Text("Отправить") }
            },
            dismissButton = { TextButton(onClick = { showStickerDialog = false }) { Text("Отмена") } }
        )
    }
    if (showPollDialog) {
        AlertDialog(
            onDismissRequest = { showPollDialog = false },
            title = { Text("Новый опрос") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(value = pollQuestion, onValueChange = { pollQuestion = it }, label = { Text("Вопрос") })
                    OutlinedTextField(value = pollOption1, onValueChange = { pollOption1 = it }, label = { Text("Вариант 1") })
                    OutlinedTextField(value = pollOption2, onValueChange = { pollOption2 = it }, label = { Text("Вариант 2") })
                }
            },
            confirmButton = {
                TextButton(enabled = pollQuestion.isNotBlank() && pollOption1.isNotBlank() && pollOption2.isNotBlank(), onClick = {
                    scope.launch {
                        try {
                            withContext(Dispatchers.IO) { BruliApi.sendPoll(session, chatId, pollQuestion, listOf(pollOption1, pollOption2)) }
                            pollQuestion = ""; pollOption1 = ""; pollOption2 = ""; showPollDialog = false; reload()
                        } catch (e: Exception) { error = e.message ?: "Не удалось создать опрос" }
                    }
                }) { Text("Опубликовать") }
            },
            dismissButton = { TextButton(onClick = { showPollDialog = false }) { Text("Отмена") } }
        )
    }
    if (editTarget != null) {
        AlertDialog(
            onDismissRequest = { editTarget = null },
            title = { Text("Изменить сообщение") },
            text = { OutlinedTextField(value = editText, onValueChange = { editText = it }, minLines = 2, maxLines = 5) },
            confirmButton = {
                TextButton(onClick = {
                    scope.launch {
                        try { withContext(Dispatchers.IO) { BruliApi.editMessage(session, editTarget!!.optLong("id"), editText) }; reload(); editTarget = null }
                        catch (e: Exception) { error = e.message ?: "Не удалось изменить" }
                    }
                }) { Text("Сохранить") }
            },
            dismissButton = { TextButton(onClick = { editTarget = null }) { Text("Отмена") } }
        )
    }
}

@Composable
private fun SearchScreen(session: BgSession, onOpen: (JSONObject) -> Unit) {
    var query by remember { mutableStateOf("") }
    var mode by remember { mutableStateOf("Люди") }
    var results by remember { mutableStateOf<List<JSONObject>>(emptyList()) }
    var selectedUser by remember { mutableStateOf<JSONObject?>(null) }
    var giftTarget by remember { mutableStateOf<JSONObject?>(null) }
    var giftCatalog by remember { mutableStateOf<List<JSONObject>>(emptyList()) }
    var giftKind by remember { mutableStateOf("") }
    var giftNote by remember { mutableStateOf("") }
    var giftAnonymous by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    Column(Modifier.fillMaxSize().padding(16.dp)) {
        Text("Поиск", color = Ink, fontSize = 25.sp, fontWeight = FontWeight.Bold)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FilterChip(selected = mode == "Люди", onClick = { mode = "Люди"; results = emptyList() }, label = { Text("Люди") })
            FilterChip(selected = mode == "Каналы", onClick = { mode = "Каналы"; results = emptyList() }, label = { Text("Каналы") })
        }
        BgField(query, { query = it }, if (mode == "Люди") "Имя или @username" else "Название или @канал")
        Spacer(Modifier.height(8.dp))
        Button(enabled = !busy && query.trim().length >= 2, onClick = {
            scope.launch {
                busy = true
                try {
                    results = withContext(Dispatchers.IO) {
                        if (mode == "Люди") BruliApi.searchUsers(session, query.trim())
                        else BruliApi.searchPublicChannels(session, query.trim())
                    }
                    error = ""
                } catch (e: Exception) { error = e.message ?: "Ошибка поиска" }
                finally { busy = false }
            }
        }, colors = ButtonDefaults.buttonColors(containerColor = Accent)) { Text(if (busy) "Поиск…" else "Найти") }
        if (error.isNotBlank()) Text(error, color = Color(0xFFFF7185))
        LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            items(results) { result ->
                Row(Modifier.fillMaxWidth().background(Panel, RoundedCornerShape(14.dp)).padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        if (mode == "Люди") {
                            TextButton(onClick = { selectedUser = result }, contentPadding = PaddingValues(0.dp)) {
                                Text(result.optString("name"), color = Ink, fontWeight = FontWeight.SemiBold)
                            }
                        } else Text(result.optString("title"), color = Ink, fontWeight = FontWeight.SemiBold)
                        Text(if (mode == "Люди") "@${result.optString("login")}" else "@${result.optString("username")} · канал", color = Dim, fontSize = 12.sp)
                    }
                    TextButton(onClick = {
                        scope.launch {
                            try {
                                if (mode == "Люди") onOpen(withContext(Dispatchers.IO) { BruliApi.openPrivate(session, result.optLong("id")) })
                                else {
                                    withContext(Dispatchers.IO) { BruliApi.joinChat(session, result.optLong("id")) }
                                    onOpen(result)
                                }
                            } catch (e: Exception) { error = e.message ?: "Не удалось выполнить действие" }
                        }
                    }) { Text(if (mode == "Люди") "Написать" else "Подписаться", color = Accent) }
                }
            }
        }
    }
    if (selectedUser != null) {
        AlertDialog(
            onDismissRequest = { selectedUser = null },
            title = { Text(selectedUser?.optString("name") ?: "Профиль") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("@${selectedUser?.optString("login")}", color = Accent)
                    if (selectedUser?.optInt("verified") == 1) Text("✓ Подтверждённый профиль", color = Color(0xFF76D6A5))
                    Text(selectedUser?.optString("bio").orEmpty().ifBlank { "Пользователь BruliGram" }, color = Dim)
                }
            },
            confirmButton = {
                Row {
                    TextButton(onClick = {
                        val user = selectedUser!!
                        scope.launch {
                            try {
                                giftCatalog = withContext(Dispatchers.IO) { BruliApi.shop(session) }
                                giftKind = giftCatalog.firstOrNull()?.optString("kind").orEmpty()
                                giftTarget = user; selectedUser = null
                            } catch (e: Exception) { error = e.message ?: "Не удалось загрузить каталог подарков" }
                        }
                    }) { Text("Подарить", color = Color(0xFFFFD36E)) }
                    TextButton(onClick = {
                        val user = selectedUser!!
                        scope.launch {
                            try { onOpen(withContext(Dispatchers.IO) { BruliApi.openPrivate(session, user.optLong("id")) }); selectedUser = null }
                            catch (e: Exception) { error = e.message ?: "Не удалось открыть чат" }
                        }
                    }) { Text("Написать") }
                }
            },
            dismissButton = { TextButton(onClick = { selectedUser = null }) { Text("Закрыть") } }
        )
    }
    if (giftTarget != null) {
        AlertDialog(
            onDismissRequest = { giftTarget = null },
            title = { Text("Подарок для @${giftTarget?.optString("login")}") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    LazyColumn(Modifier.heightIn(max = 220.dp)) {
                        items(giftCatalog) { item ->
                            TextButton(onClick = { giftKind = item.optString("kind") }) {
                                Text((if (giftKind == item.optString("kind")) "✓ " else "") + item.optString("title") + " · " + item.optLong("base_price") + " Брюли", color = if (giftKind == item.optString("kind")) Accent else Ink)
                            }
                        }
                    }
                    OutlinedTextField(value = giftNote, onValueChange = { giftNote = it.take(128) }, label = { Text("Подпись к подарку") })
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Checkbox(checked = giftAnonymous, onCheckedChange = { giftAnonymous = it })
                        Text("Анонимно", color = Ink)
                    }
                }
            },
            confirmButton = {
                TextButton(enabled = giftKind.isNotBlank(), onClick = {
                    scope.launch {
                        try {
                            withContext(Dispatchers.IO) { BruliApi.sendRegularGift(session, giftTarget!!.optLong("id"), giftKind, giftNote, giftAnonymous) }
                            error = "Подарок отправлен"; giftTarget = null; giftNote = ""; giftAnonymous = false
                        } catch (e: Exception) { error = e.message ?: "Не удалось отправить подарок" }
                    }
                }) { Text("Отправить") }
            },
            dismissButton = { TextButton(onClick = { giftTarget = null }) { Text("Отмена") } }
        )
    }
}

@Composable
private fun NftScreen(session: BgSession, refresh: Int) {
    var mode by remember { mutableStateOf("Коллекция") }
    var gifts by remember { mutableStateOf<List<JSONObject>>(emptyList()) }
    var error by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var reload by remember { mutableIntStateOf(0) }
    var sellGift by remember { mutableStateOf<JSONObject?>(null) }
    var sellPrice by remember { mutableStateOf("") }
    var transferGift by remember { mutableStateOf<JSONObject?>(null) }
    var transferUsername by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    LaunchedEffect(mode, refresh, reload) {
        try {
            gifts = withContext(Dispatchers.IO) {
                when (mode) {
                    "Маркет" -> BruliApi.market(session)
                    "Магазин" -> BruliApi.shop(session)
                    else -> BruliApi.collection(session)
                }
            }; error = ""
        } catch (e: Exception) { error = e.message ?: "Ошибка NFT" }
    }
    Column(Modifier.fillMaxSize().padding(16.dp)) {
        Text("NFT и подарки", color = Ink, fontSize = 25.sp, fontWeight = FontWeight.Bold)
        Text("Оригинальные модели Брюлиграм · 30 видов предметов", color = Dim, fontSize = 12.sp)
        Spacer(Modifier.height(8.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            listOf("Коллекция", "Магазин", "Маркет").forEach { label ->
                FilterChip(selected = mode == label, onClick = { mode = label }, label = { Text(label) })
            }
        }
        if (error.isNotBlank()) Text(error, color = Color(0xFFFF7185))
        if (gifts.isEmpty() && error.isBlank()) EmptyState("Пока пусто", "Здесь появятся твои предметы и доступные NFT.")
        LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            items(gifts) { gift ->
                val art = JSONObject(gift.toString())
                if (mode == "Магазин") art.put("serial", 1)
                Row(Modifier.fillMaxWidth().background(Panel, RoundedCornerShape(16.dp)).padding(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    GiftArtwork(art, Modifier.size(92.dp))
                    Spacer(Modifier.width(10.dp))
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                        val title = if (mode == "Магазин") gift.optString("title") else "NFT #${gift.optLong("serial")}"
                        Text(title, color = Ink, fontWeight = FontWeight.SemiBold)
                        Text(
                            if (mode == "Магазин") "Тираж: ${gift.optLong("supply")} · Модель ${gift.optInt("model") + 1}"
                            else "${gift.optString("rarity", "Коллекционный")} · ${gift.optString("kind")}",
                            color = Dim, fontSize = 11.sp
                        )
                        when (mode) {
                            "Магазин" -> {
                                Text("${gift.optLong("nft_price")} Брюли", color = Color(0xFFFFD36E), fontWeight = FontWeight.Bold)
                                TextButton(enabled = !busy, onClick = {
                                    scope.launch {
                                        busy = true
                                        try { withContext(Dispatchers.IO) { BruliApi.purchaseOfficialNft(session, gift.optString("kind")) }; reload++; error = "NFT добавлен в коллекцию" }
                                        catch (e: Exception) { error = e.message ?: "Покупка не удалась" }
                                        finally { busy = false }
                                    }
                                }) { Text("Купить NFT", color = Accent) }
                            }
                            "Маркет" -> {
                                Text("${gift.optLong("price")} Брюли", color = Color(0xFFFFD36E), fontWeight = FontWeight.Bold)
                                TextButton(enabled = !busy, onClick = {
                                    scope.launch {
                                        busy = true
                                        try { withContext(Dispatchers.IO) { BruliApi.buyMarketGift(session, gift.optLong("id")) }; reload++; error = "Покупка прошла успешно" }
                                        catch (e: Exception) { error = e.message ?: "Лот недоступен" }
                                        finally { busy = false }
                                    }
                                }) { Text("Купить", color = Accent) }
                            }
                            else -> {
                                Row {
                                    TextButton(onClick = {
                                        scope.launch {
                                            try { withContext(Dispatchers.IO) { BruliApi.setGiftFlag(session, gift.optLong("id"), "pinned", gift.optInt("pinned") != 1) }; reload++ }
                                            catch (e: Exception) { error = e.message ?: "Ошибка" }
                                        }
                                    }) { Text(if (gift.optInt("pinned") == 1) "Открепить" else "Закрепить", color = Accent) }
                                    if (gift.optLong("serial") > 0) TextButton(onClick = { sellGift = gift; sellPrice = gift.optLong("price").takeIf { it > 0 }?.toString().orEmpty() }) { Text("Продать", color = Accent) }
                                    if (gift.optLong("serial") > 0) TextButton(onClick = { transferGift = gift; transferUsername = "" }) { Text("Передать", color = Accent) }
                                    if (gift.optLong("serial") == 0L && gift.optLong("sender") > 0) TextButton(onClick = {
                                        scope.launch {
                                            try { withContext(Dispatchers.IO) { BruliApi.upgradeGift(session, gift.optLong("id")) }; reload++; error = "Подарок стал NFT" }
                                            catch (e: Exception) { error = e.message ?: "Не удалось улучшить подарок" }
                                        }
                                    }) { Text("Улучшить", color = Color(0xFFFFD36E)) }
                                    if (gift.optLong("serial") == 0L && gift.optLong("sender") > 0) TextButton(onClick = {
                                        scope.launch {
                                            try { withContext(Dispatchers.IO) { BruliApi.convertGift(session, gift.optLong("id")) }; reload++; error = "Подарок обменян на Брюли" }
                                            catch (e: Exception) { error = e.message ?: "Не удалось обменять подарок" }
                                        }
                                    }) { Text("Обменять", color = Color(0xFFFFA86B)) }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    if (transferGift != null) {
        AlertDialog(
            onDismissRequest = { transferGift = null },
            title = { Text("Передать NFT") },
            text = { OutlinedTextField(value = transferUsername, onValueChange = { transferUsername = it.lowercase().removePrefix("@").filter { ch -> ch.isLetterOrDigit() || ch == '_' }.take(32) }, label = { Text("Username получателя") }) },
            confirmButton = {
                TextButton(enabled = transferUsername.length >= 3, onClick = {
                    scope.launch {
                        try {
                            withContext(Dispatchers.IO) { BruliApi.transferGift(session, transferGift!!.optLong("id"), transferUsername) }
                            transferGift = null; reload++; error = "NFT передан"
                        } catch (e: Exception) { error = e.message ?: "Не удалось передать NFT" }
                    }
                }) { Text("Передать") }
            },
            dismissButton = { TextButton(onClick = { transferGift = null }) { Text("Отмена") } }
        )
    }
    if (sellGift != null) {
        AlertDialog(
            onDismissRequest = { sellGift = null },
            title = { Text("Выставить NFT на маркет") },
            text = { OutlinedTextField(value = sellPrice, onValueChange = { sellPrice = it.filter(Char::isDigit).take(10) }, label = { Text("Цена в Брюли (пусто — снять)") }) },
            confirmButton = {
                TextButton(onClick = {
                    val gift = sellGift!!
                    val price = sellPrice.toLongOrNull()
                    scope.launch {
                        try { withContext(Dispatchers.IO) { BruliApi.listGift(session, gift.optLong("id"), price) }; reload++; error = "Маркет обновлён"; sellGift = null }
                        catch (e: Exception) { error = e.message ?: "Не удалось изменить лот" }
                    }
                }) { Text("Сохранить") }
            },
            dismissButton = { TextButton(onClick = { sellGift = null }) { Text("Отмена") } }
        )
    }
}

@Composable
private fun NamesScreen(session: BgSession) {
    var mode by remember { mutableStateOf("Маркет") }
    var entries by remember { mutableStateOf<List<JSONObject>>(emptyList()) }
    var error by remember { mutableStateOf("") }
    var reload by remember { mutableIntStateOf(0) }
    var mintDialog by remember { mutableStateOf(false) }
    var mintValue by remember { mutableStateOf("") }
    var saleEntry by remember { mutableStateOf<JSONObject?>(null) }
    var salePrice by remember { mutableStateOf("") }
    var bidEntry by remember { mutableStateOf<JSONObject?>(null) }
    var bidAmount by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    LaunchedEffect(mode, reload) {
        try {
            entries = withContext(Dispatchers.IO) {
                if (mode == "Маркет") BruliApi.nameMarket(session) else BruliApi.myNames(session)
            }
            error = ""
        } catch (e: Exception) { error = e.message ?: "Не удалось загрузить username" }
    }
    Column(Modifier.fillMaxSize().padding(16.dp)) {
        Text("Username-маркет", color = Ink, fontSize = 25.sp, fontWeight = FontWeight.Bold)
        Text("Покупай, выпускай и продавай уникальные имена", color = Dim, fontSize = 12.sp)
        Spacer(Modifier.height(8.dp))
        Row(verticalAlignment = Alignment.CenterVertically) {
            FilterChip(selected = mode == "Маркет", onClick = { mode = "Маркет" }, label = { Text("Маркет") })
            Spacer(Modifier.width(6.dp))
            FilterChip(selected = mode == "Мои", onClick = { mode = "Мои" }, label = { Text("Мои username") })
            Spacer(Modifier.weight(1f))
            TextButton(onClick = { mintDialog = true }) { Text("＋ Выпустить", color = Accent) }
        }
        if (error.isNotBlank()) Text(error, color = Color(0xFFFF7185))
        if (entries.isEmpty() && error.isBlank()) EmptyState("Пока пусто", "Здесь появятся доступные username.")
        LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            items(entries) { entry ->
                Column(Modifier.fillMaxWidth().background(Panel, RoundedCornerShape(14.dp)).padding(12.dp)) {
                    Text("@${entry.optString("value")}", color = Ink, fontWeight = FontWeight.Bold, fontSize = 18.sp)
                    Text(if (entry.optString("type") == "username") "Уникальный username" else entry.optString("type"), color = Dim, fontSize = 11.sp)
                    if (mode == "Маркет") {
                        if (!entry.isNull("auction_end")) {
                            Text("Аукцион · текущая ставка ${entry.optLong("top_bid", entry.optLong("price"))} Брюли", color = Color(0xFFFFD36E))
                            TextButton(onClick = { bidEntry = entry; bidAmount = (entry.optLong("top_bid", entry.optLong("price")) + maxOf(1, entry.optLong("top_bid") / 20)).toString() }) { Text("Сделать ставку", color = Accent) }
                        } else {
                            Text("Цена: ${entry.optLong("price")} Брюли", color = Color(0xFFFFD36E))
                            TextButton(onClick = {
                                scope.launch {
                                    try { withContext(Dispatchers.IO) { BruliApi.buyName(session, entry.optLong("id"), entry.optLong("price")) }; reload++; error = "Username куплен" }
                                    catch (e: Exception) { error = e.message ?: "Не удалось купить" }
                                }
                            }) { Text("Купить", color = Accent) }
                        }
                    } else {
                        Text(if (entry.optBoolean("active")) "Активен" else "Не активирован", color = Dim, fontSize = 12.sp)
                        Row {
                            TextButton(onClick = {
                                scope.launch {
                                    try { withContext(Dispatchers.IO) { BruliApi.toggleName(session, entry.optLong("id"), !entry.optBoolean("active")) }; reload++ }
                                    catch (e: Exception) { error = e.message ?: "Не удалось изменить" }
                                }
                            }) { Text(if (entry.optBoolean("active")) "Деактивировать" else "Активировать", color = Accent) }
                            TextButton(onClick = { saleEntry = entry; salePrice = entry.optLong("price").takeIf { it > 0 }?.toString().orEmpty() }) { Text(if (entry.optLong("price") > 0) "Цена / снять" else "Выставить", color = Accent) }
                        }
                    }
                }
            }
        }
    }
    if (mintDialog) {
        AlertDialog(
            onDismissRequest = { mintDialog = false },
            title = { Text("Выпустить username") },
            text = { Column { OutlinedTextField(value = mintValue, onValueChange = { mintValue = it.lowercase().removePrefix("@").filter { ch -> ch.isLetterOrDigit() || ch == '_' }.take(32) }, label = { Text("username") }); Text("Стоимость выпуска — 1000 Брюли", color = Dim, fontSize = 12.sp) } },
            confirmButton = {
                TextButton(enabled = mintValue.length >= 5, onClick = {
                    scope.launch {
                        try { withContext(Dispatchers.IO) { BruliApi.mintName(session, mintValue) }; mintDialog = false; mintValue = ""; mode = "Мои"; reload++ }
                        catch (e: Exception) { error = e.message ?: "Username недоступен" }
                    }
                }) { Text("Выпустить") }
            },
            dismissButton = { TextButton(onClick = { mintDialog = false }) { Text("Отмена") } }
        )
    }
    if (saleEntry != null) {
        AlertDialog(
            onDismissRequest = { saleEntry = null },
            title = { Text("Продажа @${saleEntry?.optString("value")}") },
            text = { OutlinedTextField(value = salePrice, onValueChange = { salePrice = it.filter(Char::isDigit).take(10) }, label = { Text("Цена в Брюли (пусто — снять с продажи)") }) },
            confirmButton = {
                TextButton(onClick = {
                    scope.launch {
                        try { withContext(Dispatchers.IO) { BruliApi.setNameSale(session, saleEntry!!.optLong("id"), salePrice.toLongOrNull()) }; saleEntry = null; reload++ }
                        catch (e: Exception) { error = e.message ?: "Не удалось изменить цену" }
                    }
                }) { Text("Сохранить") }
            },
            dismissButton = { TextButton(onClick = { saleEntry = null }) { Text("Отмена") } }
        )
    }
    if (bidEntry != null) {
        AlertDialog(
            onDismissRequest = { bidEntry = null },
            title = { Text("Ставка за @${bidEntry?.optString("value")}") },
            text = { OutlinedTextField(value = bidAmount, onValueChange = { bidAmount = it.filter(Char::isDigit).take(10) }, label = { Text("Сумма в Брюли") }) },
            confirmButton = {
                TextButton(onClick = {
                    scope.launch {
                        try { withContext(Dispatchers.IO) { BruliApi.bidName(session, bidEntry!!.optLong("id"), bidAmount.toLong()) }; bidEntry = null; reload++ }
                        catch (e: Exception) { error = e.message ?: "Ставка не принята" }
                    }
                }) { Text("Поставить") }
            },
            dismissButton = { TextButton(onClick = { bidEntry = null }) { Text("Отмена") } }
        )
    }
}

@Composable
private fun ProfileScreen(session: BgSession, profile: JSONObject?, onProfile: (JSONObject?) -> Unit, onLogout: () -> Unit) {
    var name by remember(profile) { mutableStateOf(profile?.optString("name").orEmpty()) }
    var bio by remember(profile) { mutableStateOf(profile?.optString("bio").orEmpty()) }
    var status by remember { mutableStateOf("") }
    var transactions by remember { mutableStateOf<List<JSONObject>>(emptyList()) }
    var avatarBitmap by remember { mutableStateOf<androidx.compose.ui.graphics.ImageBitmap?>(null) }
    var avatarBusy by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    LaunchedEffect(session.userId) {
        try { transactions = withContext(Dispatchers.IO) { BruliApi.transactions(session) } }
        catch (_: Exception) {}
    }
    LaunchedEffect(profile?.optLong("avatar")) {
        val avatarId = profile?.optLong("avatar") ?: 0L
        if (avatarId > 0) {
            try {
                val bytes = withContext(Dispatchers.IO) { BruliApi.downloadFile(session, avatarId) }
                avatarBitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap()
            } catch (_: Exception) {}
        } else avatarBitmap = null
    }
    val avatarPicker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri: Uri? ->
        if (uri != null) scope.launch {
            avatarBusy = true
            try {
                val bytes = withContext(Dispatchers.IO) {
                    context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
                        ?: throw java.io.IOException("Не удалось прочитать изображение")
                }
                val mime = context.contentResolver.getType(uri) ?: "image/jpeg"
                require(mime.startsWith("image/")) { "Выбери изображение" }
                val fileId = withContext(Dispatchers.IO) { BruliApi.uploadFile(session, bytes, "avatar-${System.currentTimeMillis()}", mime) }
                withContext(Dispatchers.IO) { BruliApi.updateAvatar(session, fileId) }
                onProfile(withContext(Dispatchers.IO) { BruliApi.profile(session) })
                avatarBitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap()
                status = "Аватар обновлён"
            } catch (e: Exception) { status = e.message ?: "Не удалось обновить аватар" }
            finally { avatarBusy = false }
        }
    }
    Column(Modifier.fillMaxSize().padding(18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("Мой профиль", color = Ink, fontSize = 25.sp, fontWeight = FontWeight.Bold)
        Box(Modifier.size(86.dp).background(Accent, CircleShape).clip(CircleShape), contentAlignment = Alignment.Center) {
            if (avatarBitmap != null) Image(avatarBitmap!!, contentDescription = "Аватар", modifier = Modifier.fillMaxSize().clip(CircleShape), contentScale = ContentScale.Crop)
            else Text(name.firstOrNull()?.uppercase() ?: "B", color = Color.White, fontSize = 32.sp, fontWeight = FontWeight.Bold)
        }
        TextButton(enabled = !avatarBusy, onClick = { avatarPicker.launch("image/*") }) { Text(if (avatarBusy) "Загрузка…" else "Изменить фото профиля", color = Accent) }
        Text("@${profile?.optString("login") ?: ""}", color = Dim)
        BgField(name, { name = it }, "Имя")
        BgField(bio, { bio = it }, "О себе")
        Text("Баланс: ${profile?.optLong("stars", 0L) ?: 0L} Брюли", color = Color(0xFFFFD36E))
        Text("История кошелька", color = Ink, fontWeight = FontWeight.Bold)
        transactions.take(5).forEach { tx ->
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(tx.optString("reason"), color = Dim, fontSize = 11.sp, modifier = Modifier.weight(1f), maxLines = 1)
                Text((if (tx.optLong("delta") > 0) "+" else "") + tx.optLong("delta") + " ✦", color = if (tx.optLong("delta") > 0) Color(0xFF76D6A5) else Color(0xFFFFA86B), fontSize = 12.sp)
            }
        }
        OutlinedButton(onClick = {
            scope.launch {
                try {
                    withContext(Dispatchers.IO) { BruliApi.claimDaily(session) }
                    onProfile(withContext(Dispatchers.IO) { BruliApi.profile(session) })
                    status = "Получено 500 Брюли"
                } catch (e: Exception) { status = e.message ?: "Бонус пока недоступен" }
            }
        }) { Text("Забрать ежедневные 500 Брюли", color = Accent) }
        Button(onClick = {
            scope.launch {
                try {
                    val updated = withContext(Dispatchers.IO) { BruliApi.updateProfile(session, name, bio) }
                    onProfile(updated); status = "Профиль сохранён"
                } catch (e: Exception) { status = e.message ?: "Ошибка сохранения" }
            }
        }, colors = ButtonDefaults.buttonColors(containerColor = Accent)) { Text("Сохранить профиль") }
        if (status.isNotBlank()) Text(status, color = Dim)
        Spacer(Modifier.weight(1f))
        OutlinedButton(onClick = onLogout, modifier = Modifier.fillMaxWidth()) { Text("Выйти из аккаунта", color = Ink) }
    }
}

@Composable
private fun AdminScreen(session: BgSession) {
    var query by remember { mutableStateOf("") }
    var users by remember { mutableStateOf<List<JSONObject>>(emptyList()) }
    var error by remember { mutableStateOf("") }
    var role by remember { mutableStateOf("") }
    var audit by remember { mutableStateOf<List<JSONObject>?>(null) }
    var busy by remember { mutableStateOf(false) }
    var reload by remember { mutableIntStateOf(0) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(session.userId) {
        try { role = withContext(Dispatchers.IO) { BruliApi.profile(session)?.optString("admin_role").orEmpty() } }
        catch (e: Exception) { error = e.message ?: "Нет доступа" }
    }
    Column(Modifier.fillMaxSize().padding(16.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text("Админ-панель", color = Ink, fontSize = 25.sp, fontWeight = FontWeight.Bold)
                Text("Текущая роль: $role", color = Dim, fontSize = 12.sp)
            }
            TextButton(onClick = {
                scope.launch {
                    try { audit = withContext(Dispatchers.IO) { BruliApi.adminAudit(session) }; error = "" }
                    catch (e: Exception) { error = e.message ?: "Не удалось открыть журнал" }
                }
            }) { Text("Журнал", color = Accent) }
        }
        BgField(query, { query = it }, "Поиск пользователя")
        Button(enabled = !busy && query.trim().length >= 2, onClick = {
            scope.launch {
                busy = true
                try { users = withContext(Dispatchers.IO) { BruliApi.adminUsers(session, query) }; error = "" }
                catch (e: Exception) { error = e.message ?: "Нет доступа" }
                finally { busy = false }
            }
        }, colors = ButtonDefaults.buttonColors(containerColor = Accent)) { Text("Искать") }
        if (error.isNotBlank()) Text(error, color = Color(0xFFFF7185))
        LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            items(users) { user ->
                Column(Modifier.fillMaxWidth().background(Panel, RoundedCornerShape(14.dp)).padding(12.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                    Text("${user.optString("name")} · @${user.optString("login")}", color = Ink, fontWeight = FontWeight.Bold)
                    Text("ID ${user.optLong("id")} · ${user.optLong("stars")} Брюли · ${user.optString("admin_role").ifBlank { "пользователь" }}", color = Dim, fontSize = 12.sp)
                    if (user.optBoolean("frozen")) Text("Ограничен: ${user.optString("freeze_reason")}", color = Color(0xFFFFA86B), fontSize = 12.sp)
                    val badges = user.optJSONArray("badges") ?: JSONArray()
                    val hasVip = (0 until badges.length()).any { badges.optString(it) == "VIP" }
                    if (hasVip) Text("Значок: VIP", color = Color(0xFFFFD36E), fontSize = 11.sp)
                    Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                        TextButton(onClick = {
                            scope.launch {
                                try { withContext(Dispatchers.IO) { BruliApi.adminVerify(session, user.optLong("id"), !user.optBoolean("verified")) }; reload++; users = withContext(Dispatchers.IO) { BruliApi.adminUsers(session, query) } }
                                catch (e: Exception) { error = e.message ?: "Ошибка" }
                            }
                        }) { Text(if (user.optBoolean("verified")) "Снять галочку" else "Верифицировать", color = Accent) }
                        TextButton(onClick = {
                            scope.launch {
                                try { withContext(Dispatchers.IO) { BruliApi.adminAdjust(session, user.optLong("id"), 100, "credit") }; users = withContext(Dispatchers.IO) { BruliApi.adminUsers(session, query) } }
                                catch (e: Exception) { error = e.message ?: "Ошибка" }
                            }
                        }) { Text("+100 ✦", color = Accent) }
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                        TextButton(onClick = {
                            scope.launch {
                                try {
                                    withContext(Dispatchers.IO) {
                                        if (user.optBoolean("frozen")) BruliApi.adminUnfreeze(session, user.optLong("id"))
                                        else BruliApi.adminFreeze(session, user.optLong("id"), "Нарушение правил BruliGram", 3600)
                                    }
                                    users = withContext(Dispatchers.IO) { BruliApi.adminUsers(session, query) }
                                } catch (e: Exception) { error = e.message ?: "Ошибка" }
                            }
                        }) { Text(if (user.optBoolean("frozen")) "Снять ограничение" else "Ограничить на час", color = Accent) }
                        if (role == "owner" && user.optString("admin_role") != "owner") {
                            TextButton(onClick = {
                                scope.launch {
                                    try {
                                        val next = if (user.optString("admin_role") == "moderator") "none" else "moderator"
                                        withContext(Dispatchers.IO) { BruliApi.adminSetRole(session, user.optLong("id"), next) }
                                        users = withContext(Dispatchers.IO) { BruliApi.adminUsers(session, query) }
                                    } catch (e: Exception) { error = e.message ?: "Ошибка роли" }
                                }
                            }) { Text(if (user.optString("admin_role") == "moderator") "Снять роль" else "Модератор", color = Accent) }
                        }
                    }
                    if (role == "owner" || role == "admin") {
                        TextButton(onClick = {
                            scope.launch {
                                try {
                                    withContext(Dispatchers.IO) { BruliApi.adminBadge(session, user.optLong("id"), "VIP", hasVip) }
                                    users = withContext(Dispatchers.IO) { BruliApi.adminUsers(session, query) }
                                } catch (e: Exception) { error = e.message ?: "Не удалось изменить значок" }
                            }
                        }) { Text(if (hasVip) "Снять VIP" else "Выдать VIP", color = Color(0xFFFFD36E)) }
                        TextButton(onClick = {
                            scope.launch {
                                try {
                                    withContext(Dispatchers.IO) { BruliApi.adminMintGift(session, user.optLong("id")) }
                                    error = "Коллекционный NFT выдан"
                                } catch (e: Exception) { error = e.message ?: "Не удалось выпустить NFT" }
                            }
                        }) { Text("Выдать NFT", color = Color(0xFFFFD36E)) }
                    }
                }
            }
        }
    }
    if (audit != null) {
        AlertDialog(
            onDismissRequest = { audit = null },
            title = { Text("Журнал действий") },
            text = {
                LazyColumn(Modifier.heightIn(max = 440.dp)) {
                    items(audit!!) { entry ->
                        Text("#${entry.optLong("id")} · ${entry.optString("action")} · user ${entry.optLong("target")}\n${entry.optString("details")}", color = Ink, fontSize = 12.sp, modifier = Modifier.padding(vertical = 5.dp))
                    }
                }
            },
            confirmButton = { TextButton(onClick = { audit = null }) { Text("Закрыть") } }
        )
    }
}

@Composable
private fun EmptyState(title: String, subtitle: String) {
    Column(Modifier.fillMaxWidth().padding(vertical = 42.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Text("✧", color = Accent, fontSize = 40.sp)
        Text(title, color = Ink, fontWeight = FontWeight.Bold)
        Text(subtitle, color = Dim, fontSize = 12.sp)
    }
}
