#!/usr/bin/env python3
"""One-time, transactional copy of BruliGram SQLite rows into Supabase PostgreSQL.

Usage:
  set SUPABASE_DB_URL=postgresql://...
  py -3 scripts/migrate_sqlite_to_postgres.py --source data/orbit.db

The destination schema must already be installed with the SQL migration.
This copies database rows only; media files in the local files/ directory
still require a separate Supabase Storage migration.
"""
import argparse
import os
import sqlite3
import sys
import uuid

import psycopg


TABLES = (
    "users", "chats", "files", "members", "sessions", "messages",
    "scheduled", "hidden", "reactions", "votes", "folders", "gifts",
    "names", "stories", "story_views", "blocks", "tx", "gift_history",
    "user_badges", "admin_roles", "freezes", "audit_log",
)
IDENTITY_TABLES = {
    "users", "chats", "messages", "scheduled", "files", "folders",
    "gifts", "names", "stories", "tx", "gift_history", "audit_log",
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", default="data/orbit.db", help="Path to the old SQLite database")
    args = parser.parse_args()
    database_url = os.environ.get("SUPABASE_DB_URL", "").strip()
    if not database_url:
        parser.error("Set SUPABASE_DB_URL in the environment; do not put it in this script.")

    if not os.path.isfile(args.source):
        parser.error(f"SQLite database not found: {args.source}")

    source = sqlite3.connect(args.source)
    source.row_factory = sqlite3.Row
    target = psycopg.connect(database_url)
    try:
        with target:
            with target.cursor() as cursor:
                if not cursor.execute("SELECT to_regclass('public.users')").fetchone()[0]:
                    raise RuntimeError("Target schema is missing. Apply the BruliGram PostgreSQL migration first.")
                for table in TABLES:
                    exists = source.execute(
                        "SELECT 1 FROM sqlite_master WHERE type='table' AND name=?", (table,)
                    ).fetchone()
                    if not exists:
                        continue
                    source_columns = [r["name"] for r in source.execute(f'PRAGMA table_info("{table}")')]
                    target_columns = [r[0] for r in cursor.execute(
                        "SELECT column_name FROM information_schema.columns "
                        "WHERE table_schema='public' AND table_name=%s ORDER BY ordinal_position",
                        (table,),
                    ).fetchall()]
                    columns = [name for name in source_columns if name in target_columns]
                    if not columns:
                        continue
                    quoted = ", ".join('"' + name.replace('"', '""') + '"' for name in columns)
                    placeholders = ", ".join(["%s"] * len(columns))
                    order = " ORDER BY id" if "id" in columns else ""
                    rows = source.execute(f'SELECT {quoted} FROM "{table}"{order}').fetchall()
                    if rows:
                        statement = (
                            f'INSERT INTO public."{table}" ({quoted}) VALUES ({placeholders}) '
                            "ON CONFLICT DO NOTHING"
                        )
                        payload = []
                        for row in rows:
                            values = []
                            for name in columns:
                                value = row[name]
                                if name == "supabase_uid" and value:
                                    value = uuid.UUID(str(value))
                                values.append(value)
                            payload.append(tuple(values))
                        cursor.executemany(statement, payload)
                    print(f"{table}: copied {len(rows)} source rows")
                    if table in IDENTITY_TABLES:
                        cursor.execute(
                            "SELECT setval(pg_get_serial_sequence(%s, 'id'), "
                            "GREATEST(COALESCE((SELECT MAX(id) FROM public." + table + "), 1), 1), "
                            "EXISTS (SELECT 1 FROM public." + table + "))",
                            ("public." + table,),
                        )
        print("Database row copy completed. Local media files have NOT been uploaded.")
    finally:
        target.close()
        source.close()


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print(f"Migration failed: {exc}", file=sys.stderr)
        raise
