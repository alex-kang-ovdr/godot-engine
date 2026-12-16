# Material Lab PoC 기술 검토 웹 카탈로그

`playforge/material_lab` 루트에서 실행합니다.

```powershell
python tools/run_gpu.py tools/live.gd --persistent --resolution 640x360
python docs/material_lab/web/server.py --port 18766
python docs/material_lab/web/server.py --port 18767 --read-only
```

각 서버는 별도 프로세스로 실행합니다. 편집용 18766은 로컬에서만 사용하고 외부 모바일 확인은 읽기 전용 18767로 연결합니다. 아래 예시는 `cloudflared`를 실행합니다.

```powershell
D:\Github\GoDotProjects-worktrees\PlayHub-Platform\artifacts\local-runtime\cloudflared\cloudflared.exe tunnel --url http://127.0.0.1:18767 --no-autoupdate --protocol http2
```

- 원본 카탈로그는 [catalog.csv](../catalog.csv)이며, 검토 결정은 `results/report_web/reviews.sqlite3`에 저장됩니다.
- Godot 4.7.2 Mobile PoC 10종 직접 실행: `..\..\Run-MaterialLab.cmd` (인자 `0`~`9`로 스테이지 지정).
- 전체 재생성 및 검증 절차:

```powershell
python tools/run_gpu.py tests/capture_godot_pocs.gd
python -X utf8 tools/scan_assets.py
node docs/material_lab/web/capture.cjs
python -m unittest discover -s docs/material_lab/web -p "test_*.py" -v
python -X utf8 docs/material_lab/web/verify_previews.py
```
