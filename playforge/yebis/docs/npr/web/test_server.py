import csv
import importlib.util
import json
import tempfile
import threading
import unittest
from http.server import ThreadingHTTPServer
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import Request, urlopen

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("npr_server", HERE / "server.py")
server = importlib.util.module_from_spec(spec)
spec.loader.exec_module(server)


class ApiTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.base = Path(self.temp.name)
        self.db = self.base / "reviews.sqlite3"
        self.catalog = self.base / "catalog.csv"
        with self.catalog.open("w", encoding="utf-8-sig", newline="") as f:
            writer = csv.DictWriter(f, fieldnames=["priority", "route", "name", "source", "path", "alias", "decision"])
            writer.writeheader()
            writer.writerow({"priority": "P0", "route": "샘플", "name": "Owl", "source": "AssetPacks", "path": "C:/Owl", "alias": "hidden", "decision": "go"})
        self.images = self.base / "images"
        (self.images / "mobile").mkdir(parents=True)
        (self.images / "local_8_0.png").write_bytes(b"owl-png")
        self.httpd = ThreadingHTTPServer(("127.0.0.1", 0), server.create_handler(
            db_path=self.db, catalog_path=self.catalog, image_root=self.images))
        self.thread = threading.Thread(target=self.httpd.serve_forever, daemon=True)
        self.thread.start()
        self.url = f"http://127.0.0.1:{self.httpd.server_port}"

    def tearDown(self):
        self.httpd.shutdown()
        self.httpd.server_close()
        self.thread.join()
        self.temp.cleanup()

    def request(self, path, method="GET", body=None):
        headers = {}
        payload = None
        if body is not None:
            payload = json.dumps(body, ensure_ascii=False).encode()
            headers["Content-Type"] = "application/json"
        req = Request(self.url + path, data=payload, headers=headers, method=method)
        try:
            with urlopen(req) as response:
                return response.status, response.headers, response.read()
        except HTTPError as err:
            return err.code, err.headers, err.read()

    def test_keyless_shell_and_catalog(self):
        status, _, body = self.request("/")
        self.assertEqual(status, 200)
        self.assertIn("에셋 기술 검토".encode(), body)
        self.assertNotIn(b'type="password"', body)
        status, _, body = self.request("/api/catalog")
        self.assertEqual(status, 200)
        item = json.loads(body)["items"][0]
        self.assertNotIn("path", item)
        self.assertNotIn("alias", item)
        self.assertEqual(item["review"]["status"], "미검토")
        self.assertEqual(item["review"]["route"], "샘플")
        self.assertEqual(item["review"]["revision"], 0)

    def test_review_revision_and_validation(self):
        item = json.loads(self.request("/api/catalog")[2])["items"][0]
        review = item["review"]
        review.update(status="검토 중", notes="확인", updated="")
        self.assertEqual(self.request("/api/review/" + item["id"], "PUT", review)[0], 200)
        status, _, body = self.request("/api/review/" + item["id"], "PUT", review)
        self.assertEqual(status, 409)
        self.assertEqual(json.loads(body)["review"]["revision"], 1)
        invalid = dict(review, revision=1, status="완료")
        self.assertEqual(self.request("/api/review/" + item["id"], "PUT", invalid)[0], 400)

    def test_mandatory_assessment(self):
        item = json.loads(self.request("/api/catalog")[2])["items"][0]
        self.assertTrue(item["ai"]["opinion"].strip())
        review = item["review"]
        for key, invalid in (("mobile","미확인"), ("effort","미산정")):
            self.assertEqual(review[key],item["ai"][key])
            self.assertEqual(self.request("/api/review/"+item["id"],"PUT",dict(review,**{key:invalid}))[0],400)
        self.assertEqual(self.request("/api/review/missing","PUT",review)[0],404)
        self.assertEqual(self.request("/api/review/"+item["id"],"PUT",dict(review,notes="테스트"))[0],200)
        with server.connect(self.db) as db:
            self.assertEqual(json.loads(db.execute("SELECT assessment FROM assessment_history").fetchone()[0]),item["ai"])
            db.execute("UPDATE reviews SET mobile='미확인',effort='미산정'")
        db.close()
        updated=json.loads(self.request("/api/catalog")[2])["items"][0]["review"]
        self.assertEqual(updated["notes"],"테스트")
        self.assertEqual(updated["mobile"],item["ai"]["mobile"])
        self.assertEqual(updated["effort"],item["ai"]["effort"])

    def test_keyless_images_are_allowlisted(self):
        status, headers, body = self.request("/api/image/owl")
        self.assertEqual(status, 200)
        self.assertEqual(headers.get_content_type(), "image/png")
        self.assertEqual(body, b"owl-png")
        self.assertEqual(self.request("/api/image/../../catalog.csv")[0], 404)


if __name__ == "__main__":
    unittest.main()
