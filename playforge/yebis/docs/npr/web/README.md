# 에셋 기술 검토 웹

프로젝트 루트에서 PowerShell로 실행한다.

```powershell
python docs/npr/web/server.py --port 18765
```

별도 터미널에서 `cloudflared tunnel --url http://127.0.0.1:18765 --protocol http2`를 실행하면 임시 HTTPS 주소가 발급된다. 키 없이 바로 열리며 주소를 아는 누구나 목록·메모·이미지를 열람하고 검토 결정을 저장할 수 있다. 외부 공유가 끝나면 터널을 종료한다.

- 원본은 [카탈로그 CSV](../catalog.csv)다. 기술 검토 결정은 results/npr_web/reviews.sqlite3에 저장된다. 이 DB를 테스트 결과 정리 전에 백업한다. 같은 소스와 원본 경로를 가진 자료의 결정은 CSV 갱신 후에도 유지된다.
- 상단 결정 완료 수치는 콘텐츠 중 채택·보류·제외 상태인 건수다. 최초 제안이 보류인 자료도 처음에는 미검토다. 추천 후보 필터는 최초 우선순위 P0~P2를 기준으로 한다. 목록의 우선순위, 적용 방식과 모바일 필터는 현재 저장값 기준이다.
- CSV 내보내기는 현재 조건에 맞는 모든 페이지의 저장된 결정을 포함한다. 작성 중인 내용은 먼저 저장한다. 동시에 편집하면 뒤에 저장하는 쪽의 변경을 차단한다. 사유를 복사하고 새로고침한 뒤 변경 내용을 비교한다.
- 서버는 지정한 정적 파일·검토 API·선별한 캡처만 제공한다. 에셋 원본, 폴더 경로, DB는 웹에서 다운로드할 수 없다.
- 테스트는 `python -m unittest docs.npr.web.test_server`로 실행한다.


## AI 검토와 캡처 재생성

모바일 적합도와 작업 규모는 파일 구성과 구현 의존성을 바탕으로 한 AI 추정이다. 소·중·대는 상대 규모이며 기기 실측값이 아니다. 설명 파일과 관리 폴더의 규모는 자료 확인·분류에 한정한다. AI 의견은 저장 시 서버에서 검증하고 결정 이력에 남긴다. 최종 채택 여부는 검토자가 결정한다.

현재 171건은 Godot 실행 캡처 16건, UE 내장 이미지 갤러리 62건, JavaScript Canvas 개념 시연 89건, 관리 자료 도표 4건으로 구성된다. 웹 시연에는 설명 파일만 있는 62건이 포함된다. 시연은 적용 아이디어를 보여 주며 원본 에셋의 동작이나 성능을 입증하지 않는다. 웹 시연을 선택하면 상세 화면에서 직접 실행할 수 있다.

프로젝트 루트에서 원본 자료와 [P1 1차](../../../tests/npr/ports.gd), [2차](../../../tests/npr/next_ports.gd), [3차 장면 검사](../../../tests/npr/final_ports.gd)를 포함한 Godot 결과를 준비한 뒤 순서대로 실행한다. Python과 Pillow, Node.js, playwright-core, Chrome이 필요하다. Chrome 경로는 CHROME_PATH로 지정할 수 있다.

```powershell
python -X utf8 tests/npr/extract_previews.py
npm install --prefix results/npr_web playwright-core
node docs/npr/web/capture.cjs
python -X utf8 docs/npr/web/verify_previews.py
```

마지막 검사는 18765 포트의 서버를 실행한 상태에서 수행한다. 전체 항목의 AI 의견과 평가값, 원본 및 축소 JPEG 디코딩과 크기, 원본 해시와 중복을 검사한다. 생성 이미지와 출처 목록은 results/npr_web 아래에 보관한다.
