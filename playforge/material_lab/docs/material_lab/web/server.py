#!/usr/bin/env python3
"""Keyless local API and review server for the PlayForge Material Lab PoC catalog."""

from __future__ import annotations

import argparse
import csv
import datetime
import hashlib
import json
import re
import sqlite3
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit

sys.path.insert(0, str(Path(__file__).resolve().parent))
import render_api
from assessment import ALLOWED_EFFORT, ALLOWED_MOBILE, assess

ROOT = Path(__file__).resolve().parents[3]
CATALOG = ROOT / "docs" / "material_lab" / "catalog.csv"
STATE_DIR = ROOT / "results" / "report_web"
DB_PATH = STATE_DIR / "reviews.sqlite3"
IMAGE_ROOT = ROOT / "results"
WEB_ROOT = Path(__file__).resolve().parent

REVIEW_FIELDS = ("status", "route", "priority", "mobile", "effort", "notes", "revision", "updated")
ALLOWED = {
    "status": {"미검토", "검토 중", "채택", "보류", "제외"},
    "route": {"샘플", "애드온", "엔진 검토", "보류", "관리 폴더"},
    "priority": {"P0", "P1", "P2", "P3", "—"},
    "mobile": set(ALLOWED_MOBILE),
    "effort": set(ALLOWED_EFFORT),
}


def connect(db_path: Path) -> sqlite3.Connection:
    db_path.parent.mkdir(parents=True, exist_ok=True)
    db = sqlite3.connect(db_path, timeout=10)
    db.row_factory = sqlite3.Row
    db.execute(
        """CREATE TABLE IF NOT EXISTS reviews (
            id TEXT PRIMARY KEY,
            status TEXT NOT NULL,
            route TEXT NOT NULL,
            priority TEXT NOT NULL,
            mobile TEXT NOT NULL,
            effort TEXT NOT NULL,
            notes TEXT NOT NULL,
            revision INTEGER NOT NULL,
            updated TEXT NOT NULL
        )"""
    )
    return db


def row_review(row: sqlite3.Row | None, item: dict[str, str]) -> dict:
    ai = item["ai"]
    review = {
        "status": "미검토",
        "route": item.get("route", ""),
        "priority": item.get("priority", ""),
        "mobile": ai["mobile"],
        "effort": ai["effort"],
        "notes": "",
        "revision": 0,
        "updated": "",
    }
    if row:
        review.update({field: row[field] for field in REVIEW_FIELDS})
        for field in ("mobile", "effort"):
            if review[field] not in ALLOWED[field]:
                review[field] = ai[field]
    return review


def read_catalog(path: Path = CATALOG, manifest_path: Path | None = None) -> list[dict]:
    m_path = manifest_path or (STATE_DIR / "previews" / "manifest.json")
    previews = json.loads(m_path.read_text(encoding="utf-8")) if m_path.exists() else {}
    with path.open("r", encoding="utf-8-sig", newline="") as stream:
        records = []
        for original in csv.DictReader(stream):
            source, item_path = original.get("source", ""), original.get("path", "")
            stable_id = original.get("id") or hashlib.sha256((source + "\0" + item_path).encode("utf-8")).hexdigest()[:24]
            records.append(
                {
                    "id": stable_id,
                    "ai": assess(original),
                    "preview": previews.get(stable_id, {}).get("type"),
                    **{k: v for k, v in original.items() if k not in {"path", "all_paths"}},
                }
            )
    return records


