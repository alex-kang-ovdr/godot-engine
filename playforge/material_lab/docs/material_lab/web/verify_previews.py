"""Verify every MaterialLab catalog assessment and both JPEG sizes against the live server."""

from __future__ import annotations

import hashlib
import json
from collections import Counter
from io import BytesIO
from urllib.request import Request, urlopen

from PIL import Image
from server import ALLOWED, STATE_DIR


def main() -> None:
    def get(route: str) -> bytes:
        req = Request("http://127.0.0.1:18766/api/" + route)
        with urlopen(req, timeout=10) as resp:
            return resp.read()

    items = json.loads(get("catalog"))["items"]
    manifest = json.loads((STATE_DIR / "previews" / "manifest.json").read_text(encoding="utf-8"))
    assert items and len(items) == len(manifest) == len({a["id"] for a in items})

    hashes = set()
    for item in items:
        ident = item["id"]
        assert item["ai"]["opinion"].strip(), f"Empty AI opinion: {item['name']}"
        for group in ("ai", "review"):
            for field in ("mobile", "effort"):
                assert item[group][field] in ALLOWED[field], f"Invalid {field} for {item['name']}"
        assert item["preview"] == manifest[ident]["type"], f"Preview mismatch for {item['name']}"
        for suffix, size in [("", (960, 540)), ("-sm", (160, 90))]:
            data = get("image/" + ident + suffix)
            with Image.open(BytesIO(data)) as image:
                assert image.format == "JPEG" and image.size == size, f"Bad JPEG {ident}{suffix}: {image.size}"
                image.load()
            if not suffix:
                digest = hashlib.sha256(data).hexdigest()
                assert digest == manifest[ident]["hash"] and digest not in hashes, f"Hash mismatch/dup for {item['name']}"
                hashes.add(digest)

    print(len(items), "assessments,", len(items) * 2, "JPEGs,", Counter(a["preview"] for a in items))
    print("Unique opinions:", len({a["ai"]["opinion"] for a in items}))


if __name__ == "__main__":
    main()
