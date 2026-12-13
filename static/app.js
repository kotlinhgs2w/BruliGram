"use strict";
// Core: DOM helpers, auth, chat list, conversation and composer. User text only ever goes through textContent.
const $ = (sel, el = document) => el.querySelector(sel);
const S = { me: null, chats: [], folders: [], stories: [], tab: "all", chat: null, data: null, limit: 60,
  reply: null, edit: null, typing: {}, nodes: new Map(), events: null, recorder: null };
const EMOJI = ["👍", "❤️", "🔥", "😂", "😮", "😢", "🎉", "👎"];
const COMPOSE_EMOJI = "😀 😁 😂 🤣 😊 😍 😘 😎 🤔 😐 😴 😭 😡 🥳 🤝 👍 👎 👏 🙏 💪 ❤️ 💔 🔥 ✨ 🎉 🎁 🚀 ⭐ 💎 👑 🐱 ☕".split(" ");
const IMAGE_TYPES = ["image/png", "image/jpeg", "image/gif", "image/webp"];

function h(tag, props, ...kids) {
  const el = document.createElement(tag);
  for (const [key, value] of Object.entries(props || {})) {
    if (value == null || value === false) continue;
    if (key.startsWith("on")) el.addEventListener(key.slice(2), value);
    else if (key === "class") el.className = value;
    else if (key === "svg") el.innerHTML = value; // only strings produced by GiftArt
    else if (key in el && typeof value !== "string") el[key] = value;
    else el.setAttribute(key, value);
  }
  el.append(...kids.flat(Infinity).filter((k) => k != null && k !== false && k !== ""));
  return el;
}

async function api(method, data = {}) {
  const res = await fetch("/api/" + method, { method: "POST", headers: { "X-Orbit": "1", "Content-Type": "application/json" }, body: JSON.stringify(data) });
  const out = await res.json().catch(() => ({}));
  if (!res.ok) {
    if (res.status === 401 && S.me) location.reload();
    throw new Error(out.error || "ошибка " + res.status);
  }
  return out;
}

function toast(text) {
  const el = $("#toast");
  el.textContent = text;
  el.classList.add("show");
  clearTimeout(toast.timer);
  toast.timer = setTimeout(() => el.classList.remove("show"), 3500);
}
// wraps UI handlers so a failed request is always shown to the user
const act = (fn) => async (...args) => { try { return await fn(...args); } catch (err) { toast(err.message); } };

async function upload(blob, name) {
  if (blob.size > 25 * 1024 * 1024) throw new Error("файл больше 25 МБ");
  const res = await fetch("/api/upload", { method: "POST", headers: { "X-Orbit": "1", "X-Filename": encodeURIComponent(name), "Content-Type": (blob.type || "application/octet-stream").split(";")[0] }, body: blob });
  const out = await res.json();
  if (!res.ok) throw new Error(out.error);
  return out.id;
}

function pickFile(accept, done) {
  const input = h("input", { type: "file", accept, onchange: act(async () => input.files[0] && done(input.files[0])) });
  input.click();
}

const time = (ts) => new Date(ts * 1000).toLocaleTimeString("ru", { hour: "2-digit", minute: "2-digit" });
const day = (ts) => new Date(ts * 1000).toLocaleDateString("ru", { day: "numeric", month: "long" });
const short = (ts) => (day(ts) === day(Date.now() / 1000) ? time(ts) : new Date(ts * 1000).toLocaleDateString("ru", { day: "2-digit", month: "2-digit" }));
const seen = (u) => (u.online ? "в сети" : "был(а) " + short(u.last_seen));

function avatar(file, name, id, size = 48) {
  const el = h("div", { class: "avatar", style: `width:${size}px;height:${size}px;font-size:${size * .4}px;--hue:${(id * 67) % 360}` });
  if (file) el.append(h("img", { src: "/files/" + file, alt: "" }));
  else el.textContent = ([...(name || "?")][0] || "?").toUpperCase();
  return el;
}
const wearIcon = (user) => user?.wear && h("span", { class: "wear", title: user.wear.title + " #" + user.wear.serial, svg: GiftArt.render(user.wear, 20, true) });

