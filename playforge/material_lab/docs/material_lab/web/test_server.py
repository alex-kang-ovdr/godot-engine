"""Unit tests for the keyless MaterialLab catalog review HTTP server."""

from __future__ import annotations

import hashlib
import json
import sys
import tempfile
import threading
import unittest
from http.server import ThreadingHTTPServer
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import Request, urlopen

sys.path.insert(0, str(Path(__file__).resolve().parent))
import server


class MaterialLabServerTest(unittest.TestCase):
    def test_compare_only_matching_benchmarks(self):
        def write(name, **changes):
            report = dict(run_id="a" * 32, device="Android test", frames=48,
                          resolution=[960, 540], instanced=True,
                          items={str(i): {} for i in range(73)})
            report.update(changes)
            (self.image_root / name).write_text(json.dumps(report), encoding="utf-8")

        def current():
            return server.render_api.metrics(self.image_root)

        write("performance.json", device="Windows")
        write("android-optimized.json")
        write("android-baseline.json", instanced=False, run_id="b" * 32)
        self.assertEqual(current()["device"], "Windows")
        self.assertNotIn("baseline", current())
        write("android-baseline.json", instanced=False, resolution=[640, 360])
        self.assertEqual(current()["device"], "Windows")
        write("android-baseline.json", instanced=False)
        self.assertEqual(current()["device"], "Android test")
        self.assertEqual(len(current()["baseline"]), 73)

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        tmp_path = Path(self.tmp.name)
        self.db_path = tmp_path / "reviews.sqlite3"
        self.catalog_path = tmp_path / "catalog.csv"
        self.image_root = tmp_path / "results"
        previews = self.image_root / "report_web" / "previews"
        previews.mkdir(parents=True)

        self.item_id = hashlib.sha256(b"MasterShader\0Global/Materials/Character_Parent_2023").hexdigest()[:24]
        (previews / f"{self.item_id}.jpg").write_bytes(b"\xff\xd8\xff\xe0MOCKJPEG")
        (previews / f"{self.item_id}-sm.jpg").write_bytes(b"\xff\xd8\xff\xe0MOCKSM")
        self.manifest_path = previews / "manifest.json"
        self.manifest_path.write_text(json.dumps({self.item_id: {"type": "godot"}}), encoding="utf-8")

        self.catalog_path.write_text(
            "name,title,category,source,path,all_paths,ue,MiB,uasset,umap,M,MI,MF,SK,T,shading_models,custom_hlsl,engine_nodes,route,priority,yebis_npr_link,decision,verify_task,examples,godot_shot,poc_kind\n"
            "M_CharacterParent_2023,Character Parent 2023,마스터 셰이더,MasterShader,Global/Materials/Character_Parent_2023,Global/Materials/Character_Parent_2023,5.4,0.34,11,0,1,2,8,0,0,MSM_SubsurfaceProfile,No,PreSkinnedPos,애드온,P0,NPR+YEBIS,다층 셰이더,프로파일 측정,M_CharacterParent_2023,poc_01_char_parent,character\n",
            encoding="utf-8-sig",
        )

        handler = server.create_handler(
            db_path=self.db_path,
            catalog_path=self.catalog_path,
            image_root=self.image_root,
            manifest_path=self.manifest_path,
        )
        self.httpd = ThreadingHTTPServer(("127.0.0.1", 0), handler)
        self.port = self.httpd.server_address[1]
        self.thread = threading.Thread(target=self.httpd.serve_forever, daemon=True)
        self.thread.start()

    def tearDown(self):
        self.httpd.shutdown()
        self.httpd.server_close()
        self.tmp.cleanup()

    def request(self, method: str, path: str, body: dict | None = None):
        data = None if body is None else json.dumps(body).encode("utf-8")
        req = Request(f"http://127.0.0.1:{self.port}{path}", data=data, method=method)
        if data is not None:
            req.add_header("Content-Type", "application/json")
        try:
            with urlopen(req, timeout=5) as resp:
                return resp.status, resp.read()
        except HTTPError as err:
            return err.code, err.read()

    def test_gallery_pair(self):
        gallery = self.image_root / "gallery"
        gallery.mkdir()
        (gallery / "M_CharacterParent_2023.png").write_bytes(b"first")
        def item():
            return json.loads(self.request("GET", "/api/catalog")[1])["items"][0]
        self.assertFalse(item()["renders"])
        (gallery / "M_CharacterParent_2023_b.png").write_bytes(b"second")
        self.assertTrue(item()["renders"])
        for level, expected in [(45, b"first"), (83, b"second")]:
            self.assertEqual(self.request("GET", f"/api/render/{self.item_id}/{level}"), (200, expected))
        for invalid in [self.item_id + "/99", "0" * 24 + "/45", "../reviews.sqlite3", "M_CharacterParent_2023/45"]:
            self.assertEqual(self.request("GET", "/api/render/" + invalid)[0], 404)

    def test_catalog_and_save_workflow(self):
        status, raw = self.request("GET", "/api/catalog")
        self.assertEqual(status, 200)
        payload = json.loads(raw)
        self.assertEqual(len(payload["items"]), 1)
        item = payload["items"][0]
        self.assertEqual(item["id"], self.item_id)
        self.assertEqual(item["preview"], "godot")
        self.assertNotIn("path", item)
        self.assertNotIn("all_paths", item)

        # Update review
        rev = dict(item["review"])
        rev["status"] = "채택"
        rev["notes"] = "S-Map/M-Map 애드온 채택"
        status, saved_raw = self.request("PUT", f"/api/review/{self.item_id}", rev)
        self.assertEqual(status, 200)
        saved = json.loads(saved_raw)
        self.assertEqual(saved["revision"], 1)
        self.assertEqual(saved["status"], "채택")

        # Stale revision returns 409 conflict
        status, conflict_raw = self.request("PUT", f"/api/review/{self.item_id}", rev)
        self.assertEqual(status, 409)
        self.assertEqual(json.loads(conflict_raw)["error"], "revision_conflict")

    def test_validation_and_image_security(self):
        status, _ = self.request("GET", f"/api/image/{self.item_id}")
        self.assertEqual(status, 200)
        status, _ = self.request("GET", "/api/image/../../etc/passwd")
        self.assertEqual(status, 404)
        status, _ = self.request("PUT", f"/api/review/{self.item_id}", {"status": "잘못된값"})
        self.assertEqual(status, 400)


if __name__ == "__main__":
    unittest.main()
