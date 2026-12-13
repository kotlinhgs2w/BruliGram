import os
import unittest
import uuid
import tempfile
from unittest.mock import patch

import psycopg

from db_postgres import PostgresConnection, hybrid_row
from server import App


@unittest.skipUnless(os.environ.get("TEST_POSTGRES_URL"), "PostgreSQL CI service is not configured")
class PostgresRuntimeSmokeTests(unittest.TestCase):
    def test_core_chat_message_wallet_storage_schema_queries(self):
        raw = psycopg.connect(os.environ["TEST_POSTGRES_URL"], row_factory=hybrid_row)
        db = PostgresConnection(raw)
        suffix = uuid.uuid4().hex[:12]
        login = "ci" + suffix
        user_id = chat_id = None
        try:
            with db:
                user_id = db.execute(
                    "INSERT INTO users(login,name,stars,last_seen,created) VALUES(?,?,?,?,?)",
                    (login, "CI test", 5000, 1, 1),
                ).lastrowid
                chat_id = db.execute(
                    "INSERT INTO chats(type,title,owner,created) VALUES('private','CI',?,1)",
                    (user_id,),
                ).lastrowid
                db.execute(
                    "INSERT INTO members(chat_id,user_id,role) VALUES(?,?,'owner')",
                    (chat_id, user_id),
                )
                db.execute(
                    "INSERT OR IGNORE INTO members(chat_id,user_id,role) VALUES(?,?,'owner')",
                    (chat_id, user_id),
                )
                message_id = db.execute(
                    "INSERT INTO messages(chat_id,sender,kind,text,created,extra) VALUES(?,?,'text','hello',1,?)",
                    (chat_id, user_id, '{"gift_id":123}'),
                ).lastrowid
                db.execute("INSERT OR REPLACE INTO votes VALUES(?,?,?)", (message_id, user_id, 0))
                db.execute("INSERT OR REPLACE INTO votes VALUES(?,?,?)", (message_id, user_id, 1))

                row = db.execute(
                    "SELECT m.id, json_extract(m.extra,'$.gift_id') AS gift_id "
                    "FROM messages m JOIN users u ON u.id=m.sender "
                    "WHERE m.chat_id=? AND fold(u.login)=? AND json_extract(m.extra,'$.gift_id')=?",
                    (chat_id, login.upper(), 123),
                ).fetchone()
                self.assertEqual(row["id"], message_id)
                self.assertEqual(row["gift_id"], 123)
                self.assertEqual(db.execute(
                    "SELECT option FROM votes WHERE message_id=? AND user_id=?",
                    (message_id, user_id),
                ).fetchone()["option"], 1)
        finally:
            with db:
                if chat_id is not None:
                    db.execute("DELETE FROM chats WHERE id=?", (chat_id,))
                if user_id is not None:
                    db.execute("DELETE FROM users WHERE id=?", (user_id,))
            raw.close()



    def test_application_starts_and_creates_supabase_linked_profile(self):
        auth_uid = str(uuid.uuid4())
        with psycopg.connect(os.environ["TEST_POSTGRES_URL"]) as raw:
            raw.execute("INSERT INTO auth.users(id) VALUES(%s)", (auth_uid,))
        env = {
            "SUPABASE_DB_URL": os.environ["TEST_POSTGRES_URL"],
            "SUPABASE_URL": "https://example.supabase.co",
            "SUPABASE_PUBLISHABLE_KEY": "test-publishable-key",
            "SUPABASE_SERVICE_ROLE_KEY": "test-backend-secret",
        }
        app = None
        try:
            with tempfile.TemporaryDirectory() as data_dir, patch.dict(os.environ, env):
                app = App(data_dir)
                user_id = app.transaction(
                    app.local_user_for_supabase,
                    {"id": auth_uid},
                    "ci@example.invalid",
                    "",
                    "ciuser" + uuid.uuid4().hex[:8],
                )
                self.assertIsNotNone(app.one("SELECT id FROM users WHERE id=?", user_id))
                app.transaction(app.run, "DELETE FROM chats WHERE owner=?", user_id)
                app.transaction(app.run, "DELETE FROM users WHERE id=?", user_id)
        finally:
            if app is not None:
                app.db.close()
            with psycopg.connect(os.environ["TEST_POSTGRES_URL"]) as raw:
                raw.execute("DELETE FROM auth.users WHERE id=%s", (auth_uid,))

if __name__ == "__main__":
    unittest.main()