/* ---------- modal & context menu ---------- */
function modal(title, ...body) {
  const close = () => { back.remove(); back.onclose?.(); };
  const back = h("div", { class: "modal-back", onmousedown: (e) => e.target === back && close() },
    h("div", { class: "modal" }, h("header", {}, h("b", {}, title), h("button", { class: "icon", onclick: close, "aria-label": "закрыть" }, "✕")), h("div", { class: "modal-body" }, body)));
  document.body.append(back);
  back.close = close;
  return back;
}
const closeMenu = () => $(".menu")?.remove();
function menu(event, items, top) {
  event.preventDefault();
  event.stopPropagation();
  closeMenu();
  const el = h("div", { class: "menu" }, top, items.filter(Boolean).map(([label, fn, danger]) =>
    h("button", { class: danger ? "danger" : "", onclick: () => { closeMenu(); act(fn)(); } }, label)));
  document.body.append(el);
  el.style.left = Math.max(8, Math.min(event.clientX, innerWidth - el.offsetWidth - 8)) + "px";
  el.style.top = Math.max(8, Math.min(event.clientY, innerHeight - el.offsetHeight - 8)) + "px";
}
document.addEventListener("click", (e) => { if (!e.target.closest(".menu")) closeMenu(); });
document.addEventListener("keydown", (e) => {
  if (e.key !== "Escape") return;
  closeMenu();
  const top = [...document.querySelectorAll(".modal-back")].pop();
  if (top) top.close();
});

function form(title, fields, submit, label = "Сохранить") {
  const inputs = {};
  const rows = fields.map(([key, text, value = "", type = "text"]) => {
    inputs[key] = h("input", { type, name: key });
    if (type === "checkbox") inputs[key].checked = Boolean(value); else inputs[key].value = value;
    return h("label", { class: type === "checkbox" ? "row" : "" }, text, inputs[key]);
  });
  const box = modal(title, h("form", { onsubmit: act(async (e) => {
    e.preventDefault();
    const values = Object.fromEntries(Object.entries(inputs).map(([k, el]) => [k, el.type === "checkbox" ? el.checked : el.value]));
    await submit(values);
    box.close();
  }) }, rows, h("button", { class: "primary" }, label)));
  rows[0]?.querySelector("input").focus();
  return box;
}

/* ---------- auth ---------- */
// Supabase email/password auth is enabled when the server has its public project settings.
async function showAuth() {
  let registering = false;
  const config = await fetch("/api/config").then((r) => r.json()).catch(() => ({ supabase_auth: false }));
  const supabaseAuth = Boolean(config.supabase_auth);
  const identity = h("input", { type: supabaseAuth ? "email" : "text",
    placeholder: supabaseAuth ? "Электронная почта" : "Логин (или коллекционный юз / номер)",
    autocomplete: "username", required: true });
  const password = h("input", { type: "password", placeholder: "Пароль (от 8 символов)", autocomplete: "current-password", minlength: "8", required: true });
  const username = h("input", { placeholder: "Уникальный username (например, alex_123)", maxlength: "32", minlength: "3", pattern: "[a-z][a-z0-9_]{2,31}", autocomplete: "username", hidden: true });
  const name = h("input", { placeholder: "Имя в профиле (необязательно)", maxlength: "64", hidden: true });
  const button = h("button", { class: "primary" }, "Войти");
  const swap = h("button", { type: "button", class: "link", onclick: () => {
    registering = !registering;
    username.hidden = !registering || !supabaseAuth;
    username.required = registering && supabaseAuth;
    name.hidden = !registering;
    name.required = !registering && !supabaseAuth;
    button.textContent = registering ? "Создать аккаунт" : "Войти";
    swap.textContent = registering ? "У меня уже есть аккаунт" : "Регистрация";
  } }, "Регистрация");
  $("#root").replaceChildren(h("form", { class: "auth", onsubmit: act(async (e) => {
    e.preventDefault();
    const credentials = supabaseAuth
      ? { email: identity.value.trim(), password: password.value,
          username: username.value.trim().toLowerCase(), name: name.value.trim() }
      : { login: identity.value.trim(), password: password.value, name: name.value.trim() };
    await api(registering ? "register" : "login", credentials);
    await start();
  }) }, h("div", { class: "logo" }, "◎"), h("h1", {}, "Брюлиграм"),
    h("p", {}, supabaseAuth ? "Регистрация: почта, пароль и уникальный username. Подтверждение почты отключено." : "Свой мессенджер. Для локального режима придумай отдельный логин и пароль."),
    identity, username, name, password, button, swap));
}

/* ---------- state sync ---------- */
async function start() {
  await loadState();
  buildLayout();
  renderList();
  await loadStories();
  S.events = new EventSource("/api/events");
  S.events.onmessage = (e) => onEvent(JSON.parse(e.data));
  S.events.onopen = () => scheduleSync();
}

async function loadState() {
  const data = await api("state");
  S.me = data.me;
  S.chats = data.chats;
  S.folders = data.folders;
  const unread = S.chats.reduce((n, c) => n + (c.muted ? 0 : c.unread), 0);
  document.title = unread ? `(${unread}) Orbit` : "Orbit";
}

