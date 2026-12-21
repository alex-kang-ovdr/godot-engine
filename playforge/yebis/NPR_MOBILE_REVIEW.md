# 모바일 NPR 기능 확장과 예제 제작 검토

2026-12-15 · Godot-Refactoring-YEBIS에서 작성한 최초 설계안. [NPR 구현 현황](README.md)과 [포팅 결과](docs/npr/PORTING.md)를 함께 참조한다.

## 결정 제안

엔진 변경 없이 독립적인 spatial 재질로 시작한다. YEBIS는 선택적으로 최종 색보정과 글레어를 맡는다. 첫 비교는 노출 고정, 글레어·모션 블러·DOF 해제 상태로 한다. 라이브러리 코드를 복사하지 않고 기법을 자체 구현한다.

## 근거와 적용 경계

- [카툰 외곽선](https://medium.com/@3devnote/%EC%96%B8%EB%A6%AC%EC%96%BC-%EC%97%94%EC%A7%84-%EC%B9%B4%ED%88%B0%EB%A0%8C%EB%8D%94%EB%A7%81-%EC%99%B8%EA%B3%BD%EC%84%A0-%EA%B7%B8%EB%A6%AC%EA%B8%B0-4850f2417e4d) — 제목만 확인. 실루엣 비교는 자체 제안
- [CiciToon Shader Pak](https://medium.com/@3devnote/cicitoon-character-shader-pak-e0f4d7c41328) — 제목만 확인. 패키지 구성 및 사용 권한 미확인
- [CiciToon 캐릭터 분석](https://medium.com/@3devnote/cicitoon-%EC%BA%90%EB%A6%AD%ED%84%B0-%EC%85%B0%EC%9D%B4%EB%8D%94-%EB%B6%84%EC%84%9D-04669b2bd3e7) — 제목만 확인. 마스크나 셰이더 구조를 원문에 귀속하지 않음
- [Unlit 기반 Custom PBR](https://medium.com/@3devnote/unlit-material-based-custom-pbr-in-unreal-engine-0057364af9c2) — 본문 확인. 주광원, GGX, 에너지 보정, 거칠기별 큐브맵을 다룸. 다광원과 자체 그림자는 후속 과제
- [에너지 보존 분석](https://medium.com/@3devnote/%EC%96%B8%EB%A6%AC%EC%96%BC-%EC%97%90%EB%84%88%EC%A7%80-%EB%B3%B4%EC%A1%B4-shader-%EC%BD%94%EB%93%9C-%EB%B6%84%EC%84%9D-bf9779f77e91) — 제목만 확인. 아래 백색 환경 시험은 자체 제안
- [Mobile Skin](https://medium.com/@3devnote/mobile-skin-materials-in-unreal-engine-a-step-by-step-guide-dc33facc94c7) — 본문 확인. 광원 파라미터 공유, 입사각과 두께로 조회하는 피부 LUT, 간략화한 반사광과 환경광을 다룸

## 예제 제작 순서

| 장면 | 입력과 조작 | 확인할 항목 |
|---|---|---|
| 01 캐릭터 턴테이블 | [Knight](demo/assets/models/local/Knight.glb), [Mage](demo/assets/models/local/Mage.glb). 정지와 동일 애니메이션 구간, 광원 방위 0~360도, 화면 점유 높이 25/50/80% | 기본 재질 → 3단 램프 → 역외피 외곽선 → 림 순서로 한 요소씩 추가. 관절 틈, 분리된 면, 거리별 선 굵기, 드로콜 기록 |
| 02 반사광 비교 | 절차 생성 구와 [DamagedHelmet](demo/assets/models/khronos/DamagedHelmet.glb). 금속도 0/1, 거칠기 0.1/0.5/0.9 | 내장 PBR과 단일 주광원 GGX 근사 비교. 직접광만, 환경광만, 합산을 분리. 균일 백색 환경에서 직접광·톤매핑·노출 보정 제외 후 선형 출력 과증폭 확인. 예술적 림과 MatCap 제외 |
| 03 피부 클로즈업 | [hero_skin 후보](../animation_studio/hero/assets/hero_skin.glb)의 사용 조건과 피부 UV 확인 후 진행. 우선 구와 두께 경사 마스크로 검증 | Lambert → 피부 LUT → 반사광 → 환경광. 정면·측면·역광에서 경계 색 변화와 번들거림 비교. 얼굴 SDF는 별도 텍스처가 준비된 뒤 추가 |

두 캐릭터는 GLB 기준 각각 재질 1개와 애니메이션 76개를 가진다. 부위별 분리는 별도 마스크가 필요하다. 기존 [에셋 출처](demo/assets/ASSET_CREDITS.md)의 저작자와 라이선스 표기를 유지한다. 별도 프로젝트의 hero_skin은 검토 후보이며 복사하지 않았다.

## 구현과 검증

- 기본 경로는 Godot light()에서 주광원의 명암을 양자화하고 ATTENUATION으로 그림자를 반영한다. 추가 광원은 별도 정책을 정한다. 강제 정점 조명 설정에서 커스텀 조명 실행 여부를 확인한다.
- 비교 경로는 unshaded와 스크립트가 전달하는 주광원 하나로 제한한다. 엔진 그림자 수신과 다광원 처리를 전제하지 않는다. 노멀과 광원 방향은 동일 좌표계에서 계산한다.
- 외곽선은 next_pass와 앞면 컬링으로 시작한다. 정점 분할로 선이 벌어지는 부분은 확장 전용 스무딩 노멀을 검토한다. [Godot 문서](https://docs.godotengine.org/en/stable/tutorials/shaders/screen-reading_shaders.html)에 따라 모바일에서 노멀 버퍼를 요구하지 않는다.
- 피부 LUT는 선형 데이터로 읽고 YEBIS 화면 색보정 LUT와 분리한다. 피부 두께와 얼굴 그림자 경계는 독립적으로 제어한다.
- Forward Mobile과 Compatibility에서 동일 카메라와 애니메이션 시간을 재생한다. 1280×720, 준비 120프레임 후 600프레임씩 3회 측정하는 안을 제안한다. 기준 대비 프레임 시간 중앙값·p95, 드로콜, 가능 시 GPU 시간, 셰이더 오류와 기기 발열 상태를 기록한다. PC 렌더러 결과와 실기기 결과를 구분한다.
- 기존 [캡처](tests/capture_yebis_showcase.gd)와 [성능 측정](tests/benchmark_yebis_perf.gd) 스크립트의 출력 방식을 참고하고 결과는 분리한다. 마지막에 YEBIS 색보정과 글레어를 순서대로 켜 명암 단계와 외곽선이 유지되는지 확인한다.
