"""Small psycopg 3 adapter preserving the query interface used by server.py."""
import re


class HybridRow(dict):
    """Mapping row that also supports SQLite-style numeric indexing."""
    def __init__(self, names, values):
        super().__init__(zip(names, values))
        self._values = tuple(values)

    def __getitem__(self, key):
        if isinstance(key, int):
            return self._values[key]
        return super().__getitem__(key)

    def keys(self):
        return super().keys()


def hybrid_row(cursor):
    def make_row(values):
        description = cursor.description
        if description is None:
            return values
        names = [column.name for column in description]
        return HybridRow(names, values)
    return make_row


_ID_TABLES = {
    "users", "chats", "messages", "scheduled", "files", "folders", "gifts",
    "names", "stories", "tx", "gift_history", "audit_log",
}


class Cursor:
    def __init__(self, cursor, inserted_id=False):
        self._cursor = cursor
        self._inserted_id = inserted_id
        self._id_loaded = False
        self._lastrowid = None

    @property
    def lastrowid(self):
        if self._inserted_id and not self._id_loaded:
            row = self._cursor.fetchone()
            self._lastrowid = row["id"] if row else None
            self._id_loaded = True
        return self._lastrowid

    @property
    def rowcount(self):
        return self._cursor.rowcount

    def fetchone(self):
        return self._cursor.fetchone()

    def fetchall(self):
        return self._cursor.fetchall()


class PostgresConnection:
    """Translate the small SQLite SQL subset used by this application."""
    def __init__(self, connection):
        self.connection = connection

    def __enter__(self):
        self._transaction = self.connection.transaction()
        self._transaction.__enter__()
        return self

    def __exit__(self, exc_type, exc, tb):
        return self._transaction.__exit__(exc_type, exc, tb)

    @staticmethod
    def _translate(sql):
        statement = sql.strip()
        ignore = statement.upper().startswith("INSERT OR IGNORE INTO ")
        replace = statement.upper().startswith("INSERT OR REPLACE INTO ")
        if ignore:
            statement = re.sub(r"^INSERT OR IGNORE INTO", "INSERT INTO", statement, flags=re.I)
            statement += " ON CONFLICT DO NOTHING"
        elif replace:
            statement = re.sub(r"^INSERT OR REPLACE INTO", "INSERT INTO", statement, flags=re.I)
            if re.search(r"\bINTO\s+votes\b", statement, re.I):
                statement += (" ON CONFLICT (message_id,user_id) DO UPDATE "
                              "SET option=EXCLUDED.option")
            else:
                raise ValueError("Unsupported SQLite INSERT OR REPLACE statement")
        statement = re.sub(
            r"json_extract\(((?:[a-z_][a-z0-9_]*\.)?extra),\s*'\$\.gift_id'\)",
            r"json_extract(\1, '$.gift_id')::bigint",
            statement,
            flags=re.I,
        )
        statement = statement.replace("?", "%s")
        return statement

    def execute(self, sql, args=()):
        statement = self._translate(sql)
        insert_match = re.match(r"\s*INSERT\s+INTO\s+([a-z_]+)", statement, re.I)
        table = insert_match.group(1).lower() if insert_match else None
        inserted_id = bool(table in _ID_TABLES and " RETURNING " not in statement.upper())
        if inserted_id:
            statement += " RETURNING id"
        cursor = self.connection.cursor()
        cursor.execute(statement, tuple(args))
        return Cursor(cursor, inserted_id)

    def close(self):
        self.connection.close()