function onEvent(ev) {
  if (ev.type === "typing") {
    S.typing[ev.chat_id] = { name: ev.name, until: Date.now() + 3000 };
    renderHeader();
    setTimeout(renderHeader, 3100);
  } else if (ev.type === "call") Calls.onSignal(ev);
  else {
    if (ev.type === "gift") toast("🎁 Тебе прислали подарок");
    scheduleSync();
  }
}

let syncTimer = null, syncing = false, syncAgain = false;
function scheduleSync() {
  clearTimeout(syncTimer);
  syncTimer = setTimeout(sync, 60);
}
async function sync() {
  if (syncing) { syncAgain = true; return; }
  syncing = true;
  try {
    const before = new Map(S.chats.map((c) => [c.id, c.last?.id]));
    await loadState();
    for (const c of S.chats) {
      if (document.hidden && c.last && !c.last.mine && !c.muted && c.last.id !== before.get(c.id) && window.Notification?.permission === "granted") {
        new Notification(c.title, { body: preview(c.last), tag: "chat" + c.id });
      }
    }
    renderList();
    if (S.chat && !S.chats.some((c) => c.id === S.chat)) closeChat();
    if (S.chat) await loadMessages();
  } catch (err) {
    toast(err.message);
  } finally {
    syncing = false;
    if (syncAgain) { syncAgain = false; scheduleSync(); }
  }
}

async function loadStories() {
  S.stories = (await api("stories")).stories;
  renderStories();
}
setInterval(() => S.me && loadStories().catch(() => {}), 30000);

/* ---------- layout & chat list ---------- */
function buildLayout() {
  const search = h("input", { class: "search", placeholder: "Поиск людей, каналов, сообщений", oninput: () => {
    clearTimeout(search.timer);
    search.timer = setTimeout(act(runSearch), 250);
  } });
  $("#root").replaceChildren(h("div", { class: "layout" },
    h("aside", {},
      h("div", { class: "top" }, h("button", { class: "icon", "aria-label": "меню", onclick: mainMenu }, "☰"), search,
        h("button", { class: "icon", title: "Маркет и подарки", onclick: act(() => Shop.open()) }, "🎁")),
      h("div", { id: "stories" }), h("nav", { id: "tabs" }), h("div", { id: "list" })),
    h("main", { id: "main" }, h("div", { class: "empty" }, "Выбери чат или найди человека через поиск")),
    h("nav", { class: "mobile-bottom-nav", "aria-label": "Основная навигация" },
      h("button", { onclick: () => closeChat(), title: "Чаты" }, "◫ Чаты"),
      h("button", { onclick: () => $(".search")?.focus(), title: "Контакты" }, "⌕ Контакты"),
      h("button", { onclick: (e) => mainMenu(e), title: "Настройки" }, "⚙ Настройки"))));
}

function mainMenu(e) {
  menu(e, [
    ["👤 Мой профиль", () => Profile.open(S.me.id)],
    ["✏️ Изменить профиль", () => Profile.edit()],
    ["🔴 Брюли: " + (S.me.bruli ?? S.me.stars), () => Shop.open("wallet")],
    ["🎁 Коллекция и маркет", () => Shop.open()],
    S.me.admin_role && ["🛡 Панель управления", () => AdminPanel.open()],
    ["🏷 Юзы и номера", () => Shop.open("names")],
    ["👥 Новая группа", () => newChat("group")],
    ["📢 Новый канал", () => newChat("channel")],
    ["📁 Новая папка", newFolder],
    ["🔖 Избранное", () => openChat(S.chats.find((c) => c.type === "saved").id)],
    ["📷 Добавить историю", () => Stories.add()],
    ["🌓 Сменить тему", () => setTheme(document.documentElement.dataset.theme === "light" ? "dark" : "light")],
    window.Notification?.permission === "default" && ["🔔 Включить уведомления", () => Notification.requestPermission()],
    window.OrbitApp && ["🔧 Адрес сервера", () => OrbitApp.changeServer()],
    ["🚪 Выйти", async () => { await api("logout"); location.reload(); }, true],
  ]);
}

function setTheme(theme) {
  document.documentElement.dataset.theme = theme;
  try { localStorage.setItem("orbit-theme", theme); } catch { /* storage may be unavailable */ }
}

function newChat(type) {
  const people = S.chats.filter((c) => c.type === "private");
  const fields = [["title", "Название"], ["about", "Описание"], ["username", "Публичный username (пусто = закрытый)"]];
  fields.push(...people.map((c) => ["u" + c.peer.id, "Добавить: " + c.title, false, "checkbox"]));
  form(type === "group" ? "Новая группа" : "Новый канал", fields, async (v) => {
    const members = people.filter((c) => v["u" + c.peer.id]).map((c) => c.peer.id);
    const out = await api("create_chat", { type, title: v.title, about: v.about, username: v.username, members });
    await openChat(out.chat_id);
  }, "Создать");
}

