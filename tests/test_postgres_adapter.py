import unittest

from db_postgres import PostgresConnection


class PostgresSqlTranslationTests(unittest.TestCase):
    def test_sqlite_ignore_becomes_postgres_conflict_ignore(self):
        sql = PostgresConnection._translate(
            "INSERT OR IGNORE INTO members(chat_id,user_id,role) VALUES(?,?,?)"
        )
        self.assertIn("INSERT INTO members", sql)
        self.assertIn("ON CONFLICT DO NOTHING", sql)
        self.assertEqual(sql.count("%s"), 3)

    def test_vote_replace_becomes_upsert(self):
        sql = PostgresConnection._translate("INSERT OR REPLACE INTO votes VALUES(?,?,?)")
        self.assertIn("ON CONFLICT (message_id,user_id) DO UPDATE", sql)
        self.assertIn("option=EXCLUDED.option", sql)

    def test_json_extract_and_parameters_are_translated(self):
        sql = PostgresConnection._translate(
            "SELECT id FROM messages WHERE json_extract(extra,'$.gift_id')=?"
        )
        self.assertIn("json_extract(extra, '$.gift_id')::bigint=%s", sql)


if __name__ == "__main__":
    unittest.main()
