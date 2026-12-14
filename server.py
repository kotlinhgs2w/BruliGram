#!/usr/bin/env python3
"""Orbit messenger server. Python 3.10+, standard library only."""
import argparse
import hashlib
import hmac
import json
import mimetypes
import os
import queue
import re
import secrets
import sqlite3
import ssl
import threading
import time
import urllib.error
import urllib.request
import uuid
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, unquote, urlparse

ROOT = Path(__file__).resolve().parent
STATIC = ROOT / "static"
MAX_JSON = 256 * 1024
MAX_UPLOAD = 25 * 1024 * 1024
START_STARS = 5000
DAILY_STARS = 500
MAX_PINNED_GIFTS = 6
STORY_TTL = 86400
INLINE_MIME = {"image/png", "image/jpeg", "image/gif", "image/webp",
               "audio/webm", "audio/ogg", "audio/mpeg", "audio/mp4", "audio/wav",
               "video/mp4", "video/webm"}
LOGIN_RE = re.compile(r"^[a-z][a-z0-9_]{4,31}$")
NAME_RE = re.compile(r"^[a-z][a-z0-9_]{2,31}$")

# id: (title, price, supply, convert value)
GIFTS = {
    "star": ("Звёздный коллекционер", 50, 100000, 40),
    "heart": ("Алмазное сердце", 75, 50000, 60),
    "cake": ("Хрустальный гриб", 100, 30000, 80),
    "potion": ("Изумрудный дух", 150, 15000, 120),
    "rocket": ("Рубиновая комета", 250, 8000, 200),
    "lantern": ("Мистический фонарь", 300, 6000, 240),
    "cat": ("Космический кот", 500, 3000, 400),
    "crystal": ("Кристальный дракон", 750, 2000, 600),
    "planet": ("Космическая черепаха", 1000, 1000, 800),
    "crown": ("Ониксовая корона", 2500, 500, 2000),
    "fox": ("Неоновая лиса", 650, 3000, 500),
    "knight": ("Пиксельный рыцарь", 900, 2000, 700),
    "bear": ("Бархатный медведь", 550, 3500, 420),
    "owl": ("Золотая сова", 600, 2500, 460),
    "robot": ("Ледяной робот", 700, 2200, 520),
    "clover": ("Счастливый клевер", 300, 6000, 220),
    "raven": ("Полуночный ворон", 620, 2500, 480),
    "prince": ("Солнечный принц", 850, 1500, 650),
    "mask": ("Королевская маска", 750, 1800, 580),
    "whale": ("Сапфировый кит", 700, 2000, 520),
    "bunny": ("Кибер-кролик", 480, 4000, 360),
    "guardian": ("Лунный страж", 800, 1600, 610),
    "compass": ("Золотой компас", 500, 3200, 380),
    "panther": ("Теневая пантера", 780, 1700, 600),
    "phoenix": ("Рубиновый феникс", 950, 1200, 740),
    "butterfly": ("Аврора-бабочка", 450, 4500, 330),
    "elephant": ("Мраморный слон", 720, 1800, 540),
    "ghost": ("Неоновый призрак", 520, 3600, 390),
    "mushroom": ("Бархатный гриб", 400, 5000, 300),
    "bruli_dragon": ("Брюли-дракон", 680, 2100, 510),
    "black_edition": ("Black Edition", 0, 100, 0),
}
# (weight in permille); the art for each index lives in static/gifts.js
MODEL_WEIGHTS = [450, 300, 150, 80, 20]
BACKDROP_WEIGHTS = [100,95,90,85,80,75,70,65,60,55,50,48,46,44,42,40,38,36,34,32,30,28,26,24,22,20,18,16,14,12]
SYMBOL_WEIGHTS = [100,96,92,88,84,80,76,72,68,64,60,56,52,48,44,40,36,32,28,24,20,18,16,14,12,10,8,6,4,2]
SEED_NAMES = [("king", 4000), ("moon", 2500), ("wolf", 1800), ("neon", 1500), ("pixel", 900),
              ("durak", 700), ("boss", 3000), ("zen", 5000), ("cyber", 1200), ("samara", 800)]
SEED_NUMBERS = [("+999 0000 0001", 4500), ("+999 0000 0777", 3500), ("+999 1234 5678", 2000),
                ("+999 8888 8888", 5000), ("+999 4040 4040", 900), ("+999 5151 0303", 400)]

BACKDROP_NAMES = ["Графит","Лазурь","Мята","Закат","Лаванда","Вишня","Тайга","Полночь","Золото","Аврора",
    "Onyx","Crimson","Orange","Midnight","Rosewood","Burgundy","Cappuccino","Deep Cyan","Jade","Silver",
    "Aurora","Rose","Cobalt","Pearl","Obsidian","Copper","Iris","Glacier","Moss","Prism"]
SYMBOL_NAMES = ["Искры","Орбиты","Капли","Ромбы","Луны","Молнии","Кольца","Короны","Звёздная пыль","Кристаллы",
    "Волны","Пульс","Соты","Лепестки","Кометы","Мозаика","Спирали","Лучи","Листья","Песочные часы",
    "Снежинки","Кольца планет","Перо","Молекулы","Геометрия","Руны","Искривления","Знаки орбиты","Коронный узор","Кристальная сетка"]
MODEL_VARIANTS = {
    "star": ["Полдень","Сириус","Пульсар","Затмение","Сверхновая"],
    "heart": ["Рубин","Лёд","Малахит","Обсидиан","Призма"],
    "cake": ["Клубника","Шоколад","Матча","Черничный","Золотой"],
    "potion": ["Мана","Здоровье","Яд","Туман","Эликсир звёзд"],
    "rocket": ["Пионер","Марс","Стелс","Конфетти","Золотой рейс"],
    "lantern": ["Тёплый","Нефрит","Сакура","Бездна","Феникс"],
    "cat": ["Рыжик","Дымок","Хакер","Космонавт","Неон"],
    "crystal": ["Кварц","Аметист","Изумруд","Янтарь","Антиматерия"],
    "planet": ["Газовый гигант","Океания","Вулкан","Ледяная","Сингулярность"],
    "crown": ["Латунь","Серебро","Роза","Чёрное золото","Император"],
}
DEFAULT_MODEL_VARIANTS = ["Рубин","Обсидиан","Золото","Сапфир","Изумруд"]
NFT_OFFERS = {}
for offer_index, offer_kind in enumerate(k for k in GIFTS if k != "black_edition"):
    NFT_OFFERS[offer_kind] = {
        "model": offer_index % 5,
        "backdrop": (offer_index * 7 + 3) % 30,
        "symbol": (offer_index * 11 + 5) % 30,
        "price": max(100, GIFTS[offer_kind][1] * 2),
    }

SCHEMA = """
CREATE TABLE IF NOT EXISTS users(id INTEGER PRIMARY KEY, login TEXT UNIQUE, pw BLOB, salt BLOB,
  name TEXT, bio TEXT DEFAULT '', avatar INTEGER, stars INTEGER, last_seen INTEGER, created INTEGER,
  last_daily INTEGER DEFAULT 0, wear INTEGER, verified INTEGER DEFAULT 0);
CREATE TABLE IF NOT EXISTS sessions(token TEXT PRIMARY KEY, user_id INTEGER, created INTEGER);
CREATE TABLE IF NOT EXISTS chats(id INTEGER PRIMARY KEY, type TEXT, title TEXT, about TEXT DEFAULT '',
  avatar INTEGER, owner INTEGER, username TEXT UNIQUE, created INTEGER);
CREATE TABLE IF NOT EXISTS members(chat_id INTEGER, user_id INTEGER, role TEXT, pinned INTEGER DEFAULT 0,
  muted INTEGER DEFAULT 0, archived INTEGER DEFAULT 0, last_read INTEGER DEFAULT 0, PRIMARY KEY(chat_id,user_id));
CREATE TABLE IF NOT EXISTS messages(id INTEGER PRIMARY KEY AUTOINCREMENT, chat_id INTEGER, sender INTEGER,
  kind TEXT, text TEXT, file_id INTEGER, reply_to INTEGER, fwd TEXT, edited INTEGER, created INTEGER,
  pinned INTEGER DEFAULT 0, extra TEXT);
CREATE INDEX IF NOT EXISTS messages_chat ON messages(chat_id,id);
CREATE TABLE IF NOT EXISTS scheduled(id INTEGER PRIMARY KEY, chat_id INTEGER, sender INTEGER, text TEXT,
  reply_to INTEGER, send_at INTEGER);
CREATE TABLE IF NOT EXISTS hidden(message_id INTEGER, user_id INTEGER, PRIMARY KEY(message_id,user_id));
CREATE TABLE IF NOT EXISTS reactions(message_id INTEGER, user_id INTEGER, emoji TEXT,
  PRIMARY KEY(message_id,user_id));
CREATE TABLE IF NOT EXISTS votes(message_id INTEGER, user_id INTEGER, option INTEGER,
  PRIMARY KEY(message_id,user_id));
CREATE TABLE IF NOT EXISTS files(id INTEGER PRIMARY KEY, owner INTEGER, name TEXT, mime TEXT,
  size INTEGER, path TEXT);
CREATE TABLE IF NOT EXISTS folders(id INTEGER PRIMARY KEY, user_id INTEGER, name TEXT, chats TEXT);
CREATE TABLE IF NOT EXISTS gifts(id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT, owner INTEGER,
  sender INTEGER, serial INTEGER, model INTEGER, backdrop INTEGER, symbol INTEGER, pinned INTEGER DEFAULT 0,
  hidden INTEGER DEFAULT 0, price INTEGER, note TEXT, anonymous INTEGER DEFAULT 0, created INTEGER, rarity TEXT DEFAULT 'Common');
CREATE TABLE IF NOT EXISTS names(id INTEGER PRIMARY KEY, type TEXT, value TEXT UNIQUE, owner INTEGER,
  active INTEGER DEFAULT 0, price INTEGER, auction_end INTEGER, top_bid INTEGER, bidder INTEGER);
CREATE TABLE IF NOT EXISTS stories(id INTEGER PRIMARY KEY, user_id INTEGER, file_id INTEGER,
  caption TEXT, created INTEGER);
CREATE TABLE IF NOT EXISTS story_views(story_id INTEGER, user_id INTEGER, PRIMARY KEY(story_id,user_id));
CREATE TABLE IF NOT EXISTS blocks(user_id INTEGER, blocked INTEGER, PRIMARY KEY(user_id,blocked));
CREATE TABLE IF NOT EXISTS tx(id INTEGER PRIMARY KEY, user_id INTEGER, delta INTEGER, reason TEXT,
  created INTEGER);
CREATE TABLE IF NOT EXISTS gift_history(id INTEGER PRIMARY KEY AUTOINCREMENT, gift_id INTEGER NOT NULL,
  from_user INTEGER, to_user INTEGER, action TEXT NOT NULL, price INTEGER, created INTEGER NOT NULL);
CREATE INDEX IF NOT EXISTS gift_history_gift ON gift_history(gift_id,id);
CREATE TABLE IF NOT EXISTS user_badges(user_id INTEGER NOT NULL, badge TEXT NOT NULL, granted_by INTEGER NOT NULL,
  created INTEGER NOT NULL, PRIMARY KEY(user_id,badge));
CREATE TABLE IF NOT EXISTS admin_roles(user_id INTEGER PRIMARY KEY, role TEXT NOT NULL CHECK(role IN ('owner','admin','moderator')),
  created INTEGER NOT NULL, created_by INTEGER);
CREATE TABLE IF NOT EXISTS freezes(user_id INTEGER PRIMARY KEY, reason TEXT NOT NULL, expires INTEGER,
  created INTEGER NOT NULL, created_by INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS audit_log(id INTEGER PRIMARY KEY AUTOINCREMENT, actor INTEGER NOT NULL,
  action TEXT NOT NULL, target INTEGER, details TEXT NOT NULL DEFAULT '', created INTEGER NOT NULL);
"""