function newFolder() {
  form("Новая папка", [["name", "Название"], ...S.chats.map((c) => ["c" + c.id, c.title, false, "checkbox"])],
    (v) => api("folder_save", { name: v.name, chats: S.chats.filter((c) => v["c" + c.id]).map((c) => c.id) }), "Создать");
}

function preview(last) {
  const kinds = { photo: "🖼 Фото", voice: "🎤 Голосовое", video: "📹 Видео", file: "📎 Файл", sticker: "Стикер", gift: "🎁 Подарок", poll: "📊 Опрос" };
  return kinds[last.kind] ? kinds[last.kind] + (last.text ? " " + last.text : "") : last.text;
}

function renderList() {
  const tabs = [["all", "Все"], ["private", "Личные"], ["group", "Группы"], ["channel", "Каналы"],
    ...S.folders.map((f) => ["f" + f.id, f.name]), ["archive", "Архив"]];
  $("#tabs").replaceChildren(...tabs.map(([id, label]) => h("button", {
    class: S.tab === id ? "active" : "", onclick: () => { S.tab = id; renderList(); },
    oncontextmenu: id.startsWith("f") && ((e) => menu(e, [["Удалить папку", async () => { S.tab = "all"; await api("folder_delete", { id: Number(id.slice(1)) }); }, true]])),
  }, label)));
  if ($(".search").value.trim()) return;
  const folder = S.folders.find((f) => "f" + f.id === S.tab);
  const shown = S.chats.filter((c) => {
    if (S.tab === "archive") return c.archived;
    if (folder) return folder.chats.includes(c.id);
    return !c.archived && (S.tab === "all" || c.type === S.tab);
  }).sort((a, b) => (b.pinned - a.pinned) || ((b.last?.id || 0) - (a.last?.id || 0)));
  $("#list").replaceChildren(...shown.map(chatRow));
  if (!shown.length) $("#list").append(h("p", { class: "hint" }, "Здесь пока пусто"));
  renderHeader();
}

function chatRow(c) {
  const flag = (name, on) => api("chat_flag", { chat_id: c.id, flag: name, on });
  return h("div", { class: "chat-row" + (S.chat === c.id ? " active" : ""), onclick: act(() => openChat(c.id)), oncontextmenu: (e) => menu(e, [
    [c.pinned ? "Открепить" : "📌 Закрепить", () => flag("pinned", !c.pinned)],
    [c.muted ? "Включить звук" : "🔕 Без звука", () => flag("muted", !c.muted)],
    [c.archived ? "Из архива" : "🗄 В архив", () => flag("archived", !c.archived)],
  ]) },
    c.type === "saved" ? h("div", { class: "avatar saved" }, "🔖") : avatar(c.avatar, c.title, c.peer?.id || c.id),
    h("div", { class: "grow" },
      h("div", { class: "line" }, h("b", {}, c.type === "group" ? "👥 " : c.type === "channel" ? "📢 " : "", c.title), wearIcon(c.peer), c.muted ? "🔕" : "", h("span", { class: "grow" }), h("small", {}, c.last ? short(c.last.created) : "")),
      h("div", { class: "line" }, h("span", { class: "preview grow" }, c.last ? (c.type === "group" ? c.last.sender + ": " : "") + preview(c.last) : ""),
        c.pinned ? "📌" : "", c.unread ? h("span", { class: "badge" + (c.muted ? " muted" : "") }, String(c.unread)) : "")),
    c.peer?.online ? h("i", { class: "online" }) : "");
}

async function runSearch() {
  const q = $(".search").value.trim();
  if (!q) return renderList();
  const out = await api("search", { q });
  if ($(".search").value.trim() !== q) return;
  const row = (icon, title, sub, onclick) => h("div", { class: "chat-row", onclick: act(onclick) }, icon, h("div", { class: "grow" }, h("b", {}, title), h("div", { class: "preview" }, sub)));
  $("#list").replaceChildren(
    ...out.users.map((u) => row(avatar(u.avatar, u.name, u.id), u.name, "@" + u.login, async () => openChat((await api("open_private", { user_id: u.id })).chat_id))),
    ...out.chats.map((c) => row(avatar(c.avatar, c.title, c.id), c.title, (c.type === "channel" ? "канал @" : "группа @") + c.username, async () => openChat((await api("join", { chat_id: c.id })).chat_id))),
    ...out.messages.map((m) => row(h("div", { class: "avatar saved" }, "💬"), S.chats.find((c) => c.id === m.chat_id)?.title || "", m.text, async () => {
      await openChat(m.chat_id, 1000);
      const node = $(`[data-id="${m.id}"]`);
      node?.scrollIntoView({ block: "center" });
      node?.classList.add("flash");
    })));
  if (!$("#list").children.length) $("#list").append(h("p", { class: "hint" }, "Ничего не найдено"));
}