def create_handler(
    *,
    db_path: Path = DB_PATH,
    catalog_path: Path = CATALOG,
    image_root: Path = IMAGE_ROOT,
    read_only: bool = False,
    manifest_path: Path | None = None,
):
    resolved_image_root = image_root.resolve()

    def render_pair(item):
        if item["route"] not in {"애드온", "샘플"} or not re.fullmatch(r"[A-Za-z0-9_]+", item["name"]):
            return {}
        gallery = resolved_image_root / "gallery"
        pair = {level: (gallery / (item["name"] + suffix)).resolve()
                for level, suffix in (("45", ".png"), ("83", "_b.png"))}
        return pair if all(p.parent == gallery and p.is_file() for p in pair.values()) else {}

    live_names = {}

    class Handler(BaseHTTPRequestHandler):
        server_version = "MaterialLabReview/1.0"

        def handle(self):
            try:
                super().handle()
            except (ConnectionResetError, ConnectionAbortedError, BrokenPipeError):
                pass

        def send_bytes(self, status: int, payload: bytes, content_type: str):
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(payload)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header(
                "Content-Security-Policy",
                "default-src 'self'; img-src 'self' blob:; frame-ancestors 'none'; base-uri 'none'; object-src 'none'",
            )
            self.end_headers()
            self.wfile.write(payload)

        def send_json(self, status: int, value):
            self.send_bytes(status, json.dumps(value, ensure_ascii=False).encode("utf-8"), "application/json; charset=utf-8")

        def do_GET(self):
            path = urlsplit(self.path).path
            static = {
                "/": ("index.html", "text/html; charset=utf-8"),
                "/poc.js": ("poc.js", "text/javascript; charset=utf-8"),
                "/app.js": ("app.js", "text/javascript; charset=utf-8"),
                "/style.css": ("style.css", "text/css; charset=utf-8"),
            }
            if path in static:
                filename, content_type = static[path]
                try:
                    return self.send_bytes(200, (WEB_ROOT / filename).read_bytes(), content_type)
                except OSError:
                    return self.send_json(404, {"error": "not_found"})

            if path == "/api/metrics":
                return self.send_json(200, render_api.metrics(resolved_image_root))

            live = re.fullmatch(r"/api/live/([a-f0-9]{24})", path)
            if live:
                try:
                    if not live_names:
                        live_names.update({a["id"]: a["name"] for a in read_catalog(catalog_path, manifest_path)
                                           if a["route"] in {"애드온", "샘플"}})
                    if live[1] not in live_names:
                        return self.send_json(404, {"error": "not_found"})
                    data = render_api.frame(live_names[live[1]], urlsplit(self.path).query)
                    return self.send_bytes(200, data, "image/jpeg")
                except ValueError:
                    return self.send_json(400, {"error": "invalid_controls"})
                except OSError:
                    return self.send_json(503, {"error": "renderer_unavailable"})

            if path == "/api/catalog":
                try:
                    items = read_catalog(catalog_path, manifest_path)
                    db = connect(db_path)
                    try:
                        saved = {row["id"]: row for row in db.execute("SELECT * FROM reviews")}
                    finally:
                        db.close()
                    for item in items:
                        item["renders"] = bool(render_pair(item))
                        item["review"] = row_review(saved.get(item["id"]), item)
                        if read_only:
                            item["review"]["notes"] = ""
                    return self.send_json(200, {"items": items, "readOnly": read_only})
                except (OSError, csv.Error, sqlite3.Error, KeyError, ValueError):
                    return self.send_json(500, {"error": "catalog_unavailable"})

            match = re.fullmatch(r"/api/render/([a-f0-9]{24})/(45|83)", path)
            if match:
                try:
                    item = next(a for a in read_catalog(catalog_path, manifest_path) if a["id"] == match[1])
                    shot = render_pair(item)[match[2]]
                    return self.send_bytes(200, shot.read_bytes(), "image/png")
                except (StopIteration, KeyError, OSError, ValueError, csv.Error):
                    return self.send_json(404, {"error": "not_found"})

            if path.startswith("/api/image/"):
                name = path.removeprefix("/api/image/")
                if not re.fullmatch(r"[a-f0-9]{24}(-sm)?", name):
                    return self.send_json(404, {"error": "not_found"})
                shot = (resolved_image_root / "report_web" / "previews" / f"{name}.jpg").resolve()
                if not shot.is_relative_to(resolved_image_root) or not shot.is_file():
                    return self.send_json(404, {"error": "not_found"})
                try:
                    return self.send_bytes(200, shot.read_bytes(), "image/jpeg")
                except OSError:
                    return self.send_json(404, {"error": "not_found"})

            self.send_json(404, {"error": "not_found"})

        def do_PUT(self):
            if read_only:
                return self.send_json(403, {"error": "read_only"})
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

            item = next((a for a in read_catalog(catalog_path, manifest_path) if a["id"] == item_id), None)
            if not item:
                return self.send_json(404, {"error": "unknown_item"})
            if not item["ai"]["opinion"].strip():
                return self.send_json(422, {"error": "missing_opinion"})

            try:
                db = connect(db_path)
                try:
                    db.execute("BEGIN IMMEDIATE")
                    current = db.execute("SELECT * FROM reviews WHERE id=?", (item_id,)).fetchone()
                    current_review = row_review(current, item)
                    if data["revision"] != current_review["revision"]:
                        return self.send_json(409, {"error": "revision_conflict", "review": current_review})
                    updated = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds")
                    review = {field: data[field] for field in REVIEW_FIELDS}
                    review.update(revision=data["revision"] + 1, updated=updated)
                    db.execute(
                        """INSERT INTO reviews VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                           ON CONFLICT(id) DO UPDATE SET
                             status=excluded.status,
                             route=excluded.route,
                             priority=excluded.priority,
                             mobile=excluded.mobile,
                             effort=excluded.effort,
                             notes=excluded.notes,
                             revision=excluded.revision,
                             updated=excluded.updated""",
                        (item_id, *(review[field] for field in REVIEW_FIELDS)),
                    )
                    db.execute(
                        """CREATE TABLE IF NOT EXISTS assessment_history (
                            id TEXT NOT NULL,
                            revision INTEGER NOT NULL,
                            assessment TEXT NOT NULL,
                            PRIMARY KEY(id, revision)
                        )"""
                    )
                    db.execute(
                        "INSERT INTO assessment_history VALUES (?, ?, ?)",
                        (item_id, review["revision"], json.dumps(item["ai"], ensure_ascii=False)),
                    )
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
    parser.add_argument("--port", type=int, default=18766)
    parser.add_argument("--read-only", action="store_true")
    args = parser.parse_args()
    print("Read-only report" if args.read_only else "Anyone with the URL can view and edit MaterialLab reviews.")
    print(f"MaterialLab review server: http://127.0.0.1:{args.port}/")
    ThreadingHTTPServer(("127.0.0.1", args.port), create_handler(read_only=args.read_only)).serve_forever()


if __name__ == "__main__":
    main()
