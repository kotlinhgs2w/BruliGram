#!/usr/bin/env python3
"""Upload legacy BruliGram media files into a private Supabase Storage bucket.

Required environment:
  SUPABASE_URL
  SUPABASE_DB_URL
  SUPABASE_SERVICE_ROLE_KEY

Usage:
  py -3 scripts/migrate_media_to_supabase.py --files-dir data/files

The private bucket 'bruligram-media' must exist before running this script.
"""
import argparse
import os
import sys
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.parse import quote
from urllib.request import Request, urlopen

import psycopg


BUCKET = "bruligram-media"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--files-dir", default="data/files")
    args = parser.parse_args()
    base_url = os.environ.get("SUPABASE_URL", "").rstrip("/")
    database_url = os.environ.get("SUPABASE_DB_URL", "").strip()
    service_key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY", "")
    if not base_url or not database_url or not service_key:
        parser.error("Set SUPABASE_URL, SUPABASE_DB_URL and SUPABASE_SERVICE_ROLE_KEY in the environment.")
    root = Path(args.files_dir).resolve()
    if not root.is_dir():
        parser.error(f"Media directory not found: {root}")

    connection = psycopg.connect(database_url)
    uploaded = 0
    skipped = 0
    try:
        with connection:
            with connection.cursor() as cursor:
                rows = cursor.execute(
                    "SELECT id,owner,name,mime,path FROM public.files ORDER BY id"
                ).fetchall()
                for file_id, owner, name, mime, stored_path in rows:
                    if stored_path.startswith("storage:"):
                        skipped += 1
                        continue
                    source = (root / stored_path).resolve()
                    if not source.is_relative_to(root) or not source.is_file():
                        raise FileNotFoundError(f"Missing or unsafe source file for files.id={file_id}: {source}")
                    object_path = f"{owner}/{stored_path}"
                    encoded = "/".join(quote(part, safe="") for part in object_path.split("/"))
                    request = Request(
                        f"{base_url}/storage/v1/object/{BUCKET}/{encoded}",
                        data=source.read_bytes(),
                        headers={
                            "apikey": service_key,
                            "Authorization": "Bearer " + service_key,
                            "Content-Type": mime or "application/octet-stream",
                            "x-upsert": "true",
                        },
                        method="POST",
                    )
                    try:
                        with urlopen(request, timeout=90) as response:
                            response.read()
                    except HTTPError as exc:
                        detail = exc.read().decode("utf-8", "replace")[:240]
                        raise RuntimeError(f"Storage upload failed for file {file_id}: {detail or exc.code}") from exc
                    except URLError as exc:
                        raise RuntimeError(f"Storage connection failed for file {file_id}: {exc}") from exc
                    cursor.execute(
                        "UPDATE public.files SET path=%s WHERE id=%s",
                        ("storage:" + object_path, file_id),
                    )
                    uploaded += 1
                    print(f"Uploaded file {file_id}: {name}")
        print(f"Finished. Uploaded: {uploaded}; already in Storage: {skipped}.")
    finally:
        connection.close()


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print(f"Media migration failed: {exc}", file=sys.stderr)
        raise