/* ---------- conversation ---------- */
const current = () => S.chats.find((c) => c.id === S.chat);
const draftKey = () => `orbit-draft-${S.me.id}-${S.chat}`;

async function openChat(id, limit = 60) {
  if (!S.chats.some((c) => c.id === id)) await loadState();
  cancelRecording();
  Object.assign(S, { chat: id, data: null, limit, reply: null, edit: null });
  S.nodes.clear();
  $(".search").value = "";
  const c = current();
  const canPost = c.type !== "channel" || c.role !== "member";
  $("#main").replaceChildren(h("header", { id: "chat-head" }), h("div", { id: "pinned" }), h("div", { id: "messages" }), canPost ? composer() : h("footer", { class: "readonly" }, "Только администраторы пишут в этот канал"));
  document.body.classList.add("in-chat");
  renderList();
  await loadMessages(true);
}

function closeChat() {
  cancelRecording();
  S.chat = null;
  document.body.classList.remove("in-chat");
  $("#main").replaceChildren(h("div", { class: "empty" }, "Выбери чат"));
}

function renderHeader() {
  const c = current(), head = $("#chat-head");
  if (!c || !head) return;
  const typing = S.typing[c.id]?.until > Date.now() ? S.typing[c.id].name : null;
  const status = typing ? typing + " печатает…" : c.type === "private" ? seen(c.peer) : c.type === "saved" ? "сообщения для себя" : `${c.members} ${c.type === "channel" ? "подписчиков" : "участников"}`;
  const info = () => (c.type === "private" ? Profile.open(c.peer.id) : c.type === "saved" ? Profile.open(S.me.id) : Profile.chat(c.id));
  head.replaceChildren(
    h("button", { class: "icon back", onclick: closeChat, "aria-label": "назад" }, "←"),
    h("div", { class: "who", onclick: act(info) }, avatar(c.avatar, c.title, c.peer?.id || c.id, 40), h("div", {}, h("b", {}, c.title, wearIcon(c.peer)), h("small", {}, status))),
    c.type === "private" ? h("button", { class: "icon", title: "Аудиозвонок", onclick: act(() => Calls.start(c.peer, false)) }, "📞") : "",
    c.type === "private" ? h("button", { class: "icon", title: "Видеозвонок", onclick: act(() => Calls.start(c.peer, true)) }, "🎥") : "",
    c.type === "private" ? h("button", { class: "icon", title: "Подарить", onclick: act(() => Shop.open("shop", c.peer)) }, "🎁") : "",
    h("button", { class: "icon", "aria-label": "ещё", onclick: (e) => menu(e, [
      ["ℹ️ Информация", info],
      [c.muted ? "Включить звук" : "Без звука", () => api("chat_flag", { chat_id: c.id, flag: "muted", on: !c.muted })],
      c.type !== "saved" && [c.type === "private" ? "Удалить чат у обоих" : c.role === "owner" ? "Удалить для всех" : "Покинуть", async () => {
        if (confirm("Точно? Это нельзя отменить.")) await api("leave", { chat_id: c.id });
      }, true],
    ]) }, "⋮"));
}

async function loadMessages(forceBottom = false) {
  const chat = S.chat, data = await api("messages", { chat_id: chat, limit: S.limit });
  if (chat !== S.chat) return;
  const box = $("#messages");
  const atBottom = forceBottom || box.scrollHeight - box.scrollTop - box.clientHeight < 80;
  const oldHeight = box.scrollHeight, oldTop = box.scrollTop;
  S.data = data;
  renderHeader();
  const nodes = [];
  if (data.messages.length >= S.limit && S.limit < 1000) {
    nodes.push(h("button", { class: "link", onclick: act(async () => { S.limit = Math.min(1000, S.limit + 100); await loadMessages(); }) }, "Загрузить старые"));
  }
  let lastDay = "";
  for (const m of data.messages) {
    if (day(m.created) !== lastDay) nodes.push(h("div", { class: "day" }, (lastDay = day(m.created))));
    // reuse unchanged nodes so playing audio and video is not restarted by every update
    const sig = JSON.stringify({ ...m, sender: [m.sender.id, m.sender.name, m.sender.avatar, m.sender.wear?.id] });
    let entry = S.nodes.get(m.id);
    if (!entry || entry.sig !== sig) S.nodes.set(m.id, (entry = { sig, node: bubble(m) }));
    nodes.push(entry.node);
  }
  if (!data.messages.length) nodes.push(h("div", { class: "empty" }, "Сообщений пока нет"));
  for (const s of data.scheduled) {
    nodes.push(h("div", { class: "day" }, `⏰ ${short(s.send_at)}: ${s.text} `, h("button", { class: "link", onclick: act(() => api("scheduled_cancel", { id: s.id })) }, "отменить")));
  }
  const keep = new Set(nodes);
  for (const child of [...box.children]) if (!keep.has(child)) child.remove();
  nodes.forEach((node, i) => { if (box.children[i] !== node) box.insertBefore(node, box.children[i] || null); });
  box.scrollTop = atBottom ? box.scrollHeight : oldTop + (box.scrollHeight - oldHeight);
  const pin = data.pins[0];
  $("#pinned").replaceChildren(...(pin ? [h("div", { class: "pin-bar", onclick: () => $(`[data-id="${pin.id}"]`)?.scrollIntoView({ block: "center", behavior: "smooth" }) },
    h("b", {}, "📌 Закреплено" + (data.pins.length > 1 ? ` (${data.pins.length})` : "")), h("span", {}, preview(pin)))] : []));
  markRead();
}

