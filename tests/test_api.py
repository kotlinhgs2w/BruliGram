"""End-to-end tests: real HTTP server on a random port, temporary database."""
import json
import sys
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request
from http.cookiejar import CookieJar
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import server  # noqa: E402


class Client:
    def __init__(self, base):
        self.base = base
        self.http = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(CookieJar()))

    def request(self, path, body=None, headers=None):
        request = urllib.request.Request(self.base + path, data=body, headers=headers or {})
        try:
            with self.http.open(request, timeout=10) as response:
                return response.status, response.read()
        except urllib.error.HTTPError as error:
            return error.code, error.read()

    def call(self, method, expect=200, **data):
        code, body = self.request("/api/" + method, json.dumps(data).encode(),
                                  {"X-Orbit": "1", "Content-Type": "application/json"})
        assert code == expect, f"{method}: {code} {body.decode()}"
        return json.loads(body)

    def upload(self, name, mime, blob):
        code, body = self.request("/api/upload", blob, {"X-Orbit": "1", "X-Filename": name, "Content-Type": mime})
        assert code == 200, body
        return json.loads(body)["id"]


class ApiTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        self.server = server.make_server("127.0.0.1", 0, self.dir.name)
        self.app = self.server.RequestHandlerClass.app
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        base = f"http://127.0.0.1:{self.server.server_address[1]}"
        self.users = []
        for login in ("alice", "bobby", "carol"):
            client = Client(base)
            client.call("register", login=login, password="password123", name=login.title())
            client.id = client.call("state")["me"]["id"]
            self.users.append(client)
        self.base = base

    def tearDown(self):
        self.app.stop.set()
        self.server.shutdown()
        self.server.server_close()
        with self.app.lock:
            self.app.db.close()
        self.dir.cleanup()

    def messages(self, client, chat):
        return client.call("messages", chat_id=chat, limit=100)

    def stars(self, client):
        return client.call("wallet")["stars"]

    def test_auth_and_csrf(self):
        anon = Client(self.base)
        anon.call("state", expect=401)
        anon.call("login", expect=401, login="alice", password="wrong-password")
        anon.call("login", login="alice", password="password123")
        self.assertEqual(anon.call("state")["me"]["login"], "alice")
        code, _ = anon.request("/api/state", b"{}", {"Content-Type": "application/json"})
        self.assertEqual(code, 403)
        anon.call("logout")
        anon.call("state", expect=401)
        self.assertEqual(anon.request("/../server.py")[0], 404)
        self.assertEqual(anon.request("/%2e%2e%2fserver.py")[0], 404)

    def test_cyrillic_search(self):
        a, b, _ = self.users
        b.call("update_profile", name="Борис Ёж", bio="")
        a.call("create_chat", type="channel", title="Новости Орбиты", username="orbitnews")
        self.assertEqual([u["id"] for u in a.call("search", q="борис ёж")["users"]], [b.id])
        self.assertEqual(len(a.call("search", q="НОВОСТИ")["chats"]), 1)

    def test_messaging(self):
        a, b, c = self.users
        chat = a.call("open_private", user_id=b.id)["chat_id"]
        first = a.call("send", chat_id=chat, text="Привет, бро")["id"]
        self.assertEqual(b.call("state")["chats"][-1]["unread"], 1)
        c.call("messages", expect=403, chat_id=chat, limit=10)
        c.call("react", expect=403, id=first, emoji="👍")
        b.call("send", chat_id=chat, text="ответ", reply_to=first)
        b.call("edit", expect=403, id=first, text="hack")
        a.call("edit", id=first, text="Привет!")
        b.call("react", id=first, emoji="🔥")
        b.call("read", chat_id=chat, upto=first)
        view = self.messages(a, chat)["messages"]
        self.assertTrue(view[0]["read"] and view[0]["edited"])
        self.assertEqual(view[1]["reply"]["id"], first)
        b.call("pin_message", id=first, on=True)
        self.assertEqual(len(self.messages(a, chat)["pins"]), 1)
        b.call("delete", id=first)
        self.assertEqual(len(self.messages(b, chat)["messages"]), 1)
        self.assertEqual(len(self.messages(a, chat)["messages"]), 2)
        a.call("delete", id=first, for_all=True)
        self.assertEqual(len(self.messages(a, chat)["messages"]), 1)
        self.assertEqual(len(a.call("search", q="ОТВЕТ")["messages"]), 1)
        self.assertEqual(c.call("search", q="ответ")["messages"], [])
        b.call("block", user_id=a.id, on=True)
        a.call("send", expect=403, chat_id=chat, text="x")

    def test_groups_channels_polls_scheduled(self):
        a, b, c = self.users
        group = a.call("create_chat", type="group", title="G", members=[b.id])["chat_id"]
        poll = b.call("send", chat_id=group, kind="poll", text="?", options=["да", "нет"])["id"]
        a.call("vote", id=poll, option=1)
        a.call("vote", expect=400, id=poll, option=2)
        self.assertEqual(self.messages(a, group)["messages"][-1]["poll"]["counts"], [0, 1])
        b.call("member", expect=403, chat_id=group, user_id=a.id, action="remove")
        channel = a.call("create_chat", type="channel", title="News", username="newschan")["chat_id"]
        c.call("join", chat_id=channel)
        c.call("send", expect=403, chat_id=channel, text="spam")
        a.call("send", chat_id=group, text="later", send_at=int(time.time()) + 1)
        self.assertEqual(len(self.messages(a, group)["scheduled"]), 1)
        deadline = time.time() + 6
        while self.messages(b, group)["messages"][-1]["text"] != "later":
            self.assertLess(time.time(), deadline, "scheduled message was not delivered")
            time.sleep(0.3)
        c.call("forward", expect=403, id=poll, chat_id=channel)
        a.call("leave", chat_id=group)
        self.assertNotIn(group, [x["id"] for x in b.call("state")["chats"]])

    def test_files_are_private(self):
        a, b, c = self.users
        chat = a.call("open_private", user_id=b.id)["chat_id"]
        file_id = a.upload("x.html", "text/html", b"<script>alert(1)</script>")
        self.assertEqual(b.request(f"/files/{file_id}")[0], 403)
        b.call("send", expect=400, chat_id=chat, kind="file", file_id=file_id)
        a.call("send", chat_id=chat, kind="file", file_id=file_id)
        with b.http.open(self.base + f"/files/{file_id}") as response:
            self.assertEqual(response.headers["Content-Type"], "application/octet-stream")
            self.assertIn("attachment", response.headers["Content-Disposition"])
        self.assertEqual(c.request(f"/files/{file_id}")[0], 403)
        code, body = b.request(f"/files/{file_id}", headers={"Range": "bytes=0-3"})
        self.assertEqual((code, body), (206, b"<scr"))

    def test_gifts(self):
        a, b, c = self.users
        gift = a.call("gift_send", kind="star", user_id=b.id, note="держи")["id"]
        watcher = a.http.open(self.base + "/api/events", timeout=10)
        watcher.readline()
        self.assertEqual(self.stars(a), 4950)
        a.call("gift_upgrade", expect=403, id=gift)
        b.call("gift_sell", expect=400, id=gift, price=10)
        b.call("gift_upgrade", id=gift)
        while b'"chat"' not in watcher.readline():  # the sender's chat must refresh
            pass
        watcher.close()
        b.call("gift_upgrade", expect=400, id=gift)
        b.call("gift_convert", expect=400, id=gift)
        b.call("gift_flag", id=gift, flag="pinned", on=True)
        b.call("gift_flag", id=gift, flag="wear", on=True)
        profile = a.call("profile", user_id=b.id)
        self.assertEqual((profile["gifts"][0]["serial"], profile["wear"]["id"]), (1, gift))
        b.call("gift_sell", id=gift, price=700)
        c.call("gift_buy", expect=400, id=gift, price=1)
        before = self.stars(b)
        c.call("gift_buy", id=gift, price=700)
        self.assertEqual((self.stars(b), self.stars(c)), (before + 700, 4300))
        self.assertIsNone(a.call("profile", user_id=b.id)["wear"])
        c.call("gift_transfer", id=gift, user_id=a.id)
        transferred = a.call("profile", user_id=a.id)["gifts"][0]
        self.assertEqual(transferred["id"], gift)
        self.assertEqual([x["action"] for x in transferred["provenance"]], ["gift", "upgrade", "sale", "transfer"])
        plain = [a.call("gift_send", kind="star", user_id=a.id)["id"] for _ in range(7)]
        for item in plain[:6]:
            a.call("gift_flag", id=item, flag="pinned", on=True)
        a.call("gift_flag", expect=400, id=plain[6], flag="pinned", on=True)
        anon = c.call("gift_send", kind="heart", user_id=b.id, anonymous=True)["id"]
        seen = {g["id"]: g for g in a.call("profile", user_id=b.id)["gifts"]}
        self.assertIsNone(seen[anon]["from"])
        a.call("gift_send", expect=400, kind="crown", user_id=b.id) if self.stars(a) < 2500 else None

    def test_bruligram_admin_freeze_wallet_and_catalog(self):
        a, b, _ = self.users
        self.assertEqual(a.call("state")["me"]["admin_role"], "owner")
        catalog = a.call("gift_catalog")
        self.assertEqual(len(catalog["gifts"]), 30)
        self.assertEqual(len(catalog["nft_offers"]), 30)
        offer = next(x for x in catalog["nft_offers"] if x["kind"] == "star")
        before_purchase = self.stars(a)
        bought = a.call("gift_purchase_nft", kind="star")
        self.assertEqual(self.stars(a), before_purchase - offer["price"])
        purchased = a.call("profile", user_id=a.id)["gifts"][0]
        self.assertEqual((purchased["model"], purchased["backdrop"], purchased["symbol"]),
                         (offer["model"], offer["backdrop"], offer["symbol"]))
        self.assertEqual(purchased["provenance"][0]["action"], "official_purchase")
        gift = a.call("gift_send", kind="star", user_id=a.id)["id"]
        before = self.stars(a)
        a.call("gift_upgrade", id=gift)
        self.assertEqual(self.stars(a), before)  # fixed-trait conversion is free
        converted = next(x for x in a.call("profile", user_id=a.id)["gifts"] if x["id"] == gift)
        self.assertEqual((converted["model"], converted["backdrop"], converted["symbol"]),
                         (offer["model"], offer["backdrop"], offer["symbol"]))
        a.call("admin_balance", user_id=b.id, amount=250, action="credit")
        self.assertEqual(self.stars(b), 5250)
        a.call("admin_verify", user_id=b.id, verified=True)
        a.call("admin_badge", user_id=b.id, badge="founder")
        profile = a.call("profile", user_id=b.id)
        self.assertTrue(profile["verified"])
        self.assertIn("founder", profile["badges"])
        a.call("admin_freeze", user_id=b.id, reason="test restriction", duration=3600)
        chat = a.call("open_private", user_id=b.id)["chat_id"]
        b.call("messages", chat_id=chat, limit=10)  # frozen users may still read
        b.call("send", expect=403, chat_id=chat, text="blocked")
        a.call("admin_unfreeze", user_id=b.id)
        b.call("send", chat_id=chat, text="restored")
        minted = a.call("admin_mint", user_id=b.id, kind="black_edition", model=0, backdrop=0, symbol=0)
        self.assertGreater(minted["serial"], 0)
        black = a.call("profile", user_id=b.id)["gifts"][0]
        self.assertEqual(black["rarity"], "Black Edition")
        self.assertEqual(black["provenance"][0]["action"], "mint")
        a.call("admin_role", user_id=b.id, role="moderator")
        self.assertEqual(a.call("admin_users", q="bobby")["users"][0]["admin_role"], "moderator")
        self.assertEqual(a.call("admin_audit")["entries"][0]["action"], "admin_role")

    def test_names_and_auction(self):
        a, b, _ = self.users
        market = a.call("names")["market"]
        fixed = next(n for n in market if not n["auction_end"] and n["price"] <= 2500)
        auction = next(n for n in market if n["auction_end"] and n["price"] <= 2000)
        a.call("name_buy", id=fixed["id"], price=fixed["price"])
        a.call("name_toggle", id=fixed["id"], on=True)
        Client(self.base).call("login", login=fixed["value"], password="password123")
        a.call("name_bid", expect=400, id=auction["id"], amount=auction["price"] - 1)
        before = self.stars(a)
        a.call("name_bid", id=auction["id"], amount=auction["price"])
        higher = auction["price"] + max(1, auction["price"] // 20)
        b.call("name_bid", id=auction["id"], amount=higher)
        self.assertEqual((self.stars(a), self.stars(b)), (before, 5000 - higher))
        with self.app.lock:
            self.app.run("UPDATE names SET auction_end=1 WHERE id=?", auction["id"])
            self.app.db.commit()
        self.assertIn(auction["value"], [n["value"] for n in b.call("names")["mine"]])
        b.call("name_mint", expect=400, value="alice")
        b.call("name_mint", value="bobby_gold")
        mine = next(n for n in b.call("names")["mine"] if n["value"] == "bobby_gold")
        b.call("name_sell", id=mine["id"], price=100, auction_hours=1)
        with self.app.lock:
            self.app.run("UPDATE names SET auction_end=1 WHERE id=?", mine["id"])
            self.app.db.commit()
        self.assertNotIn("bobby_gold", [n["value"] for n in a.call("names")["market"]])

    def test_events_stories_calls(self):
        a, b, c = self.users
        chat = a.call("open_private", user_id=b.id)["chat_id"]
        a.call("call_signal", expect=400, to=b.id, signal={"t": "offer"})
        stream = b.http.open(self.base + "/api/events", timeout=10)
        self.assertEqual(stream.readline(), b": ok\n")
        a.call("send", chat_id=chat, text="ping")
        a.call("call_signal", to=b.id, signal={"t": "offer", "sdp": {}, "call": "1"})
        kinds = set()
        while not {"chat", "call"} <= kinds:
            line = stream.readline()
            if line.startswith(b"data: "):
                kinds.add(json.loads(line[6:])["type"])
        stream.close()
        c.call("call_signal", expect=403, to=b.id, signal={"t": "end"})
        image = a.upload("s.png", "image/png", b"\x89PNG")
        a.call("story_add", file_id=image)
        self.assertEqual(len(b.call("stories")["stories"]), 1)
        self.assertEqual(c.call("stories")["stories"], [])
        self.assertEqual(c.request(f"/files/{image}")[0], 403)


if __name__ == "__main__":
    unittest.main()
