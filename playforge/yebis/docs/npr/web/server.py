#!/usr/bin/env python3
"""Keyless local API for the NPR catalog review UI."""

from __future__ import annotations

import argparse
import re
import csv
import hashlib
import json
import sqlite3
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
from assessment import assess

ROOT = Path(__file__).resolve().parents[3]
CATALOG = ROOT / "docs" / "npr" / "catalog.csv"
STATE_DIR = ROOT / "results" / "npr_web"
DB_PATH = STATE_DIR / "reviews.sqlite3"

REVIEW_FIELDS = ("status", "route", "priority", "mobile", "effort", "notes", "revision", "updated")
ALLOWED = {
    "status": {"미검토", "검토 중", "채택", "보류", "제외"},
    "route": {"샘플", "애드온", "엔진 검토", "보류", "설명 파일", "관리 폴더"},
    "priority": {"P0", "P1", "P2", "P3", "—"},
    "mobile": {"적합", "조건부", "부적합"},
    "effort": {"소", "중", "대"},
}
IMAGE_FILES = {
    "light": "local_7_0.png",
    "lut": "local_lut.png",
    "owl": "local_8_0.png",
    "cici": "local_9_2.png",
    "toon": "mobile/00_npr.png",
    "skin": "mobile/01_npr.png",
    "anime": "mobile/04_npr.png",
    "pbr": "mobile/03_npr.png",
    "gallery": "mobile/05_npr.png",
}
IMAGE_ROOT = ROOT / "results"
WEB_ROOT = Path(__file__).resolve().parent


def connect(db_path: Path) -> sqlite3.Connection:
    db_path.parent.mkdir(parents=True, exist_ok=True)
    db = sqlite3.connect(db_path, timeout=10)
    db.row_factory = sqlite3.Row
    db.execute("""CREATE TABLE IF NOT EXISTS reviews (
        id TEXT PRIMARY KEY, status TEXT NOT NULL, route TEXT NOT NULL, priority TEXT NOT NULL,
        mobile TEXT NOT NULL, effort TEXT NOT NULL, notes TEXT NOT NULL,
        revision INTEGER NOT NULL, updated TEXT NOT NULL)""")
    return db


def row_review(row: sqlite3.Row | None, item: dict[str, str]) -> dict:
    ai = item["ai"]
    review = {"status": "미검토", "route": item.get("route", ""), "priority": item.get("priority", ""),
              "mobile": ai["mobile"], "effort": ai["effort"], "notes": "", "revision": 0, "updated": ""}
    if row:
        review.update({field: row[field] for field in REVIEW_FIELDS})
        for field in ("mobile", "effort"):
            if review[field] not in ALLOWED[field]:
                review[field] = ai[field]
    return review


def read_catalog(path: Path = CATALOG) -> list[dict[str, str]]:
    manifest = STATE_DIR / "previews" / "manifest.json"
    previews = json.loads(manifest.read_text(encoding="utf-8")) if manifest.exists() else {}
    with path.open("r", encoding="utf-8-sig", newline="") as stream:
        records = []
        for original in csv.DictReader(stream):
            source, item_path = original.get("source", ""), original.get("path", "")
            stable_id = hashlib.sha256((source + "\0" + item_path).encode("utf-8")).hexdigest()[:24]
            records.append({"id": stable_id, "ai": assess(original), "preview": previews.get(stable_id, {}).get("type"), **{k: v for k, v in original.items() if k not in {"path", "alias"}}})
    return records


