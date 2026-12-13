import os
import unittest
import uuid

import psycopg

from db_postgres import PostgresConnection, hybrid_row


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
                    "WHERE m.chat_id=? AND fold(u.login)=?",
                    (chat_id, login.upper()),
                ).fetchone()
                self.assertEqual(row["id"], message_id)
                self.assertEqual(row["gift_id"], "123")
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


if __name__ == "__main__":
    unittest.main()
