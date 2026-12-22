/* Spring Parameter SVG Icon Set (33 parameters x 5 candidates = 165 unique icons)
 * Exposed as window.SpringIcons for EzCloth Spring Solver & Icon Catalog modal.
 */
(() => {
  "use strict";

  const STORAGE_KEY = "ms_spring_icons_v1";

  const CANDIDATE_STYLES = [
    { id: 1, key: "wire", label: "와이어" },
    { id: 2, key: "vector", label: "벡터" },
    { id: 3, key: "mesh", label: "메쉬" },
    { id: 4, key: "gauge", label: "게이지" },
    { id: 5, key: "minimal", label: "심볼" },
  ];

  const svgWrap = (body) =>
    `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="24" height="24" fill="none" stroke="currentColor" stroke-width="1.85" stroke-linecap="round" stroke-linejoin="round">${body}</svg>`;

  const RAW_GROUPS = [
    {
      id: "standard",
      short: "Standard",
      label: "Standard Spring",
      color: "#56efda",
      items: [
        {
          key: "stiffness",
          label: "Standard Stiffness",
          candidates: [
            ["세로 코일", `<path d="M8 3h8M8 21h8M12 3v2l4 2-8 3 8 3-8 3 4 2v3"/>`],
            ["수직 장력 화살표", `<path d="M12 3v18M8 7l4-4 4 4M8 17l4 4 4-4"/><path d="M6 12h12" stroke-dasharray="2 2.5"/>`],
            ["체인 노드 링크", `<circle cx="12" cy="5" r="2.2"/><circle cx="12" cy="12" r="2.2"/><circle cx="12" cy="19" r="2.2"/><path d="M12 7.2v2.6M12 14.2v2.6"/><path d="M6.5 8.5v7M17.5 8.5v7" opacity=".45"/>`],
            ["장력 게이지", `<path d="M5 17a7 7 0 0 1 14 0"/><path d="M12 17l4-6"/><circle cx="12" cy="17" r="1.4" fill="currentColor" stroke="none"/><path d="M6 17h1.5M16.5 17H18M12 10v1.5"/>`],
            ["강체 코일 배지", `<rect x="7" y="4" width="10" height="16" rx="2.5" opacity=".4"/><path d="M9.5 8.5h5M9.5 12h5M9.5 15.5h5"/>`],
          ],
        },
        {
          key: "lateral_stiffness",
          label: "Lateral Stiffness",
          candidates: [
            ["가로 코일", `<path d="M3 8v8M21 8v8M3 12h2l2-4 3 8 3-8 3 8 2-4h3"/>`],
            ["수평 양방향 힘", `<path d="M3 12h18M7 8l-4 4 4 4M17 8l4 4-4 4"/><path d="M12 6v12" stroke-dasharray="2 2.5"/>`],
            ["가로 열 메쉬", `<circle cx="5" cy="9" r="1.8"/><circle cx="12" cy="9" r="1.8"/><circle cx="19" cy="9" r="1.8"/><circle cx="5" cy="15" r="1.8"/><circle cx="12" cy="15" r="1.8"/><circle cx="19" cy="15" r="1.8"/><path d="M6.8 9h3.4M13.8 9h3.4M6.8 15h3.4M13.8 15h3.4"/>`],
            ["너비 캘리퍼", `<path d="M4 5v14M20 5v14M4 12h16M8 9.5v5M12 8.5v7M16 9.5v5"/>`],
            ["직조 리브 심볼", `<path d="M4 7.5h16M4 12h16M4 16.5h16"/><path d="M7.5 5v14M16.5 5v14" opacity=".4"/>`],
          ],
        },
        {
          key: "shear_stiffness",
          label: "Shear Stiffness",
          candidates: [
            ["대각 X-코일", `<path d="M5 5l3 1 1 3 3 1 1 3 3 1 1 3 2 2"/><path d="M19 5L5 19" opacity=".55"/>`],
            ["전단 마름모 벡터", `<path d="M7 5h13l-3 14H4z"/><path d="M10 9l5-1M14 15l-5 1M12 9l-2 6"/>`],
            ["X-브레이스 쿼드", `<circle cx="5.5" cy="5.5" r="1.9"/><circle cx="18.5" cy="5.5" r="1.9"/><circle cx="5.5" cy="18.5" r="1.9"/><circle cx="18.5" cy="18.5" r="1.9"/><path d="M7.4 5.5h9.2M7.4 18.5h9.2M5.5 7.4v9.2M18.5 7.4v9.2M7 7l10 10M17 7L7 17"/>`],
            ["전단각 브래킷", `<path d="M5 19h14M5 19L10.5 5"/><path d="M5 13.5a5.5 5.5 0 0 1 3.6 1.4"/><path d="M12 10h6M13.5 7l-1.5 3 3 1.5"/>`],
            ["다이아몬드 크로스", `<path d="M12 3.5L20.5 12 12 20.5 3.5 12z"/><path d="M7.8 7.8l8.4 8.4M16.2 7.8l-8.4 8.4"/>`],
          ],
        },
        {
          key: "stretch_limit",
          label: "Stretch Limit",
          candidates: [
            ["상한 스토퍼 코일", `<path d="M5 3.5h14M5 20.5h14"/><path d="M12 3.5v2l3 2-6 2.8 6 2.8-6 2.8 3 2v2.6"/><path d="M7 6.5l-2-3M17 6.5l2-3" opacity=".5"/>`],
            ["벽면 충돌 화살표", `<path d="M4 4h16M4 20h16"/><path d="M12 12V6.5M9 9.5l3-3 3 3M12 12v5.5M9 14.5l3 3 3-3"/>`],
            ["캡 제한 체인", `<rect x="6" y="3.5" width="12" height="2.4" rx="1"/><rect x="6" y="18.1" width="12" height="2.4" rx="1"/><circle cx="12" cy="9.2" r="1.8"/><circle cx="12" cy="14.8" r="1.8"/><path d="M12 5.9v1.5M12 11v2M12 16.6v1.5"/>`],
            ["최대 한계 눈금자", `<path d="M8 3v18M8 3h8M8 21h8M8 7.5h4M8 12h6M8 16.5h4"/><path d="M16.5 6.5l2 2-2 2M16.5 13.5l2 2-2 2" opacity=".55"/>`],
            ["클램프 확장", `<path d="M5 5h14M5 19h14M12 5v14"/><path d="M8.5 9.5h7M8.5 14.5h7"/>`],
          ],
        },
        {
          key: "compression_limit",
          label: "Compression Limit",
          candidates: [
            ["압축 코일 범퍼", `<path d="M5 6h14M5 18h14"/><path d="M8 9.2h8l-8 2.4h8l-8 2.4h8"/><path d="M12 3v3M12 18v3"/>`],
            ["내부 차단 화살표", `<path d="M12 3v5.5M9.2 5.8L12 8.6l2.8-2.8M12 21v-5.5M9.2 18.2L12 15.4l2.8 2.8"/><path d="M4.5 10.6h15M4.5 13.4h15"/>`],
            ["밀집 3노드 가드", `<path d="M4.5 7h15M4.5 17h15"/><circle cx="7.5" cy="12" r="2"/><circle cx="12" cy="12" r="2"/><circle cx="16.5" cy="12" r="2"/><path d="M9.5 12h.5M14 12h.5"/>`],
            ["최소 압착 브래킷", `<path d="M4 8l3 4-3 4M20 8l-3 4 3 4"/><path d="M9.5 6v12M14.5 6v12"/><path d="M11 12h2"/>`],
            ["스퀴즈 스톱 배지", `<rect x="5" y="9" width="14" height="6" rx="1.8"/><path d="M12 3.5V7M10 5l2 2 2-2M12 20.5V17M10 19l2-2 2 2"/>`],
          ],
        },
        {
          key: "standard_use_substep",
          label: "Standard Use SubStep",
          candidates: [
            ["코일+시계 분할", `<circle cx="15.5" cy="15.5" r="5"/><path d="M15.5 12.8v2.7l1.8 1.2"/><path d="M4 4h7M7.5 4v2.2l2.5 1.6-5 2.4 3.5 1.8V16"/>`],
            ["다중 스텝 코일", `<path d="M4 6h5M6.5 6v2.5l2.5 2-5 2.5 2.5 2V18"/><path d="M12.5 7.5l3.5 4.5-3.5 4.5M17 7.5l3.5 4.5-3.5 4.5"/>`],
            ["서브노드 체인", `<circle cx="6.5" cy="5.5" r="1.8"/><circle cx="6.5" cy="12" r="1.8"/><circle cx="6.5" cy="18.5" r="1.8"/><path d="M6.5 7.3v2.9M6.5 13.8v2.9"/><path d="M12 8h8M12 12h6M12 16h8" stroke-dasharray="1.5 2"/>`],
            ["서브틱 스프링 바", `<path d="M4 4v16M9 4v16M4 12h16M13 8v8M16.5 9.5v5M20 8v8"/><path d="M6.5 7v10" opacity=".4"/>`],
            ["S·서브스텝 배지", `<rect x="3.5" y="3.5" width="17" height="17" rx="3.5"/><path d="M9.5 8.5c-1.8 0-2.5 1-2.5 1.9 0 2.3 5 1.5 5 3.8 0 1-.8 2-2.7 2"/><path d="M14.5 9.5l3 2.5-3 2.5"/>`],
          ],
        },
      ],
    },
    {
      id: "stretch",
      short: "Stretch",
      label: "Stretch Spring",
      color: "#5caeff",
      items: [
        {
          key: "stretch_stiffness",
          label: "Stretch Stiffness",
          candidates: [
            ["고정 핀+테더", `<circle cx="12" cy="4.8" r="2"/><path d="M12 6.8v3.2l3 2-6 3 3 2v3.5M8 20.5h8"/>`],
            ["뿌리→끝단 인장", `<path d="M5 4h14"/><circle cx="12" cy="6.2" r="1.6" fill="currentColor" stroke="none"/><path d="M12 7.8v11.5M8.5 15.8L12 19.5l3.5-3.7"/>`],
            ["팽팽한 노드 테더", `<circle cx="6" cy="6" r="2.2" fill="currentColor" fill-opacity=".35"/><circle cx="18" cy="18" r="2.2"/><path d="M7.6 7.6l8.8 8.8"/><path d="M12 5.5h6.5V12" opacity=".45" stroke-dasharray="2 2"/>`],
            ["인장력 미터", `<path d="M4 19h16M7 19v-5M12 19V8M17 19v-3"/><path d="M12 4.5l2.5 3.5h-5z" fill="currentColor" fill-opacity=".28"/>`],
            ["핀·드롭 테더", `<circle cx="12" cy="5.5" r="2.5"/><path d="M12 8v12M8.5 12h7" stroke-width="2"/>`],
          ],
        },
        {
          key: "allowed_stretch",
          label: "Allowed Stretch",
          candidates: [
            ["실선+점선 여유", `<path d="M4 12h9"/><path d="M13 12h7" stroke-dasharray="2.4 2.4"/><path d="M4 8v8M13 9v6M20 8v8"/>`],
            ["탄성 여유 화살표", `<path d="M3.5 12h11M11 8.5l3.5 3.5-3.5 3.5"/><path d="M15.5 12h5" stroke-dasharray="2 2"/><path d="M18 9l2.5 3-2.5 3"/>`],
            ["고스트 끝단 노드", `<circle cx="5.5" cy="12" r="2"/><circle cx="13" cy="12" r="2"/><circle cx="19" cy="12" r="2" stroke-dasharray="1.8 1.8"/><path d="M7.5 12h3.5M15 12h2"/>`],
            ["+Δ 허용 눈금자", `<path d="M3 16h18M3 12v4M9 13v3M15 11v5M21 12v4"/><path d="M16.5 7.5h4M18.5 5.5v4"/>`],
            ["신축 밴드 심볼", `<rect x="3.5" y="9" width="10" height="6" rx="3"/><rect x="13.5" y="9.5" width="7" height="5" rx="2.5" stroke-dasharray="2 2"/>`],
          ],
        },
        {
          key: "stretch_rigid_factor",
          label: "Stretch Rigid Factor",
          candidates: [
            ["강체 로드+잠금", `<path d="M5 19L19 5" stroke-width="2.6"/><rect x="13.5" y="13.5" width="6.5" height="5.5" rx="1.2"/><path d="M15 13.5v-1.2a1.8 1.8 0 0 1 3.5 0v1.2"/>`],
            ["직선 빔 벡터", `<path d="M4 12h16" stroke-width="2.8"/><path d="M4 7v10M20 7v10"/><path d="M9 8.5l-2 3.5 2 3.5M15 8.5l2 3.5-2 3.5" opacity=".5"/>`],
            ["고정 리지드 바", `<circle cx="5.5" cy="12" r="2.3"/><circle cx="18.5" cy="12" r="2.3"/><path d="M7.8 10.7h8.4M7.8 13.3h8.4"/>`],
            ["강체화 100% 바", `<rect x="3.5" y="7.5" width="17" height="9" rx="2"/><path d="M6.5 10.5v3M9.5 10.5v3M12.5 10.5v3M15.5 10.5v3M17.5 10.5v3" opacity=".85"/>`],
            ["잠금 빔 배지", `<path d="M12 3.5l7 3v5c0 4.2-2.8 7.5-7 9-4.2-1.5-7-4.8-7-9v-5z"/><path d="M8.5 12h7" stroke-width="2.2"/>`],
          ],
        },
        {
          key: "stretch_use_substep",
          label: "Stretch Use SubStep",
          candidates: [
            ["테더+시계 분할", `<circle cx="15.8" cy="15.8" r="4.8"/><path d="M15.8 13.2v2.6l1.8 1"/><path d="M6.5 4.2v13.5M3.8 15l2.7 2.8L9.2 15M4.2 4.2h4.6"/>`],
            ["이중 인장 스텝", `<path d="M5 4v11M3 12.5L5 15l2-2.5"/><path d="M11 7.5l3.5 4.5-3.5 4.5M15.5 7.5l3.5 4.5-3.5 4.5M20 7.5v9"/>`],
            ["테더 서브노드", `<circle cx="6.2" cy="5.2" r="1.8" fill="currentColor" fill-opacity=".35"/><circle cx="6.2" cy="18.8" r="1.8"/><path d="M6.2 7v10"/><path d="M12 7.5h8M12 12h6M12 16.5h8"/><circle cx="14" cy="12" r="1" fill="currentColor" stroke="none"/>`],
            ["테더 스텝 눈금", `<path d="M4 18V6M8.5 18v-5M13 18V9M17.5 18v-3M20.5 18V6"/><path d="M4 6l16.5 0" stroke-dasharray="2 2" opacity=".55"/>`],
            ["↑·서브스텝 배지", `<rect x="3.5" y="3.5" width="17" height="17" rx="3.5"/><path d="M8.5 16.5V7.5M6.3 9.8l2.2-2.3 2.2 2.3M14 9l3.2 3-3.2 3"/>`],
          ],
        },
      ],
    },
    {
      id: "bend",
      short: "Bend",
      label: "Bend Spring",
      color: "#ffda47",
      items: [
        {
          key: "bend_stiffness",
          label: "Bend Stiffness",
          candidates: [
            ["힌지 폴드+스프링", `<path d="M4 18L12 6l8 12"/><path d="M8.2 12.6a4.5 4.5 0 0 1 7.6 0"/><path d="M10.2 14.8l1.8-1.8 1.8 1.8" opacity=".6"/>`],
            ["굽힘 저항 화살표", `<path d="M5 17L12 7l7 10"/><path d="M6 9.5a6.5 6.5 0 0 1 12 0"/><path d="M16.5 6.5L18.5 9.8l-3.6.2"/>`],
            ["3노드 V-힌지", `<circle cx="4.8" cy="16.5" r="2"/><circle cx="12" cy="7.5" r="2.2"/><circle cx="19.2" cy="16.5" r="2"/><path d="M6.2 14.9L10.6 9.2M17.8 14.9l-4.4-5.7"/><path d="M8.4 13.8a4.2 4.2 0 0 1 7.2 0" stroke-dasharray="1.8 1.8"/>`],
            ["힌지 토크 게이지", `<path d="M4.5 18h15"/><path d="M7 18a5 5 0 0 1 10 0"/><path d="M12 18l-3.5-8.5"/><circle cx="12" cy="18" r="1.4" fill="currentColor" stroke="none"/><path d="M12 5v2.5M10 6.5h4"/>`],
            ["접힌 시트 심볼", `<path d="M4 17l4.5-10L12 13l3.5-6L20 17" stroke-width="2"/>`],
          ],
        },
        {
          key: "bend_curvature",
          label: "Bend Curvature",
          candidates: [
            ["C-스플라인 곡률", `<path d="M5 19C5 9 10 5 19 5"/><path d="M19 19l-6-6"/><circle cx="19" cy="19" r="1.2" fill="currentColor" stroke="none"/>`],
            ["곡선 흐름 벡터", `<path d="M4 16c3.5-9 11.5-9 15-1"/><path d="M16.5 14.2l2.8 1 .7-3"/><path d="M4 18.5h16" opacity=".35"/>`],
            ["4노드 곡선 리본", `<path d="M4 16Q12 4 20 16"/><circle cx="4" cy="16" r="1.7"/><circle cx="9.2" cy="10.8" r="1.7"/><circle cx="14.8" cy="10.8" r="1.7"/><circle cx="20" cy="16" r="1.7"/>`],
            ["곡률 반경 아크", `<path d="M4 18a14 14 0 0 1 14-14"/><path d="M18 18H4M18 4v14" stroke-dasharray="2 2" opacity=".5"/><path d="M11 11l3-3"/>`],
            ["초승달 커브 심볼", `<path d="M16.5 5.2a8 8 0 1 0 2.3 13 6 6 0 1 1-2.3-13z"/>`],
          ],
        },
        {
          key: "bend_flatness",
          label: "Bend Flatness",
          candidates: [
            ["파형→직선 평탄", `<path d="M3.5 9c2.5-3 4.5 3 7 0s4.5-3 7 0 2.2 1.2 3 0" opacity=".55"/><path d="M3.5 16h17" stroke-width="2.1"/>`],
            ["누름 평탄 화살표", `<path d="M7.5 4v6.5M5.2 8.2l2.3 2.3 2.3-2.3M16.5 4v6.5M14.2 8.2l2.3 2.3 2.3-2.3"/><path d="M3.5 14.5h17M5 18.5h14"/>`],
            ["노드 정렬 수평", `<circle cx="5" cy="9" r="1.5" opacity=".4"/><circle cx="12" cy="12" r="1.5" opacity=".4"/><circle cx="19" cy="8.5" r="1.5" opacity=".4"/><path d="M4 16.5h16"/><circle cx="5.5" cy="16.5" r="1.5" fill="currentColor" stroke="none"/><circle cx="12" cy="16.5" r="1.5" fill="currentColor" stroke="none"/><circle cx="18.5" cy="16.5" r="1.5" fill="currentColor" stroke="none"/>`],
            ["수평계 기포 바", `<rect x="3" y="9" width="18" height="6" rx="3"/><circle cx="12" cy="12" r="1.6" fill="currentColor" stroke="none"/><path d="M8.5 9v6M15.5 9v6"/>`],
            ["다리미 플레이트", `<path d="M4 16.5h16l-1.8-6a4 4 0 0 0-3.8-2.8H7.5L4 16.5z"/><path d="M8 7.7V5.5h6"/>`],
          ],
        },
        {
          key: "bend_max_angle_deg",
          label: "Bend Max Angle (°)",
          candidates: [
            ["각도기 부채꼴", `<path d="M4 19h16M4 19L15.5 6.5"/><path d="M10.5 19a6.5 6.5 0 0 0-2.1-4.8"/><circle cx="17.8" cy="6.2" r="1.5"/>`],
            ["회전 암 스톱", `<path d="M5 18h14M5 18l9-12"/><path d="M12.5 5l3 1.5-1.2 3.2"/><path d="M14 18a9 9 0 0 0-3.5-7.1" stroke-dasharray="2 2"/>`],
            ["3노드 꺾임 제한", `<circle cx="5.5" cy="18" r="1.9"/><circle cx="12" cy="12" r="1.9"/><circle cx="19" cy="10" r="1.9"/><path d="M6.8 16.7l3.9-3.4M13.8 11.4l3.4-.9"/><path d="M9.8 6.5l4.4 0" opacity=".55"/>`],
            ["도(°) 게이지", `<path d="M4 18h16M4 18l11-11"/><path d="M11 18a7 7 0 0 0-2-5"/><circle cx="19" cy="7.5" r="2.1"/>`],
            ["앵글 클램프", `<path d="M19 18H6L14 6"/><path d="M10.5 18a4.5 4.5 0 0 0-1.6-3.4"/><path d="M16.5 5.5v4"/>`],
          ],
        },
        {
          key: "bend_use_substep",
          label: "Bend Use SubStep",
          candidates: [
            ["힌지+시계 분할", `<circle cx="16" cy="16" r="4.6"/><path d="M16 13.5V16l1.7 1"/><path d="M3.5 15.5L8.2 7l4.2 6"/>`],
            ["굽힘 서브스텝 화살표", `<path d="M4 15.5L8.5 7l4.2 8.5"/><path d="M14 8.5l3 3.5-3 3.5M17.8 8.5l3 3.5-3 3.5"/>`],
            ["곡선 서브노드", `<path d="M4 14Q9 5 14 14"/><circle cx="4" cy="14" r="1.6"/><circle cx="9" cy="9.5" r="1.6"/><circle cx="14" cy="14" r="1.6"/><path d="M17 7v10M20 9v6" stroke-dasharray="1.8 1.8"/>`],
            ["굽힘 틱 분할 바", `<path d="M4 17l5-9 5 9"/><path d="M6.5 17h5M16.5 5v14M20 8v8M16.5 12H20"/>`],
            ["∠·서브스텝 배지", `<rect x="3.5" y="3.5" width="17" height="17" rx="3.5"/><path d="M12.5 16h-6l4.6-7"/><path d="M14.2 9.5l2.8 2.5-2.8 2.5"/>`],
          ],
        },
      ],
    },
    {
      id: "stitch",
      short: "Stitch",
      label: "Stitch Spring",
      color: "#e879f9",
      items: [
        {
          key: "stitch_stiffness",
          label: "Stitch Stiffness",
          candidates: [
            ["바늘·크로스 스티치", `<path d="M7 4v16M17 4v16"/><path d="M7 7l10 3.5M17 7L7 10.5M7 13.5l10 3.5M17 13.5L7 17"/>`],
            ["봉합 당김 화살표", `<path d="M6 4v16M18 4v16"/><path d="M8.5 9.5h7M12.8 7l2.7 2.5-2.7 2.5M15.5 14.5h-7M11.2 12l-2.7 2.5 2.7 2.5"/>`],
            ["경계 노드 봉합", `<circle cx="6.2" cy="6.5" r="1.8"/><circle cx="6.2" cy="12" r="1.8"/><circle cx="6.2" cy="17.5" r="1.8"/><circle cx="17.8" cy="6.5" r="1.8"/><circle cx="17.8" cy="12" r="1.8"/><circle cx="17.8" cy="17.5" r="1.8"/><path d="M8 6.5h8M8 12h8M8 17.5h8"/>`],
            ["지퍼 락 봉합", `<path d="M12 3v18"/><path d="M8 6h4M12 9h4M8 12h4M12 15h4M8 18h4"/>`],
            ["심 브리지 심볼", `<path d="M5 4v16M19 4v16"/><path d="M5 9c4.5-2.5 9.5 2.5 14 0M5 15c4.5-2.5 9.5 2.5 14 0"/>`],
          ],
        },
        {
          key: "allowed_stitch_distance",
          label: "Allowed Stitch Distance (m)",
          candidates: [
            ["간격 허용 눈금자", `<path d="M4.5 4.5v15M19.5 4.5v15"/><path d="M7.5 12h9" stroke-dasharray="2.2 2.2"/><path d="M9.8 9.2L7 12l2.8 2.8M14.2 9.2L17 12l-2.8 2.8"/>`],
            ["점선 봉합 간격", `<path d="M5 6v12M19 6v12"/><path d="M5 9h14M5 15h14" stroke-dasharray="2 2.5"/><path d="M12 7v10" opacity=".4"/>`],
            ["이격 경계 노드", `<circle cx="5.2" cy="8" r="1.8"/><circle cx="5.2" cy="16" r="1.8"/><circle cx="18.8" cy="8" r="1.8"/><circle cx="18.8" cy="16" r="1.8"/><path d="M5.2 9.8v4.4M18.8 9.8v4.4"/><path d="M8.2 12h7.6" stroke-dasharray="1.8 2"/>`],
            ["갭 캘리퍼 미터", `<path d="M4 5h4v14H4M20 5h-4v14h4"/><path d="M8 12h8M10.5 10.5v3M13.5 10.5v3"/>`],
            ["분리 심 허용 심볼", `<path d="M8 4v5l-2 3 2 3v5M16 4v5l2 3-2 3v5"/><path d="M9.5 12h5" stroke-dasharray="1.5 2"/>`],
          ],
        },
        {
          key: "stitch_use_substep",
          label: "Stitch Use SubStep",
          candidates: [
            ["스티치+시계 분할", `<circle cx="16" cy="16" r="4.6"/><path d="M16 13.5V16l1.7 1"/><path d="M5.5 4v15M10.5 4v15M5.5 7.5l5 3M10.5 7.5l-5 3"/>`],
            ["봉합 스텝 화살표", `<path d="M5 5v14M10 5v14M5 9h5M5 14h5"/><path d="M13.5 8.5l3 3.5-3 3.5M17.5 8.5l3 3.5-3 3.5"/>`],
            ["봉합 서브노드", `<circle cx="5" cy="7.5" r="1.6"/><circle cx="10.5" cy="7.5" r="1.6"/><circle cx="5" cy="16.5" r="1.6"/><circle cx="10.5" cy="16.5" r="1.6"/><path d="M6.6 7.5h2.3M6.6 16.5h2.3"/><path d="M15 6v12M19 8v8" stroke-dasharray="1.8 1.8"/>`],
            ["스티치 분할 눈금", `<path d="M4.5 5v14M9.5 5v14M4.5 9.5l5 5M9.5 9.5l-5 5"/><path d="M14 7h6M14 12h6M14 17h6"/>`],
            ["✕·서브스텝 배지", `<rect x="3.5" y="3.5" width="17" height="17" rx="3.5"/><path d="M6.8 9l4.4 6M11.2 9l-4.4 6"/><path d="M14.2 9.5l2.8 2.5-2.8 2.5"/>`],
          ],
        },
      ],
    },
    {
      id: "local_range",
      short: "LocalRange",
      label: "Local Range Spring",
      color: "#ffa85b",
      items: [
        {
          key: "local_range_scale",
          label: "Local Range Scale",
          candidates: [
            ["동심원 확장 링", `<circle cx="12" cy="12" r="3"/><circle cx="12" cy="12" r="6.3" stroke-dasharray="2.5 2"/><circle cx="12" cy="12" r="9.3" opacity=".55"/>`],
            ["방사형 스케일 벡터", `<circle cx="12" cy="12" r="2.2"/><path d="M12 3.5V7M10 5.5l2-2 2 2M12 20.5V17M10 18.5l2 2 2-2M3.5 12H7M5.5 10l-2 2 2 2M20.5 12H17M18.5 10l2 2-2 2"/>`],
            ["중심 앵커+오빗 노드", `<circle cx="12" cy="12" r="2.4" fill="currentColor" fill-opacity=".35"/><circle cx="12" cy="12" r="8"/><circle cx="17.8" cy="6.4" r="1.8"/><circle cx="6.2" cy="17.6" r="1.8"/>`],
            ["스케일 다이얼", `<circle cx="12" cy="12" r="8.2"/><path d="M12 12l5.2-5.2M14.8 6.8h2.4v2.4"/><path d="M12 6v1.5M6 12h1.5M12 18v-1.5" opacity=".55"/>`],
            ["헤일로 확대 심볼", `<circle cx="12" cy="12" r="4.2"/><path d="M4.5 9V4.5H9M15 4.5h4.5V9M19.5 15v4.5H15M9 19.5H4.5V15"/>`],
          ],
        },
        {
          key: "local_range_max_cm",
          label: "Local Range Max (cm)",
          candidates: [
            ["경계 원+반경선", `<circle cx="12" cy="12" r="8.8" stroke-dasharray="2.5 2"/><circle cx="12" cy="12" r="1.5" fill="currentColor" stroke="none"/><path d="M12 12h8.2M17.5 9.8l2.5 2.2-2.5 2.2"/>`],
            ["외벽 정지 화살표", `<circle cx="10" cy="12" r="7.5"/><path d="M10 12h7.2M14.8 9.6l2.4 2.4-2.4 2.4"/><path d="M20.5 6v12" stroke-width="2.1"/>`],
            ["점선 케이지 노드", `<rect x="4" y="4" width="16" height="16" rx="4" stroke-dasharray="2.8 2"/><circle cx="12" cy="12" r="2.2"/><path d="M12 12l5-5M17 7h-2.5M17 7v2.5"/>`],
            ["최대 반경 캘리퍼", `<circle cx="12" cy="10" r="6.5"/><path d="M5.5 19.5h13M5.5 17.5v4M12 18v3.5M18.5 17.5v4"/>`],
            ["캡핑 구체 배지", `<path d="M5 12a7 7 0 0 1 14 0"/><path d="M4 12h16M7 16.5h10M12 5v7"/>`],
          ],
        },
        {
          key: "local_range_stiffness",
          label: "Local Range Stiffness",
          candidates: [
            ["복원 스프링 앵커", `<circle cx="7" cy="12" r="2.6" fill="currentColor" fill-opacity=".35"/><circle cx="18.2" cy="12" r="2"/><path d="M9.6 12h1.2l1.1-3 1.6 6 1.6-6 1.1 3"/>`],
            ["중심 복귀 화살표", `<circle cx="12" cy="12" r="2.2"/><path d="M4 4l4.5 4.5M8.5 5.5v3h-3M20 4l-4.5 4.5M15.5 5.5v3h3M4 20l4.5-4.5M8.5 18.5v-3h-3M20 20l-4.5-4.5M15.5 18.5v-3h3"/>`],
            ["포즈 복원 링크", `<circle cx="6.5" cy="17.5" r="2.3" stroke-dasharray="1.8 1.5"/><circle cx="17.5" cy="6.5" r="2.3"/><path d="M8.5 15.5l7-7M12.2 8.5h3.3v3.3"/>`],
            ["센터 불스아이", `<circle cx="12" cy="12" r="8.5"/><circle cx="12" cy="12" r="4.8"/><circle cx="12" cy="12" r="1.6" fill="currentColor" stroke="none"/>`],
            ["홈 마그넷 심볼", `<path d="M7 5v7a5 5 0 0 0 10 0V5"/><path d="M5 5h4M15 5h4M12 17v3.5"/>`],
          ],
        },
        {
          key: "min_normal_dist",
          label: "Min Normal Distance (m)",
          candidates: [
            ["표면 안쪽 법선", `<path d="M4 7.5h16" stroke-width="2.1"/><path d="M12 7.5v8.8M9 13.5l3 3 3-3"/><path d="M6.5 19.2h11" stroke-dasharray="2.5 2"/>`],
            ["음(-) 방향 화살표", `<path d="M4 6.5h16"/><path d="M8 9v6M5.8 12.8L8 15l2.2-2.2M16 9v6M13.8 12.8L16 15l2.2-2.2"/><path d="M4 18.5h16" stroke-dasharray="2 2"/>`],
            ["표면 노드+안쪽 선", `<path d="M4 8.5h16"/><circle cx="6.5" cy="8.5" r="1.7" fill="currentColor" stroke="none"/><circle cx="12" cy="8.5" r="1.7" fill="currentColor" stroke="none"/><circle cx="17.5" cy="8.5" r="1.7" fill="currentColor" stroke="none"/><path d="M5.5 16.5h13" stroke-dasharray="2.5 2"/><path d="M12 10.2v5"/>`],
            ["내측 깊이 눈금", `<path d="M4 6.5h16"/><path d="M12 6.5v12M9.5 10.5h5M8.5 14.5h7M9.5 18.5h5"/>`],
            ["인너 배리어 배지", `<path d="M4 7h16"/><path d="M8 16.5h8" stroke-width="2"/><path d="M12 7v7.5"/>`],
          ],
        },
        {
          key: "max_normal_dist",
          label: "Max Normal Distance (m)",
          candidates: [
            ["표면 바깥쪽 법선", `<path d="M4 16.5h16" stroke-width="2.1"/><path d="M12 16.5V7.7M9 10.5l3-3 3 3"/><path d="M6.5 4.8h11" stroke-dasharray="2.5 2"/>`],
            ["양(+) 방향 리프트", `<path d="M4 17.5h16"/><path d="M8 15V9M5.8 11.2L8 9l2.2 2.2M16 15V9M13.8 11.2L16 9l2.2 2.2"/><path d="M4 5.5h16" stroke-dasharray="2 2"/>`],
            ["표면 노드+외측 천장", `<path d="M4 15.5h16"/><circle cx="6.5" cy="15.5" r="1.7" fill="currentColor" stroke="none"/><circle cx="12" cy="15.5" r="1.7" fill="currentColor" stroke="none"/><circle cx="17.5" cy="15.5" r="1.7" fill="currentColor" stroke="none"/><path d="M5.5 7.5h13" stroke-dasharray="2.5 2"/><path d="M12 13.8v-5"/>`],
            ["외측 높이 눈금", `<path d="M4 17.5h16"/><path d="M12 17.5v-12M9.5 13.5h5M8.5 9.5h7M9.5 5.5h5"/>`],
            ["아우터 캡 배지", `<path d="M4 17h16"/><path d="M8 7.5h8" stroke-width="2"/><path d="M12 17V9.5"/>`],
          ],
        },
        {
          key: "normal_stiffness",
          label: "Normal Stiffness",
          candidates: [
            ["표면 수직 코일", `<path d="M4 19h16" stroke-width="2"/><path d="M12 19v-2l3-1.8-6-2.8 6-2.8-6-2.8 3-1.8V4"/>`],
            ["수직 반발 화살표", `<path d="M4 15.5h16"/><path d="M12 15.5V4.5M8.8 7.8L12 4.5l3.2 3.3M12 15.5V20M9.8 18L12 20.2l2.2-2.2"/>`],
            ["법선 노드+스프링", `<path d="M4 18.5h16"/><circle cx="12" cy="6" r="2.2"/><path d="M12 8.2v2l2.5 1.5-5 2.4 5 2.4-2.5 1.5"/>`],
            ["법선력 다이얼", `<path d="M4 19h16"/><path d="M12 19V5.5M9 8.5l3-3 3 3"/><path d="M6.5 14a5.5 5.5 0 0 1 11 0" stroke-dasharray="2 2"/>`],
            ["T-스프링 심볼", `<path d="M5 19h14" stroke-width="2.2"/><path d="M12 19V6" stroke-width="2"/><path d="M8 6h8" stroke-width="2"/>`],
          ],
        },
      ],
    },
    {
      id: "solver",
      short: "Solver",
      label: "Solver · Damping · Detail",
      color: "#8ea5c0",
      items: [
        {
          key: "damping",
          label: "Damping",
          candidates: [
            ["감쇠 사인 파형", `<path d="M3 12c1.2-8 2.8-8 4 0s2.5 6 3.8 0 2.2-4 3.4 0 2 2.4 3.2 0 1.8-.9 3.6 0"/>`],
            ["대시포트 피스톤", `<path d="M4 8h9v8H4zM13 12h7M9 10v4M17 9v6"/><path d="M4 12H2" opacity=".5"/>`],
            ["감쇠 트레일 도트", `<circle cx="5.5" cy="12" r="2.5" fill="currentColor" fill-opacity=".85"/><circle cx="11.2" cy="12" r="1.9" fill="currentColor" fill-opacity=".55"/><circle cx="15.8" cy="12" r="1.3" fill="currentColor" fill-opacity=".35"/><circle cx="19.5" cy="12" r=".9" fill="currentColor" fill-opacity=".2"/>`],
            ["브레이크 패드 아크", `<circle cx="12" cy="12" r="5.5"/><path d="M4.2 8.2a9 9 0 0 0 0 7.6M19.8 8.2a9 9 0 0 1 0 7.6" stroke-width="2.2"/>`],
            ["점성 드롭 심볼", `<path d="M12 4.2c-3 4.2-6 7.5-6 10.6a6 6 0 0 0 12 0c0-3.1-3-6.4-6-10.6z"/><path d="M9.5 15.2a3 3 0 0 0 3 2.3"/>`],
          ],
        },
        {
          key: "particle_friction",
          label: "Particle Friction",
          candidates: [
            ["톱니 지면+블록", `<rect x="7" y="6.5" width="10" height="7" rx="1.4"/><path d="M3 17.5l2.5-2.5L8 17.5l2.5-2.5 2.5 2.5 2.5-2.5 2.5 2.5 2.5-2.5"/>`],
            ["마찰 스파크", `<path d="M4 17.5h16"/><circle cx="10.5" cy="13.5" r="3.5"/><path d="M14.5 15l2.2-2.5M16 16.5l3-1M13 11l1.2-3"/>`],
            ["거친 레일 볼", `<circle cx="12" cy="9.5" r="4"/><path d="M3.5 16h17"/><path d="M6 16l-1.5 3M10 16l-1.5 3M14 16l-1.5 3M18 16l-1.5 3"/>`],
            ["그립 패드 게이지", `<path d="M4 14h16M4 18h16"/><path d="M6.5 14v4M10 14v4M14 14v4M17.5 14v4"/><path d="M7 9l5-3 5 3"/>`],
            ["경사 저항 심볼", `<path d="M4 19h16L18 9L4 19z" opacity=".35"/><path d="M4 19h16"/><path d="M9.5 12l2-1.4 1.6 2.3-2 1.4z" fill="currentColor" fill-opacity=".4"/>`],
          ],
        },
        {
          key: "particle_radius",
          label: "Particle Radius (cm)",
          candidates: [
            ["반경 r 원", `<circle cx="12" cy="12" r="8"/><circle cx="12" cy="12" r="1.4" fill="currentColor" stroke="none"/><path d="M12 12l5.6-4.5"/>`],
            ["직경 확장 화살표", `<circle cx="12" cy="12" r="6"/><path d="M12 2.5v3.5M12 18v3.5M2.5 12H6M18 12h3.5"/>`],
            ["충돌 구체 노드", `<circle cx="12" cy="12" r="7.5" fill="currentColor" fill-opacity=".14"/><circle cx="12" cy="12" r="3.5"/><path d="M12 4.5a7.5 7.5 0 0 1 7.5 7.5" stroke-dasharray="2 2"/>`],
            ["구체 캘리퍼", `<circle cx="12" cy="12" r="5.5"/><path d="M4.5 5v14M19.5 5v14M4.5 5h3M16.5 5h3M4.5 19h3M16.5 19h3"/>`],
            ["동심 볼 심볼", `<circle cx="12" cy="12" r="8.2"/><circle cx="12" cy="12" r="4.8" stroke-dasharray="2 2"/><circle cx="12" cy="12" r="1.7" fill="currentColor" stroke="none"/>`],
          ],
        },
        {
          key: "world_damp_loc",
          label: "World Damping Location",
          candidates: [
            ["고스트 이동 박스", `<rect x="4" y="8" width="6.5" height="8" rx="1.2" opacity=".35" stroke-dasharray="2 1.8"/><rect x="12.5" y="8" width="7.5" height="8" rx="1.2"/><path d="M7.5 12h5"/>`],
            ["병진+제동 화살표", `<path d="M3.5 9.5h13M13.5 6.5l3 3-3 3"/><path d="M19.5 5v14" stroke-width="2"/><path d="M6 15.5h8" opacity=".45"/>`],
            ["이동 노드 잔상", `<circle cx="5.2" cy="12" r="1.2" opacity=".3"/><circle cx="9.2" cy="12" r="1.7" opacity=".55"/><circle cx="14.5" cy="12" r="2.6"/><path d="M19.5 7v10" stroke-dasharray="2 2"/>`],
            ["속도 감쇠 미터", `<path d="M3.5 17.5h17"/><path d="M4 13.5h13M4 13.5a2 2 0 0 1 0-4h9a2 2 0 0 1 0 4"/><path d="M19 9v6"/>`],
            ["슬라이드 트레일", `<path d="M4 7.5h6M4 12h9M4 16.5h5"/><rect x="15" y="7" width="5.5" height="10" rx="2"/>`],
          ],
        },
        {
          key: "world_damp_rot",
          label: "World Damping Rotation",
          candidates: [
            ["회전 아크+틱", `<path d="M19.5 12a7.5 7.5 0 1 1-2.6-5.7"/><path d="M14.5 5.2l2.8 1.2-1 2.8"/><path d="M12 4.5v2M12 17.5v2M4.5 12h2" opacity=".5"/>`],
            ["스핀·역감쇠 화살표", `<path d="M5 11.5a7 7 0 0 1 12.6-4"/><path d="M15.6 5.2l2.3 2.5-3.2.8"/><path d="M19 12.5a7 7 0 0 1-12.6 4"/><path d="M8.4 18.8L6.1 16.3l3.2-.8"/>`],
            ["오빗 노드 잔상", `<circle cx="12" cy="12" r="2" fill="currentColor" fill-opacity=".4"/><circle cx="12" cy="12" r="7.5" stroke-dasharray="2 2.2"/><circle cx="17.8" cy="7.2" r="2.2"/><circle cx="19.5" cy="12.5" r="1.2" opacity=".45"/>`],
            ["각감쇠 다이얼", `<path d="M4.5 16.5a8 8 0 0 1 15 0"/><path d="M12 16.5l4-6.2"/><path d="M7.5 10l-1.5-2M16.5 10l1.5-2"/><circle cx="12" cy="16.5" r="1.4" fill="currentColor" stroke="none"/>`],
            ["스핀 브레이크", `<circle cx="12" cy="12" r="5"/><path d="M12 3a9 9 0 0 1 9 9"/><path d="M12 21a9 9 0 0 1-9-9"/><path d="M9.5 12h5" opacity=".55"/>`],
          ],
        },
        {
          key: "radius_scale",
          label: "Collider Radius Scale",
          candidates: [
            ["캡슐+외부 확장", `<rect x="8.5" y="6.5" width="7" height="11" rx="3.5"/><rect x="5.5" y="3.5" width="13" height="17" rx="6.5" stroke-dasharray="2.4 2"/>`],
            ["캡슐 확대 화살표", `<rect x="8.5" y="5.5" width="7" height="13" rx="3.5"/><path d="M2.5 12H6M4.5 10l-2 2 2 2M21.5 12H18M19.5 10l2 2-2 2"/>`],
            ["바디+오프셋 쉘", `<rect x="9" y="6" width="6" height="12" rx="3" fill="currentColor" fill-opacity=".22"/><circle cx="12" cy="9" r="1.1" fill="currentColor" stroke="none"/><circle cx="12" cy="15" r="1.1" fill="currentColor" stroke="none"/><rect x="6" y="3.5" width="12" height="17" rx="6" opacity=".6"/>`],
            ["캡슐 캘리퍼", `<rect x="8.2" y="6" width="7.6" height="12" rx="3.8"/><path d="M4.5 4v16M19.5 4v16M4.5 12h2M17.5 12h2"/>`],
            ["듀얼 링 캡슐", `<rect x="7" y="4.5" width="10" height="15" rx="5"/><rect x="9.5" y="7" width="5" height="10" rx="2.5" opacity=".6"/>`],
          ],
        },
        {
          key: "wind_scale",
          label: "Wind Scale",
          candidates: [
            ["바람 유선 3줄", `<path d="M3 8.5h11a2.2 2.2 0 1 0-2.2-2.2"/><path d="M3 12.5h15a2.4 2.4 0 1 1-2.4 2.4"/><path d="M3 16.5h7.5"/>`],
            ["돌풍 벡터", `<path d="M3.5 9h13M13.5 6.5l3 2.5-3 2.5M5.5 14h14M16.5 11.5l3 2.5-3 2.5M3.5 18.5h7.5"/>`],
            ["휘날리는 파티클", `<circle cx="5.5" cy="7" r="1.6"/><circle cx="5.5" cy="12" r="1.6"/><circle cx="5.5" cy="17" r="1.6"/><path d="M7.1 7c4 0 5-2 10 0M7.1 12c4.5 0 6.5 2 12 0M7.1 17c3.5 0 5-1.5 9 0"/>`],
            ["풍향계 아네모미터", `<path d="M12 20V5M8 20h8"/><circle cx="7" cy="9" r="2.2"/><circle cx="17" cy="9" r="2.2"/><path d="M9.2 9h5.6M12 5v4"/>`],
            ["펄럭이는 깃발", `<path d="M5.5 20V4"/><path d="M5.5 5c3.5-1.5 6 2 10 0l2 0v8c-4 2-6.5-1.5-10 0H5.5"/>`],
          ],
        },
        {
          key: "iterations",
          label: "Iterations",
          candidates: [
            ["순환 반복 화살표", `<path d="M18.5 8.5A7.2 7.2 0 0 0 6 7.5M5.5 15.5A7.2 7.2 0 0 0 18 16.5"/><path d="M18.8 4.8v3.8H15M5.2 19.2v-3.8H9"/><circle cx="12" cy="12" r="2.2"/>`],
            ["다중 패스 스택", `<path d="M4.5 7.5h13M14.5 5l3 2.5-3 2.5M6.5 12h13M16.5 9.5l3 2.5-3 2.5M4.5 16.5h13M14.5 14l3 2.5-3 2.5"/>`],
            ["3노드 순환 루프", `<circle cx="12" cy="5.5" r="2"/><circle cx="6" cy="17" r="2"/><circle cx="18" cy="17" r="2"/><path d="M10.5 7.1L7.3 15.1M8 17h8M16.7 15.1l-3.2-8"/>`],
            ["스텝 패스 카운터", `<rect x="4" y="15" width="16" height="4" rx="1.2"/><rect x="6" y="10" width="12" height="3.5" rx="1"/><rect x="8" y="5" width="8" height="3.5" rx="1"/>`],
            ["이중 루프 심볼", `<path d="M12 4.5a7.5 7.5 0 1 1-7.5 7.5"/><path d="M12 8.5a3.5 3.5 0 1 1-3.5 3.5"/><path d="M4.5 7.8v4.2h4.2"/>`],
          ],
        },
        {
          key: "substeps",
          label: "Substeps",
          candidates: [
            ["타임라인 분할", `<path d="M3 12h18M4 6.5v11M20 6.5v11"/><path d="M8 9v6M12 8v8M16 9v6"/>`],
            ["고속 미세 스텝", `<path d="M4 7.5l4.2 4.5L4 16.5M9.5 7.5l4.2 4.5-4.2 4.5M15 7.5l4.2 4.5L15 16.5"/>`],
            ["4분할 프레임 바", `<rect x="3.5" y="7.5" width="17" height="9" rx="2"/><path d="M7.8 7.5v9M12 7.5v9M16.2 7.5v9"/>`],
            ["정밀 스톱워치", `<circle cx="12" cy="13" r="7"/><path d="M9.5 3.5h5M12 3.5V6M12 13l3.2-2.2"/><path d="M12 8.2v1.2M16.8 13h-1.2M12 17.8v-1.2M7.2 13h1.2"/>`],
            ["분할 스텝 바", `<path d="M4 6v12M8.5 8v8M13 6v12M17.5 8v8M20 6v12" stroke-width="1.9"/>`],
          ],
        },
      ],
    },
  ];

  const CATALOG = [];
  const BY_KEY = Object.create(null);

  for (const grp of RAW_GROUPS) {
    for (const item of grp.items) {
      const candidates = item.candidates.map(([name, body], idx) => {
        const style = CANDIDATE_STYLES[idx];
        return {
          index: idx + 1,
          styleKey: style.key,
          style: style.label,
          name,
          svg: svgWrap(body),
        };
      });
      const entry = {
        key: item.key,
        label: item.label,
        groupId: grp.id,
        groupShort: grp.short,
        groupLabel: grp.label,
        groupColor: grp.color,
        candidates,
      };
      CATALOG.push(entry);
      BY_KEY[entry.key] = entry;
    }
  }

  const GROUPS = RAW_GROUPS.map((g) => ({
    id: g.id,
    short: g.short,
    label: g.label,
    color: g.color,
    count: g.items.length,
  }));

  function normalizeSvgForCompare(raw) {
    return String(raw || "")
      .replace(/data-[a-z0-9-]+="[^"]*"/gi, "")
      .replace(/\s+/g, " ")
      .replace(/>\s+</g, "><")
      .trim();
  }

  function sanitizeSvg(raw) {
    if (typeof raw !== "string") return null;
    let s = raw.trim();
    if (!s) return null;
    // Extract first <svg ...>...</svg>
    const match = s.match(/<svg\b[\s\S]*?<\/svg>/i);
    if (!match) return null;
    s = match[0];
    // Strip dangerous elements and event handlers / javascript URLs
    s = s.replace(/<(script|iframe|object|embed|foreignObject|link|meta|style)\b[\s\S]*?<\/\1>/gi, "");
    s = s.replace(/<(script|iframe|object|embed|foreignObject|link|meta|style)\b[^>]*\/?>/gi, "");
    s = s.replace(/\s+on[a-z]+\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)/gi, "");
    s = s.replace(/(href|xlink:href)\s*=\s*(?:"\s*javascript:[^"]*"|'\s*javascript:[^']*')/gi, "");
    // Ensure xmlns / viewBox / dimensions exist cleanly
    const openMatch = s.match(/^<svg\b([^>]*)>/i);
    if (!openMatch) return null;
    let attrs = openMatch[1];
    if (!/\bxmlns\s*=/i.test(attrs)) attrs += ` xmlns="http://www.w3.org/2000/svg"`;
    if (!/\bviewBox\s*=/i.test(attrs)) attrs += ` viewBox="0 0 24 24"`;
    if (!/\bwidth\s*=/i.test(attrs)) attrs += ` width="24"`;
    if (!/\bheight\s*=/i.test(attrs)) attrs += ` height="24"`;
    s = `<svg${attrs}>` + s.slice(openMatch[0].length);
    return s;
  }

  let cache = null;

  function loadState() {
    if (cache) return cache;
    const base = { selected: {}, custom: {} };
    try {
      if (typeof localStorage !== "undefined") {
        const raw = localStorage.getItem(STORAGE_KEY);
        if (raw) {
          const parsed = JSON.parse(raw);
          if (parsed && typeof parsed === "object") {
            if (parsed.selected && typeof parsed.selected === "object") {
              for (const [k, v] of Object.entries(parsed.selected)) {
                const n = Math.round(Number(v));
                if (BY_KEY[k] && n >= 1 && n <= 5) base.selected[k] = n;
              }
            }
            if (parsed.custom && typeof parsed.custom === "object") {
              for (const [k, v] of Object.entries(parsed.custom)) {
                if (!BY_KEY[k]) continue;
                const clean = sanitizeSvg(v);
                if (clean) base.custom[k] = clean;
              }
            }
          }
        }
      }
    } catch {}
    cache = base;
    return cache;
  }

  function saveState() {
    try {
      if (typeof localStorage !== "undefined") {
        localStorage.setItem(STORAGE_KEY, JSON.stringify(loadState()));
      }
    } catch {}
  }

  function getState() {
    const st = loadState();
    return {
      selected: { ...st.selected },
      custom: { ...st.custom },
    };
  }

  function getSelectedIndex(key) {
    const st = loadState();
    if (st.custom[key]) return 0;
    const n = Number(st.selected[key] || 1);
    return n >= 1 && n <= 5 ? n : 1;
  }

  function getCandidateSvg(key, idx1to5) {
    const entry = BY_KEY[key];
    if (!entry) return "";
    const idx = Math.max(1, Math.min(5, Math.round(Number(idx1to5) || 1))) - 1;
    return entry.candidates[idx]?.svg || "";
  }

  function getActiveSvg(key) {
    const entry = BY_KEY[key];
    if (!entry) return "";
    const st = loadState();
    if (st.custom[key]) return st.custom[key];
    const idx = getSelectedIndex(key) - 1;
    return entry.candidates[idx]?.svg || entry.candidates[0].svg;
  }

  function setSelected(key, idx1to5) {
    const entry = BY_KEY[key];
    if (!entry) return "";
    const n = Math.max(1, Math.min(5, Math.round(Number(idx1to5) || 1)));
    const st = loadState();
    delete st.custom[key];
    st.selected[key] = n;
    saveState();
    return entry.candidates[n - 1].svg;
  }

  function setCustomSvg(key, rawSvg) {
    const entry = BY_KEY[key];
    if (!entry) return { ok: false, svg: "", error: `알 수 없는 파라미터 키: ${key}` };
    const clean = sanitizeSvg(rawSvg);
    if (!clean) return { ok: false, svg: "", error: "유효한 <svg>...</svg> 코드를 찾을 수 없습니다." };
    const norm = normalizeSvgForCompare(clean);
    const matched = entry.candidates.find((c) => normalizeSvgForCompare(c.svg) === norm);
    const st = loadState();
    if (matched) {
      delete st.custom[key];
      st.selected[key] = matched.index;
      saveState();
      return { ok: true, svg: matched.svg, matchedIndex: matched.index };
    }
    st.custom[key] = clean;
    saveState();
    return { ok: true, svg: clean, matchedIndex: 0 };
  }

  function applyStyleToAll(idx1to5) {
    const n = Math.max(1, Math.min(5, Math.round(Number(idx1to5) || 1)));
    const st = loadState();
    st.custom = {};
    st.selected = {};
    for (const entry of CATALOG) st.selected[entry.key] = n;
    saveState();
    return n;
  }

  function resetAll() {
    cache = { selected: {}, custom: {} };
    try {
      if (typeof localStorage !== "undefined") localStorage.removeItem(STORAGE_KEY);
    } catch {}
    return getState();
  }

  function exportSelectionJson() {
    const st = loadState();
    const selected = {};
    for (const entry of CATALOG) {
      selected[entry.key] = st.custom[entry.key] ? 0 : getSelectedIndex(entry.key);
    }
    const payload = { version: 1, count: CATALOG.length, selected };
    if (Object.keys(st.custom).length > 0) payload.custom = { ...st.custom };
    return JSON.stringify(payload, null, 2);
  }

  function exportSelectedSvgBundle() {
    const lines = [];
    for (const entry of CATALOG) {
      const idx = getSelectedIndex(entry.key);
      const raw = getActiveSvg(entry.key);
      const labelEsc = entry.label.replace(/"/g, "&quot;");
      const injected = raw.replace(
        /^<svg\b/i,
        `<svg data-param-key="${entry.key}" data-label="${labelEsc}" data-candidate="${idx}"`
      );
      lines.push(`<!-- ${entry.key} (${entry.label}) · #${idx === 0 ? "custom" : idx} -->\n${injected}`);
    }
    return lines.join("\n\n");
  }

  function importPayload(text, targetKey = null) {
    const raw = String(text || "").trim();
    if (!raw) return { ok: false, appliedCount: 0, error: "붙여넣은 내용이 비어 있습니다." };

    if (/<svg\b/i.test(raw)) {
      const tags = raw.match(/<svg\b[\s\S]*?<\/svg>/gi) || [];
      if (!tags.length) return { ok: false, appliedCount: 0, error: "닫는 </svg> 태그가 누락되었습니다." };
      const keyedTags = tags
        .map((t) => {
          const m = t.match(/data-param-key="([^"]+)"/i);
          return m && BY_KEY[m[1]] ? { key: m[1], svg: t } : null;
        })
        .filter(Boolean);
      if (keyedTags.length > 0) {
        let applied = 0;
        for (const item of keyedTags) {
          const res = setCustomSvg(item.key, item.svg);
          if (res.ok) applied++;
        }
        return applied > 0
          ? { ok: true, appliedCount: applied, mode: "svg-bundle" }
          : { ok: false, appliedCount: 0, error: "유효한 SVG 항목을 찾지 못했습니다." };
      }
      if (tags.length === 1 && targetKey && BY_KEY[targetKey]) {
        const res = setCustomSvg(targetKey, tags[0]);
        return res.ok
          ? { ok: true, appliedCount: 1, mode: "svg-single", targetKey, matchedIndex: res.matchedIndex }
          : { ok: false, appliedCount: 0, error: res.error };
      }
      return { ok: false, appliedCount: 0, error: "단일 SVG 붙여넣기는 적용 대상 파라미터를 먼저 선택하세요." };
    }

    let parsed;
    try {
      parsed = JSON.parse(raw);
    } catch (err) {
      return { ok: false, appliedCount: 0, error: "JSON 또는 <svg> 형식을 인식할 수 없습니다: " + err.message };
    }
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return { ok: false, appliedCount: 0, error: "JSON 최상위 객체({ ... }) 형식이 필요합니다." };
    }

    const selMap = parsed.selected && typeof parsed.selected === "object" ? parsed.selected : parsed;
    const customMap = parsed.custom && typeof parsed.custom === "object" ? parsed.custom : {};
    let applied = 0;
    const st = loadState();

    for (const [k, v] of Object.entries(selMap)) {
      if (!BY_KEY[k]) continue;
      if (typeof v === "string" && /<svg\b/i.test(v)) {
        const res = setCustomSvg(k, v);
        if (res.ok) applied++;
      } else {
        const n = Math.round(Number(v));
        if (n >= 1 && n <= 5) {
          delete st.custom[k];
          st.selected[k] = n;
          applied++;
        }
      }
    }
    for (const [k, v] of Object.entries(customMap)) {
      if (!BY_KEY[k] || typeof v !== "string") continue;
      const clean = sanitizeSvg(v);
      if (clean) {
        st.custom[k] = clean;
        applied++;
      }
    }

    if (applied === 0) {
      return { ok: false, appliedCount: 0, error: "적용 가능한 파라미터 키를 찾지 못했습니다." };
    }
    saveState();
    return { ok: true, appliedCount: applied, mode: "json" };
  }

  window.SpringIcons = {
    STORAGE_KEY,
    CANDIDATE_STYLES,
    GROUPS,
    CATALOG,
    BY_KEY,
    sanitizeSvg,
    getState,
    getSelectedIndex,
    getCandidateSvg,
    getActiveSvg,
    setSelected,
    setCustomSvg,
    applyStyleToAll,
    resetAll,
    exportSelectionJson,
    exportSelectedSvgBundle,
    importPayload,
  };
})();