def create_handler(*, db_path: Path = DB_PATH, catalog_path: Path = CATALOG,
                   image_root: Path = IMAGE_ROOT):

    class Handler(BaseHTTPRequestHandler):
        server_version = "NPRReview/1.0"

        def handle(self):
            try:
                super().handle()
            except (ConnectionResetError, ConnectionAbortedError, BrokenPipeError):
                # Navigating away can cancel a pending thumbnail request.
                pass

        def send_bytes(self, status: int, payload: bytes, content_type: str):
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(payload)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("Content-Security-Policy", "default-src 'self'; img-src 'self' blob:; frame-ancestors 'none'; base-uri 'none'; object-src 'none'")
            self.end_headers()
            self.wfile.write(payload)

        def send_json(self, status: int, value):
            self.send_bytes(status, json.dumps(value, ensure_ascii=False).encode("utf-8"), "application/json; charset=utf-8")

        def do_GET(self):
            path = urlsplit(self.path).path
            static = {"/": ("index.html", "text/html; charset=utf-8"),
                      "/poc.js": ("poc.js", "text/javascript; charset=utf-8"),
                      "/app.js": ("app.js", "text/javascript; charset=utf-8"),
                      "/style.css": ("style.css", "text/css; charset=utf-8")}
            if path in static:
                filename, content_type = static[path]
                try:
                    return self.send_bytes(200, (WEB_ROOT / filename).read_bytes(), content_type)
                except OSError:
                    return self.send_json(404, {"error": "not_found"})
            if path == "/api/catalog":
                try:
                    items = read_catalog(catalog_path)
                    db = connect(db_path)
                    try:
                        saved = {row["id"]: row for row in db.execute("SELECT * FROM reviews")}
                    finally:
                        db.close()
                    for item in items:
                        item["review"] = row_review(saved.get(item["id"]), item)
                    return self.send_json(200, {"items": items})
                except (OSError, csv.Error, sqlite3.Error) as exc:
                    return self.send_json(500, {"error": "catalog_unavailable"})
            if path.startswith("/api/image/"):
                name = path.removeprefix("/api/image/")
                if re.fullmatch(r"[a-f0-9]{24}(-sm)?", name):
                    shot = image_root / "npr_web" / "previews" / (name + ".jpg")
                    if not shot.is_file() or not shot.resolve().is_relative_to(image_root.resolve()):
                        return self.send_json(404, {"error": "not_found"})
                    return self.send_bytes(200, shot.read_bytes(), "image/jpeg")
                relative = IMAGE_FILES.get(name)
                if relative is None:
                    return self.send_json(404, {"error": "not_found"})
                file_path = (image_root / relative).resolve()
                if not file_path.is_relative_to(image_root.resolve()) or not file_path.is_file():
                    return self.send_json(404, {"error": "not_found"})
                try:
                    return self.send_bytes(200, file_path.read_bytes(), "image/png")
                except OSError:
                    return self.send_json(404, {"error": "not_found"})
            self.send_json(404, {"error": "not_found"})

        def do_PUT(self):
            path = urlsplit(self.path).path
            if not path.startswith("/api/review/"):
                return self.send_json(404, {"error": "not_found"})
            item_id = path.removeprefix("/api/review/")
            if not item_id or "/" in item_id:
                return self.send_json(404, {"error": "not_found"})
            try:
                length = int(self.headers.get("Content-Length", "0"))
                if length <= 0 or length > 64 * 1024:
                    raise ValueError
                data = json.loads(self.rfile.read(length))
            except (ValueError, json.JSONDecodeError):
                return self.send_json(400, {"error": "invalid_json"})
            if not isinstance(data, dict) or set(data) != set(REVIEW_FIELDS):
                return self.send_json(400, {"error": "invalid_review"})
            for field, choices in ALLOWED.items():
                if not isinstance(data[field], str) or data[field] not in choices:
                    return self.send_json(400, {"error": "invalid_" + field})
            if not isinstance(data["notes"], str) or len(data["notes"]) > 10000:
                return self.send_json(400, {"error": "invalid_notes"})
            if isinstance(data["revision"], bool) or not isinstance(data["revision"], int) or data["revision"] < 0:
                return self.send_json(400, {"error": "invalid_revision"})
            if not isinstance(data["updated"], str):
                return self.send_json(400, {"error": "invalid_updated"})
            item = next((a for a in read_catalog(catalog_path) if a["id"] == item_id), None)
            if not item:
                return self.send_json(404, {"error":"unknown_item"})
            if not item["ai"]["opinion"].strip():
                return self.send_json(422, {"error":"missing_opinion"})
            import datetime
            try:
                db = connect(db_path)
                try:
                    db.execute("BEGIN IMMEDIATE")
                    current = db.execute("SELECT * FROM reviews WHERE id=?", (item_id,)).fetchone()
                    current_review = row_review(current, item)
                    if data["revision"] != current_review["revision"]:
                        db.close()
                        return self.send_json(409, {"error": "revision_conflict", "review": current_review})
                    updated = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds")
                    review = {field: data[field] for field in REVIEW_FIELDS}
                    review.update(revision=data["revision"] + 1, updated=updated)
                    db.execute("""INSERT INTO reviews VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                        ON CONFLICT(id) DO UPDATE SET status=excluded.status, route=excluded.route,
                        priority=excluded.priority, mobile=excluded.mobile, effort=excluded.effort,
                        notes=excluded.notes, revision=excluded.revision, updated=excluded.updated""",
                        (item_id, *(review[field] for field in REVIEW_FIELDS)))
                    db.execute("""CREATE TABLE IF NOT EXISTS assessment_history (
                        id TEXT NOT NULL, revision INTEGER NOT NULL, assessment TEXT NOT NULL,
                        PRIMARY KEY(id,revision))""")
                    db.execute("INSERT INTO assessment_history VALUES (?,?,?)",
                               (item_id,review["revision"],json.dumps(item["ai"],ensure_ascii=False)))
                    db.commit()
                finally:
                    db.close()
                return self.send_json(200, review)
            except sqlite3.Error:
                return self.send_json(500, {"error": "storage_error"})

        def log_message(self, *_args):
            pass

    return Handler


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=18765)
    args = parser.parse_args()
    print("Anyone with the URL can view and edit reviews.")
    print(f"NPR review server: http://127.0.0.1:{args.port}/")
    ThreadingHTTPServer(("127.0.0.1", args.port), create_handler()).serve_forever()


if __name__ == "__main__":
    main()