class ApiError(Exception):
    def __init__(self, message, code=400):
        super().__init__(message)
        self.code = code


def now():
    return int(time.time())


def need_int(data, key, lo=0, hi=2**62):
    value = data.get(key)
    if type(value) is not int or not lo <= value <= hi:
        raise ApiError(f"неверное поле {key}")
    return value


def need_str(data, key, hi=4096, lo=0, default=None):
    value = data.get(key, default)
    if not isinstance(value, str):
        raise ApiError(f"неверное поле {key}")
    value = value.strip()
    if not lo <= len(value) <= hi:
        raise ApiError(f"{key}: длина должна быть {lo}..{hi}")
    return value


def hash_password(password, salt):
    return hashlib.scrypt(password.encode(), salt=salt, n=2**14, r=8, p=1)



class App:
    def __init__(self, data_dir):
        self.data = Path(data_dir)
        (self.data / "files").mkdir(parents=True, exist_ok=True)
        self.database_url = os.environ.get("SUPABASE_DB_URL", "").strip()
        self.postgres_enabled = bool(self.database_url)
        if self.postgres_enabled:
            try:
                import psycopg
                from db_postgres import PostgresConnection, hybrid_row
            except ImportError as exc:
                raise RuntimeError("SUPABASE_DB_URL задан, но psycopg не установлен. Установите requirements.txt") from exc
            connection = psycopg.connect(self.database_url, row_factory=hybrid_row)
            self.db = PostgresConnection(connection)
            ready = self.db.execute("SELECT to_regclass('public.users') AS table_name").fetchone()
            if not ready or not ready["table_name"]:
                connection.close()
                raise RuntimeError("В Supabase нет таблиц BruliGram. Сначала примените supabase/migrations/20261213000100_bruligram_runtime.sql")
            connection.commit()
        else:
            self.db = sqlite3.connect(self.data / "orbit.db", check_same_thread=False)
            self.db.row_factory = sqlite3.Row
            # SQLite's own LIKE and lower() ignore case for ASCII only
            self.db.create_function("fold", 1, lambda s: s.casefold() if s else "", deterministic=True)
            self.db.executescript(SCHEMA)
            user_columns = {r["name"] for r in self.db.execute("PRAGMA table_info(users)")}
            if "verified" not in user_columns:
                self.db.execute("ALTER TABLE users ADD COLUMN verified INTEGER NOT NULL DEFAULT 0")
            if "email" not in user_columns:
                self.db.execute("ALTER TABLE users ADD COLUMN email TEXT")
            if "supabase_uid" not in user_columns:
                self.db.execute("ALTER TABLE users ADD COLUMN supabase_uid TEXT")
            self.db.execute("CREATE UNIQUE INDEX IF NOT EXISTS users_email_unique ON users(email) WHERE email IS NOT NULL")
            self.db.execute("CREATE UNIQUE INDEX IF NOT EXISTS users_supabase_uid_unique ON users(supabase_uid) WHERE supabase_uid IS NOT NULL")
        self.supabase_url = os.environ.get("SUPABASE_URL", "").rstrip("/")
        self.supabase_anon_key = (os.environ.get("SUPABASE_PUBLISHABLE_KEY", "") or
                                  os.environ.get("SUPABASE_ANON_KEY", ""))
        self.supabase_auth_enabled = bool(self.supabase_url and self.supabase_anon_key)
        self.supabase_service_key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY", "")
        if self.postgres_enabled and not self.supabase_auth_enabled:
            raise RuntimeError("Для PostgreSQL-режима задайте SUPABASE_URL и SUPABASE_PUBLISHABLE_KEY")
        # Never silently keep BruliGram application data in ephemeral SQLite
        # while Supabase Auth is enabled. Browser and Android clients must use
        # the same durable PostgreSQL records for users, chats, NFTs and sessions.
        if self.supabase_auth_enabled and not self.postgres_enabled:
            raise RuntimeError(
                "Supabase Auth настроен, но SUPABASE_DB_URL не задан. "
                "Добавьте строку подключения PostgreSQL из Supabase → Project Settings → Database. "
                "Без неё данные веб-версии сохранялись бы в локальный SQLite и расходились бы с Android."
            )
        if self.postgres_enabled and not self.supabase_service_key:
            raise RuntimeError("Для постоянного хранения медиа задайте SUPABASE_SERVICE_ROLE_KEY в секретах backend-хостинга")
        if not self.postgres_enabled:
            gift_columns = {r["name"] for r in self.db.execute("PRAGMA table_info(gifts)")}
            if "rarity" not in gift_columns:
                self.db.execute("ALTER TABLE gifts ADD COLUMN rarity TEXT NOT NULL DEFAULT 'Common'")
        self.lock = threading.RLock()
        self.streams = {}  # user_id -> set of queues
        self.rate_hits = {}
        self.outbox = []
        self.stop = threading.Event()
        self.seed()

    def seed(self):
        with self.db:
            for kind, items in (("username", SEED_NAMES), ("number", SEED_NUMBERS)):
                for index, (value, price) in enumerate(items):
                    auction = index % 3 == 0
                    self.db.execute(
                        "INSERT OR IGNORE INTO names(type,value,price,auction_end,top_bid) VALUES(?,?,?,?,?)",
                        (kind, value, price, now() + 3 * 86400 if auction else None, None))

    # ---- helpers (all run under self.lock) ----
    def q(self, sql, *args):
        return self.db.execute(sql, args).fetchall()

    def one(self, sql, *args):
        return self.db.execute(sql, args).fetchone()

    def run(self, sql, *args):
        return self.db.execute(sql, args)

    def emit(self, user_ids, event):
        self.outbox.append((list(user_ids), event))

    def flush(self):
        pending, self.outbox = self.outbox, []
        for user_ids, event in pending:
            for uid in user_ids:
                for stream in list(self.streams.get(uid, ())):
                    try:
                        stream.put_nowait(event)
                    except queue.Full:
                        pass

    def transaction(self, func, *args):
        with self.lock:
            try:
                with self.db:
                    result = func(*args)
            except BaseException:
                self.outbox.clear()
                raise
            self.flush()
            return result

    def member_ids(self, chat_id):
        return [r[0] for r in self.q("SELECT user_id FROM members WHERE chat_id=?", chat_id)]

    def touch_chat(self, chat_id, extra_users=()):
        self.emit(set(self.member_ids(chat_id)) | set(extra_users), {"type": "chat", "chat_id": chat_id})

    def touch_gift(self, gift_id):
        """Refresh every chat that shows this gift."""
        for r in self.q("SELECT DISTINCT chat_id FROM messages WHERE kind='gift' "
                        "AND json_extract(extra,'$.gift_id')=?", gift_id):
            self.touch_chat(r[0])

    def touch_user(self, uid):
        """Name decorations are visible to everyone who shares a chat with the user."""
        peers = self.q("SELECT DISTINCT y.user_id FROM members x JOIN members y ON x.chat_id=y.chat_id "
                       "WHERE x.user_id=?", uid)
        self.emit([p[0] for p in peers], {"type": "chat"})

    def membership(self, uid, chat_id):
        row = self.one("SELECT * FROM members WHERE chat_id=? AND user_id=?", chat_id, uid)
        if not row:
            raise ApiError("нет доступа к чату", 403)
        return row

    def require_admin(self, uid, chat_id):
        chat = self.one("SELECT * FROM chats WHERE id=?", chat_id)
        role = self.membership(uid, chat_id)["role"]
        if chat["type"] not in ("group", "channel") or role not in ("owner", "admin"):
            raise ApiError("нужны права администратора", 403)
        return chat, role

    def get_user(self, user_id):
        row = self.one("SELECT * FROM users WHERE id=?", user_id)
        if not row:
            raise ApiError("пользователь не найден", 404)
        return row

    def blocked(self, a, b):
        return bool(self.one("SELECT 1 FROM blocks WHERE (user_id=? AND blocked=?) OR (user_id=? AND blocked=?)",
                             a, b, b, a))

    def pay(self, uid, delta, reason):
        if delta < 0 and self.get_user(uid)["stars"] < -delta:
            raise ApiError("недостаточно звёзд")
        self.run("UPDATE users SET stars=stars+? WHERE id=?", delta, uid)
        self.run("INSERT INTO tx(user_id,delta,reason,created) VALUES(?,?,?,?)", uid, delta, reason, now())
        self.emit([uid], {"type": "wallet"})

    def user_brief(self, user_id):
        u = self.get_user(user_id)
        wear = self.one("SELECT * FROM gifts WHERE id=? AND owner=?", u["wear"], user_id) if u["wear"] else None
        return {"id": u["id"], "login": u["login"], "name": u["name"], "avatar": u["avatar"],
                "online": bool(self.streams.get(user_id)), "last_seen": u["last_seen"],
                "verified": bool(u["verified"]),
                "badges": [r["badge"] for r in self.q("SELECT badge FROM user_badges WHERE user_id=? ORDER BY created", user_id)],
                "wear": self.gift_view(wear) if wear else None}

    def collectible_rarity(self, model, backdrop, symbol, kind):
        if kind == "black_edition":
            return "Black Edition"
        probability = ((MODEL_WEIGHTS[model] / sum(MODEL_WEIGHTS)) *
                       (BACKDROP_WEIGHTS[backdrop] / sum(BACKDROP_WEIGHTS)) *
                       (SYMBOL_WEIGHTS[symbol] / sum(SYMBOL_WEIGHTS)))
        if probability >= 0.0025: return "Common"
        if probability >= 0.0015: return "Uncommon"
        if probability >= 0.0007: return "Rare"
        if probability >= 0.0003: return "Epic"
        if probability >= 0.0001: return "Legendary"
        return "Mythic"

    def gift_view(self, g, viewer=None):
        title, price, supply, convert = GIFTS[g["kind"]]
        sender = None
        if g["sender"] and (not g["anonymous"] or viewer in (g["owner"], g["sender"])):
            sender = self.get_user(g["sender"])["name"]
        return {"id": g["id"], "kind": g["kind"], "title": title, "owner": g["owner"], "from": sender,
                "serial": g["serial"], "model": g["model"], "backdrop": g["backdrop"], "symbol": g["symbol"],
                "pinned": bool(g["pinned"]), "hidden": bool(g["hidden"]), "price": g["price"],
                "note": g["note"], "convert": convert, "supply": supply, "created": g["created"],
                "rarity": g["rarity"] if "rarity" in g.keys() else "Common",
                "provenance": [dict(r) for r in self.q(
                    "SELECT from_user,to_user,action,price,created FROM gift_history WHERE gift_id=? ORDER BY id",
                    g["id"])]}

    def file_info(self, file_id):
        f = self.one("SELECT id,name,mime,size FROM files WHERE id=?", file_id) if file_id else None
        return dict(f) if f else None

    def own_file(self, uid, file_id, images_only=False):
        f = self.one("SELECT * FROM files WHERE id=? AND owner=?", file_id, uid)
        if not f or (images_only and not f["mime"].startswith("image/")):
            raise ApiError("неверный файл")
        return f

    def message_view(self, m, uid, read_upto):
        out = {"id": m["id"], "chat_id": m["chat_id"], "sender": self.user_brief(m["sender"]),
               "kind": m["kind"], "text": m["text"], "fwd": m["fwd"], "edited": m["edited"],
               "created": m["created"], "pinned": bool(m["pinned"]), "file": self.file_info(m["file_id"]),
               "extra": json.loads(m["extra"] or "{}"),
               "read": m["sender"] == uid and read_upto >= m["id"]}
        if m["reply_to"]:
            r = self.one("SELECT m.id,m.text,m.kind,u.name FROM messages m JOIN users u ON u.id=m.sender "
                         "WHERE m.id=? AND m.chat_id=?", m["reply_to"], m["chat_id"])
            out["reply"] = dict(r) if r else None
        reactions = {}
        for r in self.q("SELECT emoji,user_id FROM reactions WHERE message_id=?", m["id"]):
            item = reactions.setdefault(r["emoji"], {"emoji": r["emoji"], "count": 0, "mine": False})
            item["count"] += 1
            item["mine"] |= r["user_id"] == uid
        out["reactions"] = list(reactions.values())
        if m["kind"] == "poll":
            votes = self.q("SELECT option,user_id FROM votes WHERE message_id=?", m["id"])
            out["poll"] = {"counts": [sum(v["option"] == i for v in votes)
                                      for i in range(len(out["extra"]["options"]))],
                           "mine": next((v["option"] for v in votes if v["user_id"] == uid), None)}
        if m["kind"] == "gift":
            g = self.one("SELECT * FROM gifts WHERE id=?", out["extra"].get("gift_id"))
            out["gift"] = self.gift_view(g, uid) if g else None
            if g and g["anonymous"] and uid != m["sender"] and uid == g["owner"]:
                out["gift"]["from"] = None
        return out

    def chat_view(self, uid, chat_id):
        c = self.one("SELECT * FROM chats WHERE id=?", chat_id)
        me = self.membership(uid, chat_id)
        out = {"id": c["id"], "type": c["type"], "title": c["title"], "about": c["about"], "avatar": c["avatar"],
               "username": c["username"], "role": me["role"], "pinned": me["pinned"], "muted": bool(me["muted"]),
               "archived": bool(me["archived"]), "members": len(self.member_ids(chat_id)), "peer": None}
        if c["type"] == "private":
            peer = next((i for i in self.member_ids(chat_id) if i != uid), uid)
            out["peer"] = self.user_brief(peer)
            out["title"], out["avatar"] = out["peer"]["name"], out["peer"]["avatar"]
            out["blocked_by_me"] = bool(self.one("SELECT 1 FROM blocks WHERE user_id=? AND blocked=?", uid, peer))
        last = self.one("SELECT m.* FROM messages m WHERE chat_id=? AND id NOT IN "
                        "(SELECT message_id FROM hidden WHERE user_id=?) ORDER BY id DESC LIMIT 1", chat_id, uid)
        out["last"] = None if not last else {
            "id": last["id"], "kind": last["kind"], "text": last["text"][:100], "created": last["created"],
            "mine": last["sender"] == uid, "sender": self.get_user(last["sender"])["name"]}
        out["unread"] = self.one("SELECT COUNT(*) FROM messages WHERE chat_id=? AND id>? AND sender!=?",
                                 chat_id, me["last_read"], uid)[0]
        return out

    def add_message(self, chat_id, sender, kind="text", text="", file_id=None, reply_to=None, fwd=None,
                    extra=None):
        cur = self.run("INSERT INTO messages(chat_id,sender,kind,text,file_id,reply_to,fwd,created,extra) "
                       "VALUES(?,?,?,?,?,?,?,?,?)", chat_id, sender, kind, text, file_id, reply_to, fwd,
                       now(), json.dumps(extra or {}, ensure_ascii=False))
        self.run("UPDATE members SET last_read=? WHERE chat_id=? AND user_id=?", cur.lastrowid, chat_id, sender)
        self.run("UPDATE members SET archived=0 WHERE chat_id=? AND muted=0", chat_id)
        self.touch_chat(chat_id)
        return cur.lastrowid

    def is_frozen(self, uid):
        row = self.one("SELECT expires FROM freezes WHERE user_id=?", uid)
        if not row:
            return False
        if row["expires"] is not None and row["expires"] <= now():
            self.run("DELETE FROM freezes WHERE user_id=?", uid)
            return False
        return True

    def check_can_post(self, uid, chat_id):
        me = self.membership(uid, chat_id)
        if self.is_frozen(uid):
            raise ApiError("аккаунт временно ограничен: отправка сообщений недоступна", 403)
        chat = self.one("SELECT * FROM chats WHERE id=?", chat_id)
        if chat["type"] == "channel" and me["role"] not in ("owner", "admin"):
            raise ApiError("писать в канал могут только администраторы", 403)
        if chat["type"] == "private" and any(i != uid and self.blocked(uid, i) for i in self.member_ids(chat_id)):
            raise ApiError("пользователь заблокирован", 403)
        return chat

    def private_chat(self, a, b):
        if a == b:
            return self.one("SELECT c.id FROM chats c JOIN members m ON m.chat_id=c.id "
                            "WHERE c.type='saved' AND m.user_id=?", a)[0]
        row = self.one("SELECT c.id FROM chats c JOIN members x ON x.chat_id=c.id AND x.user_id=? "
                       "JOIN members y ON y.chat_id=c.id AND y.user_id=? WHERE c.type='private'", a, b)
        if row:
            return row[0]
        chat_id = self.run("INSERT INTO chats(type,title,created) VALUES('private','',?)", now()).lastrowid
        for uid in (a, b):
            self.run("INSERT INTO members(chat_id,user_id,role) VALUES(?,?,'member')", chat_id, uid)
        return chat_id

    def name_taken(self, value):
        return bool(self.one("SELECT 1 FROM users WHERE login=?", value)
                    or self.one("SELECT 1 FROM chats WHERE username=?", value)
                    or self.one("SELECT 1 FROM names WHERE value=?", value))

    # ---- auth ----
    def new_session(self, uid):
        token = secrets.token_urlsafe(32)
        self.run("INSERT INTO sessions VALUES(?,?,?)", hashlib.sha256(token.encode()).hexdigest(), uid, now())
        return token

    def session_user(self, token):
        if not token:
            return None
        row = self.one("SELECT user_id FROM sessions WHERE token=? AND created>?",
                       hashlib.sha256(token.encode()).hexdigest(), now() - 30 * 86400)
        return row[0] if row else None

    def storage_request(self, method, object_path, blob=None, mime="application/octet-stream"):
        if not self.supabase_url or not self.supabase_service_key:
            raise ApiError("Supabase Storage не настроен на сервере", 503)
        from urllib.parse import quote
        encoded_path = "/".join(quote(part, safe="") for part in object_path.split("/"))
        request = urllib.request.Request(
            self.supabase_url + "/storage/v1/object/bruligram-media/" + encoded_path,
            data=blob,
            headers={
                "apikey": self.supabase_service_key,
                "Authorization": "Bearer " + self.supabase_service_key,
                "Content-Type": mime,
                "x-upsert": "true",
            },
            method=method,
        )
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                return response.read() if method == "GET" else b""
        except urllib.error.HTTPError as exc:
            detail = exc.read().decode("utf-8", "replace")[:200]
            raise ApiError("Supabase Storage: " + (detail or str(exc.code)), 502)
        except (urllib.error.URLError, TimeoutError):
            raise ApiError("Не удалось связаться с Supabase Storage", 503)

    def supabase_auth_request(self, endpoint, payload):
        if not self.supabase_auth_enabled:
            raise ApiError("Supabase не настроен: задайте SUPABASE_URL и SUPABASE_PUBLISHABLE_KEY", 503)
        body = json.dumps(payload).encode("utf-8")
        request = urllib.request.Request(
            self.supabase_url + "/auth/v1/" + endpoint,
            data=body,
            headers={"apikey": self.supabase_anon_key, "Authorization": "Bearer " + self.supabase_anon_key,
                     "Content-Type": "application/json"},
            method="POST")
        try:
            with urllib.request.urlopen(request, timeout=15) as response:
                return json.loads(response.read().decode("utf-8"))
        except urllib.error.HTTPError as exc:
            try:
                error = json.loads(exc.read().decode("utf-8"))
                message = error.get("msg") or error.get("message") or error.get("error_description") or "ошибка Supabase Auth"
            except (ValueError, UnicodeDecodeError):
                message = "Supabase Auth отклонил запрос"
            if exc.code == 400 and "already registered" in str(message).lower():
                raise ApiError("Этот адрес уже зарегистрирован. Войдите в аккаунт.", 409)
            if exc.code in (400, 422) and ("password" in str(message).lower() or "weak" in str(message).lower()):
                raise ApiError("Пароль слишком простой или не соответствует требованиям Supabase", 400)
            raise ApiError(str(message)[:240], 401 if exc.code in (400, 401, 403) else 502)
        except (urllib.error.URLError, TimeoutError):
            raise ApiError("Не удалось связаться с Supabase. Проверьте подключение и настройки проекта.", 503)

    def supabase_admin_confirm_email(self, auth_user_id):
        """Confirm a newly-created email account server-side without exposing the service key."""
        if not self.supabase_service_key:
            raise ApiError("На сервере не настроен ключ Supabase Admin", 503)
        from urllib.parse import quote
        request = urllib.request.Request(
            self.supabase_url + "/auth/v1/admin/users/" + quote(str(auth_user_id), safe=""),
            data=json.dumps({"email_confirm": True}).encode("utf-8"),
            headers={
                "apikey": self.supabase_service_key,
                "Authorization": "Bearer " + self.supabase_service_key,
                "Content-Type": "application/json",
            },
            method="PUT",
        )
        try:
            with urllib.request.urlopen(request, timeout=15) as response:
                return json.loads(response.read().decode("utf-8"))
        except urllib.error.HTTPError as exc:
            try:
                error = json.loads(exc.read().decode("utf-8"))
                detail = error.get("msg") or error.get("message") or error.get("error_description")
            except (ValueError, UnicodeDecodeError):
                detail = None
            raise ApiError("Не удалось подтвердить email в Supabase: " + str(detail or exc.code)[:180], 503)
        except (urllib.error.URLError, TimeoutError):
            raise ApiError("Не удалось связаться с Supabase для подтверждения аккаунта", 503)

    def local_user_for_supabase(self, auth_user, email, display_name="", username=""):
        auth_id = auth_user.get("id")
        if not auth_id:
            raise ApiError("Supabase не вернул идентификатор аккаунта", 502)
        if self.postgres_enabled:
            try:
                auth_id = uuid.UUID(str(auth_id))
            except (ValueError, TypeError, AttributeError):
                raise ApiError("Supabase вернул неверный UUID аккаунта", 502)
        row = self.one("SELECT id FROM users WHERE supabase_uid=?", auth_id)
        if row:
            self.run("UPDATE users SET email=? WHERE id=?", email, row["id"])
            return row["id"]
        meta = auth_user.get("user_metadata") or auth_user.get("userMetadata") or {}
        username = (username or meta.get("username") or "").strip().lower()
        if not NAME_RE.fullmatch(username):
            raise ApiError("Username: 3–32 символа, латиница, цифры и _, первая буква", 400)
        if self.name_taken(username):
            raise ApiError("Этот username уже занят", 409)
        name = (display_name or meta.get("name") or meta.get("display_name") or username)[:64].strip()
        if not name:
            name = username
        uid = self.run(
            "INSERT INTO users(login,name,stars,last_seen,created,email,supabase_uid) VALUES(?,?,?,?,?,?,?)",
            username, name, START_STARS, now(), now(), email, auth_id).lastrowid
        if self.one("SELECT 1 FROM admin_roles LIMIT 1") is None:
            self.run("INSERT INTO admin_roles(user_id,role,created) VALUES(?,'owner',?)", uid, now())
        chat_id = self.run("INSERT INTO chats(type,title,owner,created) VALUES('saved','Избранное',?,?)",
                           uid, now()).lastrowid
        self.run("INSERT INTO members(chat_id,user_id,role) VALUES(?,?,'owner')", chat_id, uid)
        return uid

    def register(self, data):
        if self.supabase_auth_enabled:
            email = need_str(data, "email", 254, 5).lower()
            password = need_str(data, "password", 128, 8)
            if not re.fullmatch(r"[^\s@]+@[^\s@]+\.[^\s@]+", email):
                raise ApiError("Введите адрес электронной почты в формате name@example.com")
            username = need_str(data, "username", 32, 3).lower()
            if not NAME_RE.fullmatch(username):
                raise ApiError("Username: 3–32 символа, латиница, цифры и _, первая буква")
            if self.name_taken(username):
                raise ApiError("Этот username уже занят", 409)
            display_name = need_str(data, "name", 64, 0, "")
            result = self.supabase_auth_request("signup", {
                "email": email, "password": password,
                # Keep both metadata keys during the transition: current SQL
                # triggers use login; older browser builds used username.
                "data": {"name": display_name or username, "login": username, "username": username}})
            auth_user = result.get("user") or {}
            # Some Supabase Auth configurations return a created user without a
            # session. Try signing in immediately with the same credentials so
            # registration can finish without asking the user to toggle settings.
            if not result.get("access_token"):
                # When email confirmations are enabled in the Supabase project,
                # a normal signup creates the account but withholds the session.
                # This server-only Admin API call honours BruliGram's no-email-
                # verification signup flow; the service-role key never reaches clients.
                if auth_user.get("id"):
                    self.supabase_admin_confirm_email(auth_user["id"])
                result = self.supabase_auth_request("token?grant_type=password", {
                    "email": email, "password": password})
                auth_user = result.get("user") or {}
            if not result.get("access_token") or not auth_user.get("id"):
                raise ApiError(
                    "Пользователь создан, но Supabase не выдал сессию. "
                    "Проверьте Authentication → Users и статус подтверждения email; "
                    "если адрес уже зарегистрирован, используйте вход с тем же паролем.",
                    503)
            uid = self.local_user_for_supabase(auth_user, email, display_name, username)
            return self.new_session(uid)
        login = need_str(data, "login", 32).lower()
        password = need_str(data, "password", 128, 8)
        name = need_str(data, "name", 64, 1)
        if not LOGIN_RE.match(login):
            raise ApiError("логин: 5-32 символа, латиница/цифры/_, первая буква")
        if self.name_taken(login):
            raise ApiError("логин занят")
        salt = secrets.token_bytes(16)
        uid = self.run("INSERT INTO users(login,pw,salt,name,stars,last_seen,created) VALUES(?,?,?,?,?,?,?)",
                       login, hash_password(password, salt), salt, name, START_STARS, now(), now()).lastrowid
        if self.one("SELECT 1 FROM admin_roles LIMIT 1") is None:
            self.run("INSERT INTO admin_roles(user_id,role,created) VALUES(?,'owner',?)", uid, now())
        chat_id = self.run("INSERT INTO chats(type,title,owner,created) VALUES('saved','Избранное',?,?)",
                           uid, now()).lastrowid
        self.run("INSERT INTO members(chat_id,user_id,role) VALUES(?,?,'owner')", chat_id, uid)
        return self.new_session(uid)

    def login(self, data):
        if self.supabase_auth_enabled:
            email = need_str(data, "email", 254, 5).lower()
            password = need_str(data, "password", 128, 1)
            if not re.fullmatch(r"[^\s@]+@[^\s@]+\.[^\s@]+", email):
                raise ApiError("Введите корректную электронную почту")
            result = self.supabase_auth_request("token?grant_type=password", {"email": email, "password": password})
            auth_user = result.get("user") or {}
            if not auth_user.get("id"):
                raise ApiError("Supabase не вернул пользователя", 502)
            uid = self.local_user_for_supabase(auth_user, email)
            return self.new_session(uid)
        login = need_str(data, "login", 32).lower()
        password = need_str(data, "password", 128, 1)
        u = self.one("SELECT * FROM users WHERE login=?", login)
        if not u:
            u = self.one("SELECT u.* FROM names n JOIN users u ON u.id=n.owner WHERE n.value=? AND n.active=1",
                         login)
        if not u or not hmac.compare_digest(hash_password(password, u["salt"]), u["pw"]):
            raise ApiError("неверный логин или пароль", 401)
        return self.new_session(u["id"])

    # ---- state, search, profiles ----
    def api_state(self, uid, d):
        u = self.get_user(uid)
        chats = [self.chat_view(uid, r[0]) for r in self.q("SELECT chat_id FROM members WHERE user_id=?", uid)]
        folders = [{"id": f["id"], "name": f["name"], "chats": json.loads(f["chats"])}
                   for f in self.q("SELECT * FROM folders WHERE user_id=?", uid)]
        me = self.user_brief(uid)
        ar = self.one("SELECT role FROM admin_roles WHERE user_id=?", uid)
        fr = self.one("SELECT reason,expires FROM freezes WHERE user_id=?", uid)
        me.update(stars=u["stars"], bruli=u["stars"], bio=u["bio"],
                  admin_role=ar["role"] if ar else None,
                  frozen=bool(fr and (fr["expires"] is None or fr["expires"] > now())))
        return {"me": me, "chats": chats, "folders": folders}

    def api_search(self, uid, d):
        text = need_str(d, "q", 64, 1).casefold().lstrip("@")
        like = "%" + text.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_") + "%"
        users = self.q("SELECT DISTINCT u.id,u.name FROM users u LEFT JOIN names n ON n.owner=u.id AND n.active=1 "
                       "WHERE u.id!=? AND (u.login LIKE ? ESCAPE '\\' OR n.value LIKE ? ESCAPE '\\' "
                       "OR fold(u.name) LIKE ? ESCAPE '\\') LIMIT 20", uid, like, like, like)
        chats = self.q("SELECT id,type,title,username,avatar FROM chats WHERE username IS NOT NULL AND "
                       "(username LIKE ? ESCAPE '\\' OR fold(title) LIKE ? ESCAPE '\\') LIMIT 20", like, like)
        rows = self.q("SELECT m.id,m.chat_id,m.text,m.created FROM messages m JOIN members x ON "
                      "x.chat_id=m.chat_id AND x.user_id=? WHERE m.text!='' AND m.id NOT IN "
                      "(SELECT message_id FROM hidden WHERE user_id=?) ORDER BY m.id DESC LIMIT 5000", uid, uid)
        found = [dict(r) for r in rows if text in r["text"].casefold()][:30]
        return {"users": [self.user_brief(r["id"]) for r in users], "chats": [dict(c) for c in chats],
                "messages": found}

    def api_profile(self, uid, d):
        target = need_int(d, "user_id", 1)
        u = self.get_user(target)
        out = self.user_brief(target)
        out["bio"] = u["bio"]
        out["names"] = [{"type": n["type"], "value": n["value"]}
                        for n in self.q("SELECT * FROM names WHERE owner=? AND active=1", target)]
        sql = "SELECT * FROM gifts WHERE owner=?" + ("" if target == uid else " AND hidden=0")
        out["gifts"] = [self.gift_view(g, uid) for g in self.q(sql + " ORDER BY pinned DESC,id DESC", target)]
        out["blocked_by_me"] = bool(self.one("SELECT 1 FROM blocks WHERE user_id=? AND blocked=?", uid, target))
        return out

    def api_update_profile(self, uid, d):
        name, bio = need_str(d, "name", 64, 1), need_str(d, "bio", 140)
        self.run("UPDATE users SET name=?,bio=? WHERE id=?", name, bio, uid)
        if d.get("avatar") is not None:
            file_id = need_int(d, "avatar", 1)
            self.own_file(uid, file_id, images_only=True)
            self.run("UPDATE users SET avatar=? WHERE id=?", file_id, uid)

    def api_block(self, uid, d):
        target = need_int(d, "user_id", 1)
        self.get_user(target)
        if target == uid:
            raise ApiError("нельзя заблокировать себя")
        if d.get("on"):
            self.run("INSERT OR IGNORE INTO blocks VALUES(?,?)", uid, target)
        else:
            self.run("DELETE FROM blocks WHERE user_id=? AND blocked=?", uid, target)
        self.emit([uid, target], {"type": "chat"})

    # ---- chats ----
    def api_open_private(self, uid, d):
        target = need_int(d, "user_id", 1)
        self.get_user(target)
        chat_id = self.private_chat(uid, target)
        self.emit([uid], {"type": "chat", "chat_id": chat_id})
        return {"chat_id": chat_id}

    def api_create_chat(self, uid, d):
        kind = d.get("type")
        if kind not in ("group", "channel"):
            raise ApiError("неверный тип")
        title, about = need_str(d, "title", 64, 1), need_str(d, "about", 255, default="")
        username = need_str(d, "username", 32, default="").lower() or None
        if username and (not LOGIN_RE.match(username) or self.name_taken(username)):
            raise ApiError("username занят или неверен (5-32, латиница)")
        chat_id = self.run("INSERT INTO chats(type,title,about,owner,username,created) VALUES(?,?,?,?,?,?)",
                           kind, title, about, uid, username, now()).lastrowid
        self.run("INSERT INTO members(chat_id,user_id,role) VALUES(?,?,'owner')", chat_id, uid)
        self.add_members(uid, chat_id, d.get("members", []))
        self.add_message(chat_id, uid, "system", "Канал создан" if kind == "channel" else "Группа создана")
        return {"chat_id": chat_id}

    def add_members(self, uid, chat_id, ids):
        if not isinstance(ids, list) or len(ids) > 200:
            raise ApiError("неверный список участников")
        for target in ids:
            if type(target) is not int:
                raise ApiError("неверный участник")
            self.get_user(target)
            if not self.blocked(uid, target):
                self.run("INSERT OR IGNORE INTO members(chat_id,user_id,role) VALUES(?,?,'member')",
                         chat_id, target)

    def api_add_members(self, uid, d):
        chat_id = need_int(d, "chat_id", 1)
        self.require_admin(uid, chat_id)
        self.add_members(uid, chat_id, d.get("members"))
        self.touch_chat(chat_id)

    def api_chat_info(self, uid, d):
        chat_id = need_int(d, "chat_id", 1)
        view = self.chat_view(uid, chat_id)
        rows = self.q("SELECT user_id,role FROM members WHERE chat_id=?", chat_id)
        show_all = view["type"] != "channel" or view["role"] in ("owner", "admin")
        view["member_list"] = [dict(self.user_brief(r["user_id"]), role=r["role"]) for r in rows] if show_all else []
        return view

    def api_join(self, uid, d):
        chat_id = need_int(d, "chat_id", 1)
        chat = self.one("SELECT * FROM chats WHERE id=?", chat_id)
        if not chat or not chat["username"]:
            raise ApiError("чат закрыт", 403)
        self.run("INSERT OR IGNORE INTO members(chat_id,user_id,role) VALUES(?,?,'member')", chat_id, uid)
        self.touch_chat(chat_id)
        return {"chat_id": chat_id}

    def api_leave(self, uid, d):
        chat_id = need_int(d, "chat_id", 1)
        me = self.membership(uid, chat_id)
        chat = self.one("SELECT type FROM chats WHERE id=?", chat_id)
        if chat["type"] == "saved":
            raise ApiError("нельзя удалить Избранное")
        affected = self.member_ids(chat_id)
        if chat["type"] == "private" or me["role"] == "owner":
            for table in ("hidden", "reactions", "votes"):
                self.run(f"DELETE FROM {table} WHERE message_id IN (SELECT id FROM messages WHERE chat_id=?)",
                         chat_id)
            for table in ("messages", "members", "scheduled"):
                self.run(f"DELETE FROM {table} WHERE chat_id=?", chat_id)
            self.run("DELETE FROM chats WHERE id=?", chat_id)
        else:
            self.run("DELETE FROM members WHERE chat_id=? AND user_id=?", chat_id, uid)
        self.emit(affected, {"type": "chat", "chat_id": chat_id})

    def api_member(self, uid, d):
        chat_id, target = need_int(d, "chat_id", 1), need_int(d, "user_id", 1)
        _, role = self.require_admin(uid, chat_id)
        other = self.membership(target, chat_id)
        action = d.get("action")
        if other["role"] == "owner" or target == uid:
            raise ApiError("нельзя изменить этого участника", 403)
        if action == "remove" and (role == "owner" or other["role"] == "member"):
            self.run("DELETE FROM members WHERE chat_id=? AND user_id=?", chat_id, target)
        elif action in ("admin", "member") and role == "owner":
            self.run("UPDATE members SET role=? WHERE chat_id=? AND user_id=?", action, chat_id, target)
        else:
            raise ApiError("недостаточно прав", 403)
        self.touch_chat(chat_id, [target])

    def api_edit_chat(self, uid, d):
        chat_id = need_int(d, "chat_id", 1)
        self.require_admin(uid, chat_id)
        self.run("UPDATE chats SET title=?,about=? WHERE id=?",
                 need_str(d, "title", 64, 1), need_str(d, "about", 255), chat_id)
        if d.get("avatar") is not None:
            file_id = need_int(d, "avatar", 1)
            self.own_file(uid, file_id, images_only=True)
            self.run("UPDATE chats SET avatar=? WHERE id=?", file_id, chat_id)
        self.touch_chat(chat_id)

    def api_chat_flag(self, uid, d):
        chat_id = need_int(d, "chat_id", 1)
        self.membership(uid, chat_id)
        flag = d.get("flag")
        if flag not in ("pinned", "muted", "archived"):
            raise ApiError("неверный флаг")
        value = (now() if flag == "pinned" else 1) if d.get("on") else 0
        self.run(f"UPDATE members SET {flag}=? WHERE chat_id=? AND user_id=?", value, chat_id, uid)
        self.emit([uid], {"type": "chat", "chat_id": chat_id})

    def api_folder_save(self, uid, d):
        name, chats = need_str(d, "name", 24, 1), d.get("chats")
        if not isinstance(chats, list) or len(chats) > 500 or any(type(c) is not int for c in chats):
            raise ApiError("неверный список чатов")
        self.run("INSERT INTO folders(user_id,name,chats) VALUES(?,?,?)", uid, name, json.dumps(chats))
        self.emit([uid], {"type": "chat"})

    def api_folder_delete(self, uid, d):
        self.run("DELETE FROM folders WHERE id=? AND user_id=?", need_int(d, "id", 1), uid)
        self.emit([uid], {"type": "chat"})

    # ---- messages ----
    def api_messages(self, uid, d):
        chat_id = need_int(d, "chat_id", 1)
        self.membership(uid, chat_id)
        limit = need_int(d, "limit", 1, 1000)
        rows = self.q("SELECT * FROM messages WHERE chat_id=? AND id NOT IN "
                      "(SELECT message_id FROM hidden WHERE user_id=?) ORDER BY id DESC LIMIT ?",
                      chat_id, uid, limit)
        read_upto = self.one("SELECT COALESCE(MAX(last_read),0) FROM members WHERE chat_id=? AND user_id!=?",
                             chat_id, uid)[0]
        pins = self.q("SELECT id,text,kind FROM messages WHERE chat_id=? AND pinned=1 ORDER BY id DESC", chat_id)
        sched = self.q("SELECT id,text,send_at FROM scheduled WHERE chat_id=? AND sender=? ORDER BY send_at",
                       chat_id, uid)
        return {"messages": [self.message_view(m, uid, read_upto) for m in reversed(rows)],
                "pins": [dict(p) for p in pins], "scheduled": [dict(s) for s in sched]}

    def reply_target(self, chat_id, d):
        if d.get("reply_to") is None:
            return None
        reply_to = need_int(d, "reply_to", 1)
        if not self.one("SELECT 1 FROM messages WHERE id=? AND chat_id=?", reply_to, chat_id):
            raise ApiError("сообщение для ответа не найдено")
        return reply_to

    def api_send(self, uid, d):
        chat_id = need_int(d, "chat_id", 1)
        self.check_can_post(uid, chat_id)
        kind = d.get("kind", "text")
        text = need_str(d, "text", 4096, default="")
        reply_to = self.reply_target(chat_id, d)
        file_id, extra = None, {}
        if kind == "text":
            if not text:
                raise ApiError("пустое сообщение")
            if d.get("send_at"):
                send_at = d["send_at"]
                if type(send_at) is not int or not now() < send_at <= now() + 365 * 86400:
                    raise ApiError("время отправки: в будущем, но не дальше года")
                self.run("INSERT INTO scheduled(chat_id,sender,text,reply_to,send_at) VALUES(?,?,?,?,?)",
                         chat_id, uid, text, reply_to, send_at)
                self.emit([uid], {"type": "chat", "chat_id": chat_id})
                return
        elif kind in ("file", "photo", "voice", "video"):
            file_id = need_int(d, "file_id", 1)
            mime = self.own_file(uid, file_id)["mime"]
            prefix = {"photo": "image/", "voice": "audio/", "video": "video/", "file": ""}[kind]
            if not mime.startswith(prefix):
                raise ApiError("тип файла не совпадает")
        elif kind == "sticker":
            extra = {"sticker": need_int(d, "sticker", 0, 11)}
        elif kind == "poll":
            options = d.get("options")
            if (not text or not isinstance(options, list) or not 2 <= len(options) <= 10
                    or any(not isinstance(o, str) or not 0 < len(o.strip()) <= 100 for o in options)):
                raise ApiError("опрос: вопрос и 2-10 вариантов")
            extra = {"options": [o.strip() for o in options]}
        else:
            raise ApiError("неверный тип сообщения")
        return {"id": self.add_message(chat_id, uid, kind, text, file_id, reply_to, extra=extra)}

    def get_message(self, uid, d):
        m = self.one("SELECT * FROM messages WHERE id=?", need_int(d, "id", 1))
        if not m or self.one("SELECT 1 FROM hidden WHERE message_id=? AND user_id=?", m["id"], uid):
            raise ApiError("сообщение не найдено", 404)
        self.membership(uid, m["chat_id"])
        return m

    def api_edit(self, uid, d):
        m = self.get_message(uid, d)
        if m["sender"] != uid or m["kind"] not in ("text", "file", "photo", "video") or m["fwd"]:
            raise ApiError("это сообщение нельзя изменить", 403)
        self.check_can_post(uid, m["chat_id"])
        text = need_str(d, "text", 4096, 1 if m["kind"] == "text" else 0)
        self.run("UPDATE messages SET text=?,edited=? WHERE id=?", text, now(), m["id"])
        self.touch_chat(m["chat_id"])

    def api_delete(self, uid, d):
        m = self.get_message(uid, d)
        if d.get("for_all"):
            chat = self.one("SELECT type FROM chats WHERE id=?", m["chat_id"])
            admin = chat["type"] in ("group", "channel") and \
                self.membership(uid, m["chat_id"])["role"] in ("owner", "admin")
            if not (m["sender"] == uid or chat["type"] == "private" or admin):
                raise ApiError("нельзя удалить у всех", 403)
            for table in ("hidden", "reactions", "votes"):
                self.run(f"DELETE FROM {table} WHERE message_id=?", m["id"])
            self.run("DELETE FROM messages WHERE id=?", m["id"])
            self.touch_chat(m["chat_id"])
        else:
            self.run("INSERT OR IGNORE INTO hidden VALUES(?,?)", m["id"], uid)
            self.emit([uid], {"type": "chat", "chat_id": m["chat_id"]})

    def api_forward(self, uid, d):
        m = self.get_message(uid, d)
        chat_id = need_int(d, "chat_id", 1)
        self.check_can_post(uid, chat_id)
        if m["kind"] in ("system", "gift"):
            raise ApiError("это сообщение нельзя переслать")
        origin = m["fwd"] or self.get_user(m["sender"])["name"]
        self.add_message(chat_id, uid, m["kind"], m["text"], m["file_id"], fwd=origin,
                         extra=json.loads(m["extra"] or "{}"))

    def api_pin_message(self, uid, d):
        m = self.get_message(uid, d)
        chat = self.one("SELECT type FROM chats WHERE id=?", m["chat_id"])
        if chat["type"] in ("group", "channel"):
            self.require_admin(uid, m["chat_id"])
        else:
            self.check_can_post(uid, m["chat_id"])
        self.run("UPDATE messages SET pinned=? WHERE id=?", 1 if d.get("on") else 0, m["id"])
        self.touch_chat(m["chat_id"])

    def api_react(self, uid, d):
        m = self.get_message(uid, d)
        emoji = need_str(d, "emoji", 8, 1)
        old = self.one("SELECT emoji FROM reactions WHERE message_id=? AND user_id=?", m["id"], uid)
        self.run("DELETE FROM reactions WHERE message_id=? AND user_id=?", m["id"], uid)
        if not old or old[0] != emoji:
            self.run("INSERT INTO reactions VALUES(?,?,?)", m["id"], uid, emoji)
        self.touch_chat(m["chat_id"])

    def api_vote(self, uid, d):
        m = self.get_message(uid, d)
        if m["kind"] != "poll":
            raise ApiError("это не опрос")
        option = need_int(d, "option", 0, len(json.loads(m["extra"])["options"]) - 1)
        self.run("INSERT OR REPLACE INTO votes VALUES(?,?,?)", m["id"], uid, option)
        self.touch_chat(m["chat_id"])

    def api_read(self, uid, d):
        chat_id, upto = need_int(d, "chat_id", 1), need_int(d, "upto")
        if upto <= self.membership(uid, chat_id)["last_read"]:
            return
        self.run("UPDATE members SET last_read=? WHERE chat_id=? AND user_id=?", upto, chat_id, uid)
        self.touch_chat(chat_id)

    def api_typing(self, uid, d):
        chat_id = need_int(d, "chat_id", 1)
        self.check_can_post(uid, chat_id)
        self.emit([i for i in self.member_ids(chat_id) if i != uid],
                  {"type": "typing", "chat_id": chat_id, "name": self.get_user(uid)["name"]})

    def api_scheduled_cancel(self, uid, d):
        self.run("DELETE FROM scheduled WHERE id=? AND sender=?", need_int(d, "id", 1), uid)
        self.emit([uid], {"type": "chat"})

    # ---- calls: the server only relays WebRTC signalling between private-chat peers ----
    def api_call_signal(self, uid, d):
        target = need_int(d, "to", 1)
        if target == uid or self.blocked(uid, target) or not self.one(
                "SELECT 1 FROM members x JOIN members y ON x.chat_id=y.chat_id JOIN chats c ON c.id=x.chat_id "
                "WHERE c.type='private' AND x.user_id=? AND y.user_id=?", uid, target):
            raise ApiError("звонок недоступен", 403)
        signal = d.get("signal")
        if not isinstance(signal, dict) or signal.get("t") not in ("offer", "answer", "ice", "end", "busy"):
            raise ApiError("неверный сигнал")
        if signal["t"] == "offer" and not self.streams.get(target):
            raise ApiError("собеседник не в сети")
        self.emit([target], {"type": "call", "from": self.user_brief(uid), "signal": signal})

    # ---- stories ----
    def api_story_add(self, uid, d):
        if self.is_frozen(uid):
            raise ApiError("аккаунт временно ограничен: публикация историй недоступна", 403)
        file_id = need_int(d, "file_id", 1)
        self.own_file(uid, file_id, images_only=True)
        self.run("INSERT INTO stories(user_id,file_id,caption,created) VALUES(?,?,?,?)",
                 uid, file_id, need_str(d, "caption", 200, default=""), now())

    def can_see_stories(self, viewer, author):
        return viewer == author or (not self.blocked(viewer, author) and bool(self.one(
            "SELECT 1 FROM members x JOIN members y ON x.chat_id=y.chat_id JOIN chats c ON c.id=x.chat_id "
            "WHERE c.type='private' AND x.user_id=? AND y.user_id=?", viewer, author)))

    def api_stories(self, uid, d):
        out = []
        for s in self.q("SELECT * FROM stories WHERE created>? ORDER BY id", now() - STORY_TTL):
            if not self.can_see_stories(uid, s["user_id"]):
                continue
            seen = bool(self.one("SELECT 1 FROM story_views WHERE story_id=? AND user_id=?", s["id"], uid))
            views = self.one("SELECT COUNT(*) FROM story_views WHERE story_id=?", s["id"])[0]
            out.append({"id": s["id"], "user": self.user_brief(s["user_id"]), "file_id": s["file_id"],
                        "caption": s["caption"], "created": s["created"], "seen": seen,
                        "views": views if s["user_id"] == uid else None})
        return {"stories": out}

    def api_story_view(self, uid, d):
        s = self.one("SELECT * FROM stories WHERE id=?", need_int(d, "id", 1))
        if s and s["user_id"] != uid and self.can_see_stories(uid, s["user_id"]):
            self.run("INSERT OR IGNORE INTO story_views VALUES(?,?)", s["id"], uid)

    def api_story_delete(self, uid, d):
        self.run("DELETE FROM stories WHERE id=? AND user_id=?", need_int(d, "id", 1), uid)

    # ---- wallet and gifts ----
    def api_wallet(self, uid, d):
        u = self.get_user(uid)
        return {"stars": u["stars"], "bruli": u["stars"], "next_daily": u["last_daily"] + 86400,
                "history": [dict(r) for r in
                            self.q("SELECT delta,reason,created FROM tx WHERE user_id=? ORDER BY id DESC LIMIT 50",
                                   uid)]}

    def api_daily(self, uid, d):
        if self.get_user(uid)["last_daily"] + 86400 > now():
            raise ApiError("бонус уже получен, приходи позже")
        self.run("UPDATE users SET last_daily=? WHERE id=?", now(), uid)
        self.pay(uid, DAILY_STARS, "Ежедневный бонус")

    def api_gift_catalog(self, uid, d):
        sold = {r[0]: r[1] for r in self.q("SELECT kind,COUNT(*) FROM gifts GROUP BY kind")}
        nft_offers = []
        for kind, offer in NFT_OFFERS.items():
            model, backdrop, symbol = offer["model"], offer["backdrop"], offer["symbol"]
            rarity = self.collectible_rarity(model, backdrop, symbol, kind)
            nft_offers.append({"kind": kind, "title": GIFTS[kind][0], "price": offer["price"],
                "model": model, "model_name": (MODEL_VARIANTS.get(kind, DEFAULT_MODEL_VARIANTS))[model],
                "backdrop": backdrop, "backdrop_name": BACKDROP_NAMES[backdrop],
                "symbol": symbol, "symbol_name": SYMBOL_NAMES[symbol], "rarity": rarity,
                "supply": GIFTS[kind][2], "left": GIFTS[kind][2] - sold.get(kind, 0)})
        return {"upgrade_price": 0, "upgrade_cost": 0, "gifts": [
            {"kind": k, "title": v[0], "price": v[1], "supply": v[2], "left": v[2] - sold.get(k, 0)}
            for k, v in GIFTS.items() if k != "black_edition"], "nft_offers": nft_offers}

    def api_gift_send(self, uid, d):
        if self.is_frozen(uid): raise ApiError("аккаунт временно ограничен: отправка подарков недоступна", 403)
        kind, target = d.get("kind"), need_int(d, "user_id", 1)
        if kind not in GIFTS or kind == "black_edition":
            raise ApiError("этот предмет нельзя купить как обычный подарок")
        self.get_user(target)
        if self.blocked(uid, target):
            raise ApiError("пользователь заблокирован", 403)
        title, price, supply, _ = GIFTS[kind]
        if self.one("SELECT COUNT(*) FROM gifts WHERE kind=?", kind)[0] >= supply:
            raise ApiError("подарок распродан")
        note = need_str(d, "note", 128, default="")
        self.pay(uid, -price, f"Подарок «{title}»")
        gift_id = self.run("INSERT INTO gifts(kind,owner,sender,note,anonymous,created) VALUES(?,?,?,?,?,?)",
                           kind, target, uid, note, 1 if d.get("anonymous") else 0, now()).lastrowid
        self.run("INSERT INTO gift_history(gift_id,from_user,to_user,action,created) VALUES(?,?,?,?,?)",
                 gift_id, None if d.get("anonymous") else uid, target, "gift", now())
        # An anonymous gift must not create a message that names the sender.
        if not d.get("anonymous"):
            self.add_message(self.private_chat(uid, target), uid, "gift", note, extra={"gift_id": gift_id})
        self.emit([target], {"type": "gift"})
        return {"id": gift_id}

    def api_gift_purchase_nft(self, uid, d):
        kind = d.get("kind")
        offer = NFT_OFFERS.get(kind)
        if not offer:
            raise ApiError("такого предложения нет в официальном магазине")
        if self.one("SELECT COUNT(*) FROM gifts WHERE kind=?", kind)[0] >= GIFTS[kind][2]:
            raise ApiError("тираж исчерпан")
        # Price and traits are read only from the server catalogue, never from client input.
        price = offer["price"]
        self.pay(uid, -price, f"Официальный NFT «{GIFTS[kind][0]}»")
        serial = self.one("SELECT COALESCE(MAX(serial),0)+1 FROM gifts WHERE kind=?", kind)[0]
        model, backdrop, symbol = offer["model"], offer["backdrop"], offer["symbol"]
        rarity = self.collectible_rarity(model, backdrop, symbol, kind)
        gift_id = self.run("INSERT INTO gifts(kind,owner,sender,serial,model,backdrop,symbol,created,rarity) "
                           "VALUES(?,?,NULL,?,?,?,?,?,?)", kind, uid, serial, model, backdrop, symbol, now(), rarity).lastrowid
        self.run("INSERT INTO gift_history(gift_id,from_user,to_user,action,price,created) VALUES(?,NULL,?,?,?,?)",
                 gift_id, uid, "official_purchase", price, now())
        self.emit([uid], {"type": "gift"})
        return {"id": gift_id, "serial": serial}

    def my_gift(self, uid, d):
        g = self.one("SELECT * FROM gifts WHERE id=? AND owner=?", need_int(d, "id", 1), uid)
        if not g:
            raise ApiError("это не ваш подарок", 403)
        return g

    def api_gift_upgrade(self, uid, d):
        g = self.my_gift(uid, d)
        if g["serial"]:
            raise ApiError("уже коллекционный")
        serial = self.one("SELECT COALESCE(MAX(serial),0)+1 FROM gifts WHERE kind=?", g["kind"])[0]
        # Upgrade is deterministic: the same gift kind always maps to its disclosed shop traits.
        offer = NFT_OFFERS[g["kind"]]
        model, backdrop, symbol = offer["model"], offer["backdrop"], offer["symbol"]
        rarity = self.collectible_rarity(model, backdrop, symbol, g["kind"])
        self.run("UPDATE gifts SET serial=?,model=?,backdrop=?,symbol=?,rarity=? WHERE id=?",
                 serial, model, backdrop, symbol, rarity, g["id"])
        self.run("INSERT INTO gift_history(gift_id,from_user,to_user,action,created) VALUES(?,?,?,?,?)",
                 g["id"], uid, uid, "upgrade", now())
        self.touch_gift(g["id"])

    def api_gift_flag(self, uid, d):
        g = self.my_gift(uid, d)
        flag, on = d.get("flag"), 1 if d.get("on") else 0
        if flag == "pinned":
            if on and not g["pinned"] and self.one(
                    "SELECT COUNT(*) FROM gifts WHERE owner=? AND pinned=1", uid)[0] >= MAX_PINNED_GIFTS:
                raise ApiError(f"можно закрепить не больше {MAX_PINNED_GIFTS}")
            self.run("UPDATE gifts SET pinned=?,hidden=CASE WHEN ? THEN 0 ELSE hidden END WHERE id=?",
                     on, on, g["id"])
        elif flag == "hidden":
            self.run("UPDATE gifts SET hidden=?,pinned=CASE WHEN ? THEN 0 ELSE pinned END WHERE id=?",
                     on, on, g["id"])
        elif flag == "wear":
            if not g["serial"]:
                raise ApiError("надеть можно только коллекционный")
            self.run("UPDATE users SET wear=? WHERE id=?", g["id"] if on else None, uid)
            self.touch_user(uid)
        else:
            raise ApiError("неверный флаг")

    def move_gift(self, gift_id, new_owner, sender, action="transfer", price=None):
        old_owner = self.one("SELECT owner FROM gifts WHERE id=?", gift_id)["owner"]
        for r in self.q("SELECT id FROM users WHERE wear=?", gift_id):
            self.run("UPDATE users SET wear=NULL WHERE id=?", r[0])
            self.touch_user(r[0])
        self.run("UPDATE gifts SET owner=?,sender=?,price=NULL,pinned=0,hidden=0,anonymous=0,note='' WHERE id=?",
                 new_owner, sender, gift_id)
        self.run("INSERT INTO gift_history(gift_id,from_user,to_user,action,price,created) VALUES(?,?,?,?,?,?)",
                 gift_id, old_owner, new_owner, action, price, now())
        self.touch_gift(gift_id)

    def api_gift_transfer(self, uid, d):
        if self.is_frozen(uid): raise ApiError("аккаунт временно ограничен: передача NFT недоступна", 403)
        g = self.my_gift(uid, d)
        target = need_int(d, "user_id", 1)
        self.get_user(target)
        if not g["serial"]:
            raise ApiError("передать можно только коллекционный")
        if target == uid or self.blocked(uid, target):
            raise ApiError("нельзя передать этому пользователю")
        self.move_gift(g["id"], target, uid)
        self.add_message(self.private_chat(uid, target), uid, "gift", "", extra={"gift_id": g["id"]})
        self.emit([target], {"type": "gift"})

    def api_gift_convert(self, uid, d):
        g = self.my_gift(uid, d)
        if g["serial"] or g["sender"] is None:
            raise ApiError("этот подарок нельзя обменять")
        self.run("DELETE FROM gifts WHERE id=?", g["id"])
        self.touch_gift(g["id"])
        self.pay(uid, GIFTS[g["kind"]][3], "Обмен подарка на брюли")

    def api_gift_sell(self, uid, d):
        if self.is_frozen(uid): raise ApiError("аккаунт временно ограничен: публикация лотов недоступна", 403)
        g = self.my_gift(uid, d)
        if not g["serial"]:
            raise ApiError("продавать можно только коллекционные")
        price = None if d.get("price") is None else need_int(d, "price", 1, 10**9)
        self.run("UPDATE gifts SET price=? WHERE id=?", price, g["id"])

    def api_gift_market(self, uid, d):
        rows = self.q("SELECT * FROM gifts WHERE price IS NOT NULL ORDER BY price LIMIT 200")
        return {"gifts": [self.gift_view(g, uid) for g in rows]}

    def api_gift_buy(self, uid, d):
        g = self.one("SELECT * FROM gifts WHERE id=?", need_int(d, "id", 1))
        if not g or g["price"] is None or g["owner"] == uid:
            raise ApiError("лот недоступен")
        if d.get("price") != g["price"]:
            raise ApiError("цена изменилась, обнови маркет")
        self.pay(uid, -g["price"], "Покупка подарка на маркете")
        self.pay(g["owner"], g["price"], "Продажа подарка")
        self.emit([g["owner"]], {"type": "gift"})
        self.move_gift(g["id"], uid, None, action="sale", price=g["price"])

    # ---- collectible usernames and numbers ----
    # ---- Bruligram administration; all checks and money changes run in one DB transaction ----
    def admin_role(self, uid):
        row = self.one("SELECT role FROM admin_roles WHERE user_id=?", uid)
        if not row:
            raise ApiError("нет доступа к панели управления", 403)
        return row["role"]

    def audit(self, actor, action, target=None, details=""):
        self.run("INSERT INTO audit_log(actor,action,target,details,created) VALUES(?,?,?,?,?)",
                 actor, action, target, details[:1000], now())

    def api_admin_users(self, uid, d):
        self.admin_role(uid)
        q = need_str(d, "q", 64, 1).casefold().lstrip("@")
        rows = self.q("SELECT id,login,name,stars,created,verified FROM users WHERE fold(login) LIKE ? OR fold(name) LIKE ? ORDER BY id LIMIT 30",
                      "%"+q+"%", "%"+q+"%")
        out = []
        for r in rows:
            fr = self.one("SELECT reason,expires FROM freezes WHERE user_id=?", r["id"])
            ar = self.one("SELECT role FROM admin_roles WHERE user_id=?", r["id"])
            out.append({**dict(r), "badges": [b["badge"] for b in self.q("SELECT badge FROM user_badges WHERE user_id=?", r["id"])], "bruli": r["stars"], "frozen": bool(fr and (fr["expires"] is None or fr["expires"] > now())),
                        "freeze": dict(fr) if fr else None, "admin_role": ar["role"] if ar else None})
        return {"users": out}

    def api_admin_role(self, uid, d):
        actor_role = self.admin_role(uid)
        if actor_role != "owner":
            raise ApiError("назначать администраторов может только владелец", 403)
        target, role = need_int(d, "user_id", 1), d.get("role")
        self.get_user(target)
        if role not in ("admin", "moderator", "none"):
            raise ApiError("неверная роль")
        if target == uid:
            raise ApiError("нельзя изменить собственную роль")
        if self.one("SELECT 1 FROM admin_roles WHERE user_id=? AND role='owner'", target):
            raise ApiError("нельзя изменить роль владельца", 403)
        if role == "none":
            self.run("DELETE FROM admin_roles WHERE user_id=? AND role!='owner'", target)
        else:
            self.run("INSERT INTO admin_roles(user_id,role,created,created_by) VALUES(?,?,?,?) "
                     "ON CONFLICT(user_id) DO UPDATE SET role=excluded.role,created=excluded.created,created_by=excluded.created_by",
                     target, role, now(), uid)
        self.audit(uid, "admin_role", target, role)

    def api_admin_freeze(self, uid, d):
        role = self.admin_role(uid)
        target = need_int(d, "user_id", 1)
        self.get_user(target)
        if target == uid or self.one("SELECT role FROM admin_roles WHERE user_id=? AND role='owner'", target):
            raise ApiError("нельзя ограничить этого пользователя", 403)
        target_role = self.one("SELECT role FROM admin_roles WHERE user_id=?", target)
        if target_role and target_role["role"] == "admin" and role != "owner":
            raise ApiError("ограничить администратора может только владелец", 403)
        if role == "moderator" and target_role and target_role["role"] == "admin":
            raise ApiError("модератор не может ограничивать администратора", 403)
        reason = need_str(d, "reason", 300, 1)
        duration = d.get("duration")
        if duration is not None and (type(duration) is not int or not 60 <= duration <= 365*86400):
            raise ApiError("срок должен быть от минуты до года")
        expires = now() + duration if duration else None
        self.run("INSERT INTO freezes(user_id,reason,expires,created,created_by) VALUES(?,?,?,?,?) "
                 "ON CONFLICT(user_id) DO UPDATE SET reason=excluded.reason,expires=excluded.expires,created=excluded.created,created_by=excluded.created_by",
                 target, reason, expires, now(), uid)
        self.audit(uid, "freeze", target, reason)

    def api_admin_unfreeze(self, uid, d):
        role = self.admin_role(uid)
        target = need_int(d, "user_id", 1)
        target_role = self.one("SELECT role FROM admin_roles WHERE user_id=?", target)
        if target_role and target_role["role"] == "admin" and role != "owner":
            raise ApiError("снять ограничение с администратора может только владелец", 403)
        self.run("DELETE FROM freezes WHERE user_id=?", target)
        self.audit(uid, "unfreeze", target, "")

    def api_admin_balance(self, uid, d):
        role = self.admin_role(uid)
        target, amount = need_int(d, "user_id", 1), need_int(d, "amount", 1, 10**9)
        self.get_user(target)
        action = d.get("action")
        if action not in ("credit", "debit"):
            raise ApiError("неверная операция")
        if role == "moderator" and amount > 1000:
            raise ApiError("лимит модератора — 1000 брюлей за операцию", 403)
        delta = amount if action == "credit" else -amount
        self.pay(target, delta, "Админ: начисление брюлей" if delta > 0 else "Админ: списание брюлей")
        self.audit(uid, "balance_"+action, target, str(amount))

    def api_admin_mint(self, uid, d):
        role = self.admin_role(uid)
        if role not in ("owner", "admin"):
            raise ApiError("только владелец или администратор может выпускать коллекционные предметы", 403)
        target, kind = need_int(d, "user_id", 1), d.get("kind")
        self.get_user(target)
        if kind not in GIFTS:
            raise ApiError("неизвестный тип коллекционного предмета")
        if self.one("SELECT COUNT(*) FROM gifts WHERE kind=?", kind)[0] >= GIFTS[kind][2]:
            raise ApiError("тираж исчерпан")
        serial = self.one("SELECT COALESCE(MAX(serial),0)+1 FROM gifts WHERE kind=?", kind)[0]
        model = need_int(d, "model", 0, 4)
        backdrop = need_int(d, "backdrop", 0, 29)
        symbol = need_int(d, "symbol", 0, 29)
        if kind == "black_edition":
            model, backdrop, symbol = 1, 10, 7
        rarity = self.collectible_rarity(model, backdrop, symbol, kind)
        gift_id = self.run("INSERT INTO gifts(kind,owner,sender,serial,model,backdrop,symbol,created,rarity) "
                           "VALUES(?,?,NULL,?,?,?,?,?,?)", kind, target, serial, model, backdrop, symbol, now(), rarity).lastrowid
        self.run("INSERT INTO gift_history(gift_id,from_user,to_user,action,created) VALUES(?,NULL,?,'mint',?)",
                 gift_id, target, now())
        self.audit(uid, "mint_collectible", target, f"{kind} #{serial}; traits {model}/{backdrop}/{symbol}")
        self.emit([target], {"type": "gift"})
        return {"id": gift_id, "serial": serial}

    def api_admin_verify(self, uid, d):
        role = self.admin_role(uid)
        if role not in ("owner", "admin"):
            raise ApiError("недостаточно прав", 403)
        target = need_int(d, "user_id", 1)
        self.get_user(target)
        verified = 1 if d.get("verified") else 0
        self.run("UPDATE users SET verified=? WHERE id=?", verified, target)
        self.audit(uid, "verification", target, "on" if verified else "off")
        self.touch_user(target)

    def api_admin_badge(self, uid, d):
        role = self.admin_role(uid)
        if role not in ("owner", "admin"):
            raise ApiError("недостаточно прав", 403)
        target = need_int(d, "user_id", 1)
        self.get_user(target)
        badge = need_str(d, "badge", 32, 1)
        if d.get("remove"):
            self.run("DELETE FROM user_badges WHERE user_id=? AND badge=?", target, badge)
        else:
            self.run("INSERT OR IGNORE INTO user_badges(user_id,badge,granted_by,created) VALUES(?,?,?,?)",
                     target, badge, uid, now())
        self.audit(uid, "badge", target, ("remove " if d.get("remove") else "grant ") + badge)
        self.touch_user(target)

    def api_admin_audit(self, uid, d):
        self.admin_role(uid)
        return {"entries": [dict(r) for r in self.q(
            "SELECT id,actor,action,target,details,created FROM audit_log ORDER BY id DESC LIMIT 200")]}

    def settle_auctions(self):
        for n in self.q("SELECT * FROM names WHERE auction_end IS NOT NULL AND auction_end<=?", now()):
            if n["bidder"]:
                if n["owner"]:
                    self.pay(n["owner"], n["top_bid"], f"Аукцион: {n['value']}")
                self.run("UPDATE names SET owner=?,active=0,price=NULL,auction_end=NULL,top_bid=NULL,bidder=NULL "
                         "WHERE id=?", n["bidder"], n["id"])
                self.emit([n["bidder"]], {"type": "wallet"})
            else:  # no bids: a system lot stays on sale at the start price, a user's lot is withdrawn
                self.run("UPDATE names SET auction_end=NULL,price=CASE WHEN owner IS NULL THEN price END "
                         "WHERE id=?", n["id"])

    def api_names(self, uid, d):
        self.settle_auctions()
        def view(n):
            return {"id": n["id"], "type": n["type"], "value": n["value"], "mine": n["owner"] == uid,
                    "active": bool(n["active"]), "price": n["price"], "auction_end": n["auction_end"],
                    "top_bid": n["top_bid"], "leading": n["bidder"] == uid}
        return {"market": [view(n) for n in self.q("SELECT * FROM names WHERE price IS NOT NULL ORDER BY price")],
                "mine": [view(n) for n in self.q("SELECT * FROM names WHERE owner=?", uid)]}

    def get_name(self, d):
        self.settle_auctions()
        n = self.one("SELECT * FROM names WHERE id=?", need_int(d, "id", 1))
        if not n:
            raise ApiError("лот не найден", 404)
        return n

    def api_name_buy(self, uid, d):
        n = self.get_name(d)
        if n["price"] is None or n["auction_end"] or n["owner"] == uid:
            raise ApiError("лот недоступен для покупки")
        if d.get("price") != n["price"]:
            raise ApiError("цена изменилась, обнови маркет")
        self.pay(uid, -n["price"], f"Покупка {n['value']}")
        if n["owner"]:
            self.pay(n["owner"], n["price"], f"Продажа {n['value']}")
        self.run("UPDATE names SET owner=?,active=0,price=NULL WHERE id=?", uid, n["id"])

    def api_name_bid(self, uid, d):
        n = self.get_name(d)
        if not n["auction_end"] or n["owner"] == uid:
            raise ApiError("аукцион недоступен")
        minimum = n["price"] if n["top_bid"] is None else n["top_bid"] + max(1, n["top_bid"] // 20)
        amount = need_int(d, "amount", minimum, 10**9)
        if n["bidder"]:  # refund first so raising your own bid only costs the difference
            self.pay(n["bidder"], n["top_bid"], f"Возврат ставки: {n['value']}")
        self.pay(uid, -amount, f"Ставка: {n['value']}")
        self.run("UPDATE names SET top_bid=?,bidder=? WHERE id=?", amount, uid, n["id"])

    def api_name_sell(self, uid, d):
        if self.is_frozen(uid): raise ApiError("аккаунт временно ограничен: публикация лотов недоступна", 403)
        n = self.get_name(d)
        if n["owner"] != uid:
            raise ApiError("это не ваш лот", 403)
        if n["bidder"]:
            raise ApiError("уже есть ставки, отменить нельзя")
        price = None if d.get("price") is None else need_int(d, "price", 1, 10**9)
        end = None
        if price is not None and d.get("auction_hours"):
            end = now() + need_int(d, "auction_hours", 1, 168) * 3600
        self.run("UPDATE names SET price=?,auction_end=?,active=CASE WHEN ? IS NULL THEN active ELSE 0 END "
                 "WHERE id=?", price, end, price, n["id"])

    def api_name_toggle(self, uid, d):
        n = self.get_name(d)
        if n["owner"] != uid or n["price"] is not None:
            raise ApiError("сначала сними с продажи" if n["owner"] == uid else "это не ваш лот", 403)
        self.run("UPDATE names SET active=? WHERE id=?", 1 if d.get("on") else 0, n["id"])

    def api_name_mint(self, uid, d):
        if self.is_frozen(uid): raise ApiError("аккаунт временно ограничен: выпуск юзернейма недоступен", 403)
        value = need_str(d, "value", 32).lower().lstrip("@")
        if not NAME_RE.match(value) or len(value) < 5:
            raise ApiError("username: 5-32 символа, латиница/цифры/_")
        if self.name_taken(value):
            raise ApiError("уже занят")
        self.pay(uid, -1000, f"Выпуск @{value}")
        self.run("INSERT INTO names(type,value,owner) VALUES('username',?,?)", value, uid)

    # ---- files ----
    def save_upload(self, uid, name, mime, blob):
        used = self.one("SELECT COALESCE(SUM(size),0) FROM files WHERE owner=?", uid)[0]
        if used + len(blob) > 250 * 1024 * 1024:
            raise ApiError("квота файлов пользователя — 250 МБ", 413)
        path = secrets.token_hex(16)
        if self.postgres_enabled:
            object_path = f"{uid}/{path}"
            self.storage_request("POST", object_path, blob, mime)
            stored_path = "storage:" + object_path
        else:
            (self.data / "files" / path).write_bytes(blob)
            stored_path = path
        return self.run("INSERT INTO files(owner,name,mime,size,path) VALUES(?,?,?,?,?)",
                        uid, name[:128] or "file", mime, len(blob), stored_path).lastrowid

    def readable_file(self, uid, file_id):
        f = self.one("SELECT * FROM files WHERE id=?", file_id)
        if not f:
            raise ApiError("файл не найден", 404)
        allowed = (
            f["owner"] == uid
            or self.one("SELECT 1 FROM users WHERE avatar=?", file_id)
            or self.one("SELECT 1 FROM chats c LEFT JOIN members m ON m.chat_id=c.id AND m.user_id=? "
                        "WHERE c.avatar=? AND (m.user_id IS NOT NULL OR c.username IS NOT NULL)", uid, file_id)
            or self.one("SELECT 1 FROM messages x JOIN members m ON m.chat_id=x.chat_id WHERE x.file_id=? "
                        "AND m.user_id=?", file_id, uid)
            or any(self.can_see_stories(uid, s[0]) for s in
                   self.q("SELECT user_id FROM stories WHERE file_id=? AND created>?", file_id, now() - STORY_TTL)))
        if not allowed:
            raise ApiError("нет доступа", 403)
        return dict(f)

    # ---- background work ----
    def tick(self):
        self.settle_auctions()
        for s in self.q("SELECT * FROM scheduled WHERE send_at<=?", now()):
            self.run("DELETE FROM scheduled WHERE id=?", s["id"])
            try:
                self.check_can_post(s["sender"], s["chat_id"])
            except ApiError:
                continue  # author left the chat or got blocked: drop silently
            reply = s["reply_to"] if self.one("SELECT 1 FROM messages WHERE id=?", s["reply_to"]) else None
            self.add_message(s["chat_id"], s["sender"], "text", s["text"], reply_to=reply)

    def ticker(self):
        while not self.stop.wait(1):
            try:
                self.transaction(self.tick)
            except Exception as exc:  # keep the scheduler alive, but say what broke
                print("ticker error:", repr(exc))

    # ---- presence ----
    def presence(self, uid):
        peers = self.q("SELECT DISTINCT y.user_id FROM members x JOIN members y ON x.chat_id=y.chat_id "
                       "JOIN chats c ON c.id=x.chat_id WHERE c.type='private' AND x.user_id=?", uid)
        self.run("UPDATE users SET last_seen=? WHERE id=?", now(), uid)
        self.emit([p[0] for p in peers], {"type": "chat"})


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    app = None
    secure = False

    def log_message(self, fmt, *args):
        pass

    def cookie_token(self):
        match = re.search(r"(?:^|;\s*)orbit=([\w-]+)", self.headers.get("Cookie", ""))
        return match.group(1) if match else None

    def reply(self, code, body, mime="application/json; charset=utf-8", headers=()):
        if not isinstance(body, bytes):
            body = json.dumps(body, ensure_ascii=False).encode()
        self.send_response(code)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        for key, value in headers:
            self.send_header(key, value)
        self.end_headers()
        self.wfile.write(body)

    def user(self):
        uid = self.app.transaction(self.app.session_user, self.cookie_token())
        if uid is None:
            raise ApiError("нужен вход", 401)
        return uid

    def read_body(self, limit):
        try:
            length = int(self.headers.get("Content-Length", ""))
        except ValueError:
            length = -1
        if not 0 <= length <= limit:
            self.close_connection = True
            raise ApiError("слишком большой или неверный запрос", 413)
        body = self.rfile.read(length)
        if len(body) != length:
            raise ApiError("запрос оборван")
        return body

    def do_GET(self):
        self.guard(self.handle_get)

    def do_POST(self):
        self.guard(self.handle_post)

    def guard(self, func):
        try:
            ip = self.client_address[0]
            key = (ip, "auth" if urlparse(self.path).path in ("/api/login", "/api/register") else "general")
            limit, window = (12, 300) if key[1] == "auth" else (180, 60)
            now_s = time.time()
            with self.app.lock:
                hits = [t for t in self.app.rate_hits.get(key, []) if now_s - t < window]
                if len(hits) >= limit:
                    raise ApiError("слишком много запросов, попробуйте позже", 429)
                hits.append(now_s)
                self.app.rate_hits[key] = hits
            func()
        except ApiError as exc:
            self.close_connection = True
            self.reply(exc.code, {"error": str(exc)})
        except (BrokenPipeError, ConnectionError, TimeoutError):
            self.close_connection = True
        except Exception as exc:
            print("request error:", self.path, repr(exc))
            self.close_connection = True
            self.reply(500, {"error": "внутренняя ошибка сервера"})

    def handle_get(self):
        path = unquote(urlparse(self.path).path)
        if path == "/api/config":
            return self.reply(200, {"supabase_auth": self.app.supabase_auth_enabled})
        if path == "/api/events":
            return self.stream(self.user())
        if path.startswith("/files/") and path[7:].isdigit():
            info = self.app.transaction(self.app.readable_file, self.user(), int(path[7:]))
            return self.send_file(info)
        name = "index.html" if path == "/" else path.lstrip("/")
        target = STATIC / name
        if "/" in name or "\\" in name or not target.is_file():
            raise ApiError("не найдено", 404)
        mime = mimetypes.types_map.get(target.suffix, "application/octet-stream")
        if target.suffix == ".js":
            mime = "text/javascript"  # Windows registry can map .js to text/plain
        elif target.suffix == ".webmanifest":
            mime = "application/manifest+json"
        self.reply(200, target.read_bytes(), mime + "; charset=utf-8",
                   [("Cache-Control", "no-cache"),
                    ("Content-Security-Policy", "default-src 'self'; style-src 'self' 'unsafe-inline'; "
                                                "img-src 'self' data: blob:; media-src 'self' blob:")])

    def send_file(self, info):
        stored_path = info["path"]
        if stored_path.startswith("storage:"):
            blob = self.app.storage_request("GET", stored_path[len("storage:"):], mime=info["mime"])
        else:
            blob = (self.app.data / "files" / stored_path).read_bytes()
        total, start, end, code = len(blob), 0, len(blob) - 1, 200
        headers = [("Accept-Ranges", "bytes"), ("Cache-Control", "private, max-age=3600")]
        match = re.match(r"bytes=(\d+)-(\d*)$", self.headers.get("Range", ""))
        if match and int(match[1]) < total:  # needed for seeking audio/video
            start = int(match[1])
            end = min(int(match[2]), total - 1) if match[2] else total - 1
            if end >= start:
                code = 206
                headers.append(("Content-Range", f"bytes {start}-{end}/{total}"))
            else:
                start, end = 0, total - 1
        inline = info["mime"] in INLINE_MIME
        if not inline:
            safe = re.sub(r"[^\w. -]", "_", info["name"], flags=re.ASCII)
            headers.append(("Content-Disposition", f'attachment; filename="{safe}"'))
        self.reply(code, blob[start:end + 1], info["mime"] if inline else "application/octet-stream", headers)

    def handle_post(self):
        path = urlparse(self.path).path
        if self.headers.get("X-Orbit") != "1":  # cross-site pages cannot set this without CORS approval
            raise ApiError("запрос отклонён", 403)
        app = self.app
        if path == "/api/upload":
            uid = self.user()
            blob = self.read_body(MAX_UPLOAD)
            name = unquote(self.headers.get("X-Filename", "file"))
            name = Path(name.replace("\\\\", "/")).name[:128] or "file"
            mime = self.headers.get("Content-Type", "").split(";")[0].strip().lower()
            if not re.fullmatch(r"[\w.+-]+/[\w.+-]+", mime):
                mime = "application/octet-stream"
            return self.reply(200, {"id": app.transaction(app.save_upload, uid, name, mime, blob)})
        try:
            data = json.loads(self.read_body(MAX_JSON) or b"{}")
        except (ValueError, RecursionError):
            raise ApiError("неверный JSON")
        if not isinstance(data, dict):
            raise ApiError("неверный JSON")
        action = path.removeprefix("/api/")
        if action in ("register", "login"):
            token = app.transaction(getattr(app, action), data)
            cookie = f"orbit={token}; HttpOnly; SameSite=Strict; Path=/; Max-Age=2592000"
            if self.secure:
                cookie += "; Secure"
            return self.reply(200, {}, headers=[("Set-Cookie", cookie)])
        uid = self.user()
        if action == "logout":
            app.transaction(app.run, "DELETE FROM sessions WHERE token=?",
                            hashlib.sha256(self.cookie_token().encode()).hexdigest())
            return self.reply(200, {}, headers=[("Set-Cookie", "orbit=; Path=/; Max-Age=0")])
        func = getattr(app, "api_" + action, None) if re.fullmatch(r"[a-z_]+", action) else None
        if not func:
            raise ApiError("неизвестный метод", 404)
        self.reply(200, app.transaction(func, uid, data) or {})

    def stream(self, uid):
        app, events = self.app, queue.Queue(maxsize=500)
        self.close_connection = True
        self.send_response(HTTPStatus.OK)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Connection", "close")
        self.end_headers()
        with app.lock:
            first = not app.streams.get(uid)
            app.streams.setdefault(uid, set()).add(events)
        try:
            if first:
                app.transaction(app.presence, uid)
            self.wfile.write(b": ok\n\n")
            self.wfile.flush()
            while not app.stop.is_set():
                try:
                    event = events.get(timeout=10)
                    chunk = f"data: {json.dumps(event, ensure_ascii=False)}\n\n".encode()
                except queue.Empty:
                    chunk = b": ping\n\n"
                self.wfile.write(chunk)
                self.wfile.flush()
        finally:
            with app.lock:
                app.streams[uid].discard(events)
                last = not app.streams[uid]
            if last:
                app.transaction(app.presence, uid)


def make_server(host, port, data_dir, cert=None, key=None):
    app = App(data_dir)
    handler = type("BoundHandler", (Handler,), {"app": app, "secure": bool(cert), "timeout": 60})
    server = ThreadingHTTPServer((host, port), handler)
    server.daemon_threads = True
    if cert:
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(cert, key)
        server.socket = context.wrap_socket(server.socket, server_side=True)
    threading.Thread(target=app.ticker, daemon=True).start()
    return server


def main():
    parser = argparse.ArgumentParser(description="Bruligram messenger")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8080)
    parser.add_argument("--data", default=str(ROOT / "data"))
    parser.add_argument("--cert", help="TLS certificate (needed for mic/camera outside localhost)")
    parser.add_argument("--key", help="TLS private key")
    args = parser.parse_args()
    server = make_server(args.host, args.port, args.data, args.cert, args.key)
    scheme = "https" if args.cert else "http"
    print(f"Bruligram: {scheme}://{'localhost' if args.host in ('127.0.0.1', '0.0.0.0') else args.host}:{args.port}")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