function markRead() {
  const last = S.data?.messages.at(-1), c = current();
  if (last && c?.unread && !document.hidden) api("read", { chat_id: S.chat, upto: last.id }).catch((e) => toast(e.message));
}
document.addEventListener("visibilitychange", markRead);

function linkify(text) {
  return text.split(/(https?:\/\/[^\s<>"]+)/g).map((part, i) => (i % 2 ? h("a", { href: part, target: "_blank", rel: "noopener noreferrer" }, part) : part));
}

function media(m) {
  const url = m.file && "/files/" + m.file.id;
  if (m.kind === "photo") return h("img", { class: "photo", src: url, alt: m.file.name, onclick: () => modal(m.file.name, h("img", { class: "full", src: url })) });
  if (m.kind === "voice") return h("audio", { controls: true, src: url, preload: "metadata" });
  if (m.kind === "video") return h("video", { controls: true, src: url, preload: "metadata", class: m.file.name.startsWith("circle.") ? "circle" : "photo" });
  if (m.kind === "file") return h("a", { class: "file", href: url, download: m.file.name }, "📎 ", m.file.name, h("small", {}, ` ${(m.file.size / 1024).toFixed(0)} КБ`));
  if (m.kind === "sticker") return h("div", { svg: GiftArt.sticker(m.extra.sticker) });
  if (m.kind === "gift") {
    if (!m.gift) return h("i", {}, "Подарок обменян на Брюли");
    return h("div", { class: "gift-msg", onclick: act(() => Shop.detail(m.gift)) }, h("div", { svg: GiftArt.render(m.gift, 150) }),
      h("b", {}, m.gift.title + (m.gift.serial ? " #" + m.gift.serial : "")), h("small", {}, m.gift.serial ? "коллекционный NFT" : "подарок"));
  }
  if (m.kind === "poll") {
    const total = m.poll.counts.reduce((a, b) => a + b, 0);
    return h("div", { class: "poll" }, h("b", {}, m.text), m.extra.options.map((option, i) => {
      const pct = total ? Math.round((m.poll.counts[i] / total) * 100) : 0;
      return h("button", { class: m.poll.mine === i ? "mine" : "", style: `--pct:${pct}%`, onclick: act(() => api("vote", { id: m.id, option: i })) }, h("span", {}, option), h("span", {}, pct + "%"));
    }), h("small", {}, "Голосов: " + total));
  }
  return null;
}

function bubble(m) {
  const c = current(), mine = m.sender.id === S.me.id;
  if (m.kind === "system") return h("div", { class: "day", "data-id": m.id }, m.text);
  const el = h("div", { class: `msg ${mine ? "mine" : ""} ${["sticker", "gift"].includes(m.kind) ? "bare" : ""}`, "data-id": m.id, oncontextmenu: (e) => messageMenu(e, m) },
    c.type === "group" && !mine ? h("b", { class: "author", onclick: act(() => Profile.open(m.sender.id)) }, m.sender.name, wearIcon(m.sender)) : "",
    m.fwd ? h("div", { class: "fwd" }, "Переслано от " + m.fwd) : "",
    m.reply ? h("div", { class: "quote" }, h("b", {}, m.reply.name), h("span", {}, preview(m.reply))) : "",
    media(m),
    m.text && !["poll", "gift"].includes(m.kind) ? h("div", { class: "text" }, linkify(m.text)) : m.kind === "gift" && m.text ? h("div", { class: "text" }, m.text) : "",
    m.reactions.length ? h("div", { class: "reactions" }, m.reactions.map((r) => h("button", { class: r.mine ? "mine" : "", onclick: act(() => api("react", { id: m.id, emoji: r.emoji })) }, `${r.emoji} ${r.count}`))) : "",
    h("div", { class: "meta" }, m.pinned ? "📌 " : "", m.edited ? "изм. " : "", time(m.created), mine && c.type !== "saved" && c.type !== "channel" ? (m.read ? " ✓✓" : " ✓") : ""),
    h("button", { class: "more", "aria-label": "действия", onclick: (e) => messageMenu(e, m) }, "⋯"));
  return el;
}

function messageMenu(e, m) {
  const c = current(), mine = m.sender.id === S.me.id, admin = c.role !== "member" && ["group", "channel"].includes(c.type);
  const canPost = c.type !== "channel" || admin;
  menu(e, [
    canPost && ["↩️ Ответить", () => { S.reply = m; S.edit = null; renderContext(); }],
    mine && !m.fwd && ["text", "file", "photo", "video"].includes(m.kind) && canPost && ["✏️ Изменить", () => { S.edit = m; S.reply = null; $("#text").value = m.text; renderContext(); }],
    m.text && ["📋 Копировать", () => navigator.clipboard.writeText(m.text)],
    m.kind !== "gift" && ["➡️ Переслать", () => forward(m)],
    (admin || ["private", "saved"].includes(c.type)) && [m.pinned ? "Открепить" : "📌 Закрепить", () => api("pin_message", { id: m.id, on: !m.pinned })],
    ["🗑 Удалить у меня", () => api("delete", { id: m.id }), true],
    (mine || admin || c.type === "private") && ["🗑 Удалить у всех", () => api("delete", { id: m.id, for_all: true }), true],
  ], h("div", { class: "emoji-row" }, EMOJI.map((emoji) => h("button", { onclick: act(async () => { closeMenu(); await api("react", { id: m.id, emoji }); }) }, emoji))));
}

function chatPicker(title, onPick, filter = () => true) {
  const box = modal(title, S.chats.filter(filter).map((c) => h("div", { class: "chat-row", onclick: act(async () => { box.close(); await onPick(c); }) },
    avatar(c.avatar, c.title, c.peer?.id || c.id, 36), h("b", {}, c.title))));
}
const forward = (m) => chatPicker("Переслать в…", async (c) => { await api("forward", { id: m.id, chat_id: c.id }); await openChat(c.id); },
  (c) => c.type !== "channel" || c.role !== "member");

/* ---------- composer ---------- */
function renderContext() {
  const target = S.edit || S.reply;
  $("#context")?.replaceChildren(...(target ? [h("div", { class: "pin-bar" }, h("b", {}, S.edit ? "Редактирование" : "Ответ: " + target.sender.name), h("span", {}, preview(target)),
    h("button", { class: "icon", onclick: () => { if (S.edit) $("#text").value = ""; S.edit = S.reply = null; renderContext(); } }, "✕"))] : []));
  if (target) $("#text").focus();
}

async function sendMessage(extra) {
  await api("send", { chat_id: S.chat, reply_to: S.reply?.id ?? null, ...extra });
  S.reply = null;
  renderContext();
  await loadMessages(true);
}

async function sendFile(file) {
  const kind = IMAGE_TYPES.includes(file.type) ? "photo" : /^video\/(mp4|webm)$/.test(file.type) ? "video" : "file";
  const chat = S.chat;
  toast("Загрузка…");
  const file_id = await upload(file, file.name);
  if (chat === S.chat) await sendMessage({ kind, file_id, text: "" });
}

function composer() {
  let lastTyping = 0, sending = false;
  const input = h("textarea", { id: "text", rows: "1", placeholder: "Сообщение", maxlength: "4096", oninput: () => {
    try { if (!S.edit) localStorage.setItem(draftKey(), input.value); } catch { /* drafts are optional */ }
    if (Date.now() - lastTyping > 2500 && input.value) { lastTyping = Date.now(); api("typing", { chat_id: S.chat }).catch(() => {}); }
  }, onkeydown: (e) => { if (e.key === "Enter" && !e.shiftKey && !e.isComposing) { e.preventDefault(); submit(); } },
  onpaste: (e) => { const file = e.clipboardData.files[0]; if (file) { e.preventDefault(); act(sendFile)(file); } } });
  try { input.value = localStorage.getItem(draftKey()) || ""; } catch { /* drafts are optional */ }

  const submit = act(async (sendAt) => {
    const text = input.value.trim();
    if (!text || sending) return;
    sending = true;
    try {
      if (S.edit) { await api("edit", { id: S.edit.id, text }); S.edit = null; renderContext(); }
      else await sendMessage({ kind: "text", text, send_at: sendAt });
      input.value = "";
      try { localStorage.removeItem(draftKey()); } catch { /* drafts are optional */ }
    } finally { sending = false; }
  });

  const attach = (e) => menu(e, [
    ["🖼 Фото или видео", () => pickFile("image/*,video/mp4,video/webm", sendFile)],
    ["📎 Файл", () => pickFile("", sendFile)],
    ["📊 Опрос", pollForm],
    ["📹 Видеокружок", () => record(true)],
    ["⏰ Отправить позже", () => {
      if (!input.value.trim()) throw new Error("сначала напиши текст");
      form("Отложенная отправка", [["when", "Когда", "", "datetime-local"]], async (v) => {
        const at = Math.floor(new Date(v.when).getTime() / 1000);
        if (!at) throw new Error("укажи дату");
        await submit(at);
      }, "Запланировать");
    }],
  ]);
  const picker = (e) => {
    const panel = h("div", { class: "picker" },
      h("div", {}, COMPOSE_EMOJI.map((x) => h("button", { onclick: () => { input.setRangeText(x, input.selectionStart, input.selectionEnd, "end"); input.focus(); } }, x))),
      h("div", {}, Array.from({ length: GiftArt.stickerCount }, (_, i) => h("button", { svg: GiftArt.sticker(i, 56), onclick: act(async () => { closeMenu(); await sendMessage({ kind: "sticker", sticker: i }); }) }))));
    menu(e, [], panel);
  };
  return h("footer", {}, h("div", { id: "context" }), h("div", { id: "recording" }),
    h("div", { class: "composer" },
      h("button", { class: "icon", title: "Прикрепить", onclick: attach }, "📎"), input,
      h("button", { class: "icon", title: "Эмодзи и стикеры", onclick: picker }, "😊"),
      h("button", { class: "icon", title: "Голосовое", onclick: act(() => record(false)) }, "🎤"),
      h("button", { class: "icon send", title: "Отправить", onclick: () => submit() }, "➤")));
}

function pollForm() {
  form("Новый опрос", [["q", "Вопрос"], ...[1, 2, 3, 4, 5].map((i) => ["o" + i, "Вариант " + i])],
    (v) => sendMessage({ kind: "poll", text: v.q, options: [1, 2, 3, 4, 5].map((i) => v["o" + i].trim()).filter(Boolean) }), "Создать");
}

async function record(video) {
  if (S.recorder) return;
  if (!navigator.mediaDevices?.getUserMedia) throw new Error("микрофон/камера доступны только на localhost или по HTTPS");
  const chat = S.chat;
  const stream = await navigator.mediaDevices.getUserMedia({ audio: true, video: video && { width: 360, height: 360, facingMode: "user" } });
  if (chat !== S.chat || S.recorder) return stream.getTracks().forEach((t) => t.stop());
  const recorder = new MediaRecorder(stream), chunks = [];
  let send = false;
  recorder.ondataavailable = (e) => chunks.push(e.data);
  recorder.onstop = act(async () => {
    stream.getTracks().forEach((t) => t.stop());
    clearInterval(timer);
    S.recorder = null;
    $("#recording")?.replaceChildren();
    if (!send || chat !== S.chat) return;
    const type = recorder.mimeType.split(";")[0] || (video ? "video/webm" : "audio/webm");
    const name = (video ? "circle." : "voice.") + type.split("/")[1];
    const file_id = await upload(new Blob(chunks, { type }), name);
    await sendMessage({ kind: video ? "video" : "voice", file_id, text: "" });
  });
  const clock = h("span", {}, "0:00"), started = Date.now();
  const timer = setInterval(() => {
    const s = Math.floor((Date.now() - started) / 1000);
    clock.textContent = `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
    if (s >= (video ? 60 : 600)) { send = true; recorder.stop(); }
  }, 500);
  S.recorder = { cancel: () => recorder.state !== "inactive" && recorder.stop() };
  const camera = video && h("video", { class: "circle", muted: true, autoplay: true });
  if (camera) camera.srcObject = stream;
  $("#recording").replaceChildren(h("div", { class: "pin-bar" }, camera || "", h("b", {}, "● Запись "), clock,
    h("button", { class: "link", onclick: () => recorder.stop() }, "Отмена"),
    h("button", { class: "link", onclick: () => { send = true; recorder.stop(); } }, "Отправить")));
  recorder.start();
}
function cancelRecording() { S.recorder?.cancel(); }

window.addEventListener("DOMContentLoaded", async () => {
  try { document.documentElement.dataset.theme = localStorage.getItem("orbit-theme") || "dark"; } catch { document.documentElement.dataset.theme = "dark"; }
  try { await start(); } catch { S.me = null; showAuth(); }
});
