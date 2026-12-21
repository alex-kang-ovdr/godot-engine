"""Check every catalog review and both JPEG sizes on the local server."""
import hashlib
import json
from collections import Counter
from io import BytesIO
from urllib.request import Request, urlopen

from PIL import Image
from server import ALLOWED, STATE_DIR


def main():
    def get(route):
        request = Request("http://127.0.0.1:18765/api/" + route)
        with urlopen(request, timeout=10) as response:
            return response.read()

    items = json.loads(get("catalog"))["items"]
    manifest = json.loads((STATE_DIR / "previews/manifest.json").read_text())
    assert items and len(items) == len(manifest) == len({a["id"] for a in items})
    hashes = set()
    for item in items:
        ident = item["id"]
        assert item["ai"]["opinion"].strip(), ident
        for group in ("ai", "review"):
            for field in ("mobile", "effort"):
                assert item[group][field] in ALLOWED[field], ident
        assert item["preview"] == manifest[ident]["type"], ident
        for suffix, size in [("", (960, 540)), ("-sm", (160, 90))]:
            data = get("image/" + ident + suffix)
            with Image.open(BytesIO(data)) as image:
                assert image.format == "JPEG" and image.size == size, ident
                image.load()
            if not suffix:
                digest = hashlib.sha256(data).hexdigest()
                assert digest == manifest[ident]["hash"] and digest not in hashes, ident
                hashes.add(digest)
    print(len(items), "assessments,", len(items)*2, "JPEGs,", Counter(a["preview"] for a in items))
    print("Unique opinions", len({a["ai"]["opinion"] for a in items}))


if __name__ == "__main__":
    main()
