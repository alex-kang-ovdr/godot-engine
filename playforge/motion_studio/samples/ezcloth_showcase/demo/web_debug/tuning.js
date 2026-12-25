// Shared by both Godot exports. Only the adapters know the solver command format.
window.MotionTuning = (() => {
  "use strict";

  const CHARACTERS = [
    { id: "eve", label: "EVE", engine: "nm", group: "Stellar Blade · NM" },
    { id: "tachy", label: "TACHY", engine: "nm", group: "Stellar Blade · NM" },
    { id: "sparrow_rogue", label: "Sparrow · Rogue", engine: "paragon", group: "Paragon · 5종" },
    { id: "sparrow_default", label: "Sparrow · Default", engine: "paragon", group: "Paragon · 5종" },
    { id: "countess_shogun", label: "Countess · Shogun", engine: "paragon", group: "Paragon · 5종" },
    { id: "countess_default", label: "Countess · Default", engine: "paragon", group: "Paragon · 5종" },
    { id: "gideon_default", label: "Gideon · Default", engine: "paragon", group: "Paragon · 5종" },
    { id: "ten_01", label: "TEN · 01 클래식 화이트 (포니테일·원피스)", engine: "paragon", group: "TEN · 12종" },
    { id: "ten_02", label: "TEN · 02 캐주얼 런 (트윈테일·스커트)", engine: "paragon", group: "TEN · 12종" },
    { id: "ten_03", label: "TEN · 03 롱헤어 하이킥 (롱헤어·원피스)", engine: "paragon", group: "TEN · 12종" },
    { id: "ten_05", label: "TEN · 05 프로 플리츠 (포니테일·스커트)", engine: "paragon", group: "TEN · 12종" },
    { id: "ten_06", label: "TEN · 06 스포티 핫팬츠 (포니테일)", engine: "paragon", group: "TEN · 12종" },
    { id: "ten_07", label: "TEN · 07 레드 플라워 드레스 (L1)", engine: "paragon", group: "TEN · 12종" },
    { id: "ten_09", label: "TEN · 09 크리스마스 스페셜 (Xmas)", engine: "paragon", group: "TEN · 12종" },
    { id: "ten_10", label: "TEN · 10 페티트 #11 (포니테일·원피스)", engine: "paragon", group: "TEN · 12종" },
    { id: "ten_12", label: "TEN · 12 그랜드슬램 (트윈테일·원피스)", engine: "paragon", group: "TEN · 12종" },
    { id: "ten_13", label: "TEN · 13 전통 한복 (롱헤어·한복)", engine: "paragon", group: "TEN · 12종" },
    { id: "ten_14", label: "TEN · 14 NPC 코트 에이스 (헤어·스커트)", engine: "paragon", group: "TEN · 12종" },
    { id: "ten_16", label: "TEN · 16 NPC 시크 롱슬리브 (헤어)", engine: "paragon", group: "TEN · 12종" },
    { id: "toon_hayakawa", label: "Hayakawa · CiciToon (교복·헤어·스커트)", engine: "paragon", group: "Cartoon · Toon" },
    { id: "toon_ellen", label: "Ellen · Campus (교복·헤어·스커트)", engine: "paragon", group: "Cartoon · Toon" },
    { id: "toon_firefly", label: "Firefly · HSR (헤어·스커트)", engine: "paragon", group: "Cartoon · Toon" },
  ];

  const BACKGROUNDS = [
    { id: "arena", label: "아레나 (Arena)" },
    { id: "ue4_studio", label: "UE4 스튜디오" },
    { id: "dramatic_rim", label: "드라마틱 림" },
    { id: "neutral_lab", label: "뉴트럴 랩" },
    { id: "hero_select", label: "히어로 셀렉트" },
  ];

  const EZ_SLIDERS = [
    ["stiffness", "Standard Stiffness", 0.10, 1.00, 0.01, 2],
    ["lateral_stiffness", "Lateral Stiffness", 0.00, 1.00, 0.01, 2],
    ["shear_stiffness", "Shear Stiffness", 0.00, 1.00, 0.01, 2],
    ["stretch_limit", "Stretch Limit", 0.50, 2.00, 0.01, 2],
    ["compression_limit", "Compression Limit", 0.50, 1.00, 0.01, 2],
    ["stretch_stiffness", "Stretch Stiffness", 0.10, 1.00, 0.01, 2],
    ["allowed_stretch", "Allowed Stretch", 0.00, 0.50, 0.01, 2],
    ["stretch_rigid_factor", "Stretch Rigid Factor", 0.00, 1.00, 0.01, 2],
    ["bend_stiffness", "Bend Stiffness", 0.00, 1.00, 0.01, 2],
    ["bend_curvature", "Bend Curvature", 0.00, 2.00, 0.02, 2],
    ["bend_flatness", "Bend Flatness", 0.00, 1.00, 0.01, 2],
    ["bend_max_angle_deg", "Bend Max Angle (°)", 1.0, 180.0, 1.0, 0],
    ["stitch_stiffness", "Stitch Stiffness", 0.00, 1.00, 0.01, 2],
    ["allowed_stitch_distance", "Allowed Stitch Distance (m)", 0.00, 0.50, 0.005, 3],
    ["local_range_scale", "Local Range Scale", 0.20, 3.00, 0.05, 2],
    ["local_range_max_cm", "Local Range Max (cm)", -1.0, 100.0, 0.5, 1],
    ["local_range_stiffness", "Local Range Stiffness", 0.00, 1.00, 0.01, 2],
    ["collision_active", "Collision Active (≥0.5)", 0.00, 1.00, 0.05, 2],
    ["min_normal_dist", "Min Normal Distance (m)", -0.20, 0.05, 0.005, 3],
    ["max_normal_dist", "Max Normal Distance (m)", 0.00, 0.35, 0.005, 3],
    ["normal_stiffness", "Normal Stiffness", 0.00, 1.00, 0.02, 2],
    ["damping", "Damping", 0.000, 0.45, 0.001, 3],
    ["particle_friction", "Particle Friction", 0.00, 1.00, 0.01, 2],
    ["particle_radius", "Particle Radius (cm)", 0.0, 5.0, 0.1, 1],
    ["world_damp_loc", "World Damping Location", 0.00, 1.00, 0.02, 2],
    ["world_damp_rot", "World Damping Rotation", 0.00, 1.00, 0.02, 2],
    ["radius_scale", "Collider Radius Scale", 0.80, 1.20, 0.01, 2],
    ["wind_scale", "Wind Scale", 0.00, 2.50, 0.05, 2],
    ["iterations", "Iterations", 1, 6, 1, 0],
    ["substeps", "Substeps", 1, 4, 1, 0],
  ];

  const SPRING_BOOL_SPECS = [
    { key: "standard_use_substep", label: "Standard Use SubStep", def: false },
    { key: "stretch_use_substep", label: "Stretch Use SubStep", def: false },
    { key: "bend_use_substep", label: "Bend Use SubStep", def: false },
    { key: "stitch_use_substep", label: "Stitch Use SubStep", def: false },
  ];

  const BUILD_SETUP_SPECS = [
    { key: "pin_mode", label: "pinMode", type: "select", options: [
      { value: 0, label: "VertexColorAlpha (정점 알파)" },
      { value: 1, label: "BoundsTop (상단 밴드)" },
    ], def: 0 },
    { key: "fixed_vertex_alpha", label: "fixedVertexAlpha", type: "range", min: 0, max: 255, step: 1, dec: 0, def: 10 },
    { key: "top_pin_band", label: "topPinBand", type: "range", min: 0.0, max: 0.5, step: 0.01, dec: 2, def: 0.10 },
    { key: "particle_mass", label: "particleMass", type: "range", min: 0.01, max: 50.0, step: 0.01, dec: 2, def: 15.0 },
    { key: "double_sided", label: "doubleSided", type: "checkbox", def: true },
    { key: "dummy_bone_length", label: "dummyBoneLength (cm)", type: "range", min: 0.0, max: 20.0, step: 0.5, dec: 1, def: 0.0 },
    { key: "limit_angle", label: "limitAngle (°)", type: "range", min: 0.0, max: 180.0, step: 1.0, dec: 0, def: 180.0 },
    { key: "use_mesh_topology", label: "useMeshTopology", type: "checkbox", def: true },
    { key: "use_substep_collidable", label: "useSubStepCollidable", type: "checkbox", def: true },
    { key: "use_fixed_timestep", label: "useFixedTimeStep", type: "checkbox", def: true },
  ];

  const ADVANCED_SPECS = [
    { key: "slow_motion_factor", label: "slowMotionFactor", type: "range", min: 0.05, max: 2.00, step: 0.05, dec: 2, def: 1.00 },
    { key: "target_framerate", label: "targetFramerate", type: "range", min: 15, max: 240, step: 1, dec: 0, def: 60.0 },
    { key: "teleport_velocity", label: "teleportVelocity", type: "range", min: 0, max: 5000, step: 10, dec: 0, def: 1500.0 },
    { key: "reset_after_teleport", label: "resetAfterTeleport", type: "checkbox", def: true },
    { key: "use_blend_translation", label: "useBlendTranslation", type: "checkbox", def: false },
    { key: "min_translation_blend", label: "minTranslationBlend", type: "range", min: 0.0, max: 1.0, step: 0.01, dec: 2, def: 0.0 },
    { key: "max_translation_blend", label: "maxTranslationBlend", type: "range", min: 0.0, max: 1.0, step: 0.01, dec: 2, def: 1.0 },
    { key: "simulation_method", label: "simulationMethod", type: "select", options: [
      { value: 0, label: "Phase P + Project" },
      { value: 1, label: "Phase P Pure Springs" },
      { value: 2, label: "XPBD Soft" },
    ], def: 0 },
  ];

  const HAIR_PHYS_SLIDERS = [
    ["face_clearance_mm", "Face Clearance (mm)", 1.00, 8.00, 0.25, 2],
    ["tail_anti_clump", "Ponytail Anti-Clump", 0.40, 1.60, 0.05, 2],
    ["tail_anti_splay", "Ponytail Anti-Splay", 0.40, 1.60, 0.05, 2],
    ["bang_alpha_stiff", "Bang Alpha Stiffness", 0.00, 1.00, 0.02, 2],
    ["bang_bend_stiffness", "Bang Bend Stiffness", 0.20, 1.00, 0.02, 2],
    ["bang_max_bend_deg", "Bang Maximum Bend Angle (°)", 2.0, 75.0, 0.5, 1],
    ["bang_lift", "Bang Lift", 0.00, 2.00, 0.05, 2],
    ["side_wisp_scale", "Side Wisp Scale", 0.00, 1.00, 0.05, 2],
  ];

  const NORMAL_TOGGLE_BY_KEY = {
    min_normal_dist: "use_min_normal_dist",
    max_normal_dist: "use_max_normal_dist",
  };

  const SPRING_CURVE_KEYS = ["standard_curve", "stretch_curve", "bend_curve", "stitch_curve", "local_range_curve", "collision_curve"];
  const DEFAULT_SPRING_CURVE = { root_y: 1.0, mid_x: 0.5, mid_y: 1.0, tip_y: 1.0 };
  const SPRING_CURVE_PRESETS = {
    uniform: { root_y: 1.0, mid_x: 0.5, mid_y: 1.0, tip_y: 1.0 },
    decay: { root_y: 1.0, mid_x: 0.45, mid_y: 0.55, tip_y: 0.15 },
    grow: { root_y: 0.2, mid_x: 0.55, mid_y: 0.65, tip_y: 1.0 },
    crotch_off: { root_y: 0.0, mid_x: 0.42, mid_y: 0.52, tip_y: 1.0 },
  };

  const WIND_SLIDERS = [
    ["strength", "Wind Strength", 0.00, 3.00, 0.05, 2],
    ["azimuth_deg", "Wind Azimuth (°)", -180, 180, 1, 0],
    ["elevation_deg", "Wind Elevation (°)", -45, 60, 1, 0],
    ["gust", "Wind Gust Amplitude", 0.00, 1.50, 0.05, 2],
    ["freq", "Turbulence Frequency (Hz)", 0.5, 12.0, 0.1, 1],
  ];

  const WIND_PRESETS = {
    calm:   { strength: 0.00, azimuth_deg: 20, elevation_deg: 10, gust: 0.45, freq: 4.2 },
    breeze: { strength: 0.85, azimuth_deg: 35, elevation_deg: 8,  gust: 0.40, freq: 3.2 },
    gale:   { strength: 2.10, azimuth_deg: 88, elevation_deg: 5,  gust: 0.55, freq: 5.5 },
    storm:  { strength: 2.85, azimuth_deg: -60, elevation_deg: 32, gust: 1.05, freq: 8.2 },
  };

  const DEFAULT_PARAGON_ALPHA_CURVE = {
    fixed_end: 0.10,
    free_start: 0.56,
    mid_x: 0.34,
    mid_y: 0.42,
    free_floor: 0.20,
  };

  const CURVE_PRESETS = {
    root_lock:   { fixed_end: 0.32, free_start: 0.72, mid_x: 0.52, mid_y: 0.48, free_floor: 0.06 },
    free_sway:   { fixed_end: 0.04, free_start: 0.42, mid_x: 0.22, mid_y: 0.36, free_floor: 0.02 },
    strong_lock: { fixed_end: 0.55, free_start: 0.92, mid_x: 0.74, mid_y: 0.58, free_floor: 0.22 },
    linear:      { fixed_end: 0.05, free_start: 0.95, mid_x: 0.50, mid_y: 0.50, free_floor: 0.05 },
  };

  const PARAGON_CLOTH_PRESETS = {
    "Paragon Optimal": { stiffness: 0.94, stretch_stiffness: 0.98, bend_stiffness: 0.26, damping: 0.052, local_range_scale: 1.00, particle_friction: 0.42, world_damp_loc: 0.20, world_damp_rot: 0.26, gravity_scale: 1.00 },
    "Natural":   { stiffness: 0.90, stretch_stiffness: 0.95, bend_stiffness: 0.28, damping: 0.045, local_range_scale: 1.00, particle_friction: 0.40, gravity_scale: 1.00 },
    "Silky":     { stiffness: 0.72, stretch_stiffness: 0.85, bend_stiffness: 0.10, damping: 0.015, local_range_scale: 1.45, particle_friction: 0.20, gravity_scale: 1.05 },
    "Free Flow": { stiffness: 0.60, stretch_stiffness: 0.78, bend_stiffness: 0.06, damping: 0.008, local_range_scale: 1.85, particle_friction: 0.12, gravity_scale: 1.00 },
    "Stiff":     { stiffness: 0.99, stretch_stiffness: 1.00, bend_stiffness: 0.88, damping: 0.220, local_range_scale: 0.35, particle_friction: 0.70, gravity_scale: 0.55 },
    "Wind Test": { stiffness: 0.86, stretch_stiffness: 0.94, bend_stiffness: 0.20, damping: 0.040, local_range_scale: 1.45, particle_friction: 0.28, world_damp_loc: 0.16, world_damp_rot: 0.24, gravity_scale: 0.95, wind_strength: 1.80 },
    "Zero-G":    { stiffness: 0.75, stretch_stiffness: 0.88, bend_stiffness: 0.18, damping: 0.030, local_range_scale: 1.50, particle_friction: 0.20, gravity_scale: 0.00, wind_strength: 0.55 },
  };

  const PARAGON_SLIDER_KEYS = new Set(EZ_SLIDERS.map(([key]) => key));

  const SPRING_TOGGLE_KEYS = [
    "enable_standard",
    "enable_stretch",
    "enable_bend",
    "enable_stitch",
    "enable_local_range",
    "enable_collision",
  ];

  const SPRING_GROUPS = [
    { id: "standard", short: "Standard", label: "Standard Spring", toggleKey: "enable_standard", curveKey: "standard_curve", color: "#56efda", keys: ["stiffness", "lateral_stiffness", "shear_stiffness", "stretch_limit", "compression_limit"], boolKeys: ["standard_use_substep"] },
    { id: "stretch", short: "Stretch", label: "Stretch Spring", toggleKey: "enable_stretch", curveKey: "stretch_curve", color: "#5caeff", keys: ["stretch_stiffness", "allowed_stretch", "stretch_rigid_factor"], boolKeys: ["stretch_use_substep"] },
    { id: "bend", short: "Bend", label: "Bend Spring", toggleKey: "enable_bend", curveKey: "bend_curve", color: "#ffda47", keys: ["bend_stiffness", "bend_curvature", "bend_flatness", "bend_max_angle_deg"], boolKeys: ["bend_use_substep"] },
    { id: "stitch", short: "Stitch", label: "Stitch Spring", toggleKey: "enable_stitch", curveKey: "stitch_curve", color: "#e879f9", keys: ["stitch_stiffness", "allowed_stitch_distance"], boolKeys: ["stitch_use_substep"] },
    { id: "local_range", short: "LocalRange", label: "Local Range Spring", toggleKey: "enable_local_range", curveKey: "local_range_curve", color: "#ffa85b", keys: ["local_range_scale", "local_range_max_cm", "local_range_stiffness", "min_normal_dist", "max_normal_dist", "normal_stiffness"], boolKeys: [] },
    { id: "collision", short: "Collision", label: "Collision Mask · Contact", toggleKey: "enable_collision", curveKey: "collision_curve", color: "#38bdf8", keys: ["collision_active", "particle_radius", "particle_friction", "radius_scale"], boolKeys: [] },
    { id: "solver", short: "Solver", label: "Solver · Damping · Detail", toggleKey: null, curveKey: null, color: "#8ea5c0", keys: ["damping", "world_damp_loc", "world_damp_rot", "wind_scale", "iterations", "substeps"], boolKeys: [] },
  ];

  const SPRING_PROP_KEYS = SPRING_GROUPS.filter((g) => Boolean(g.curveKey)).flatMap((g) => g.keys);

  const SPRING_GROUP_TOOLTIPS = {
    standard: "기본 구조 스프링 — 인접 파티클 간 거리·전단·신축/압축 한계를 유지하는 핵심 스프링입니다. OFF 시 구조 복원력이 해제됩니다.",
    stretch: "신축·테더 스프링 — 고정 뿌리에서 끝단까지의 최대 늘어남과 강체화 비율을 제어합니다. OFF 시 길이 보정이 비활성화됩니다.",
    bend: "굽힘 스프링 — 4-파티클 힌지의 각도 변화·곡률·평탄화·최대 꺾임 각도를 억제합니다. OFF 시 자유롭게 접힙니다.",
    stitch: "스티치(봉합) 스프링 — btCloth::Spring::SolveStitch 기반 별도 스프링입니다. 패널 경계·심(seam) 간 벌어짐을 방지합니다. OFF 시 봉합 보정이 해제됩니다.",
    local_range: "로컬 범위 스프링 — 원래 애니메이션 포즈 주변의 최대 이동 반경(scale/cm)과 법선 방향 이탈을 제한합니다. OFF 시 완전히 자유롭게 흔들립니다.",
    collision: "충돌 활성 그래프 및 접촉 설정 — 그래프로 구간별 충돌 처리 활성 파티클(≥0.5 활성, <0.5 비활성)을 지정해 가랑이·뿌리 끼임 떨림을 제거합니다.",
    solver: "솔버 공통 설정 — 감쇠, 관성 감쇠, 바람 영향 및 반복 계산 횟수를 제어합니다.",
  };

  const TOOLBAR_TOOLTIPS = {
    bone_mapping: "본 매핑 모드 — 시뮬레이션 결과를 스켈레톤 본으로 역변환해 스키닝 메시를 구동합니다.",
    debug_sim_mesh: "심 메시 표시 — 실제 물리가 계산되는 시뮬레이션 메시와 알파 히트맵을 표시합니다.",
    debug_bones: "본 보기 — 클로스/헤어 체인에 연결된 물리 본 축과 마디를 표시합니다.",
    debug_skeleton: "캐릭터 스켈레톤 — 캐릭터의 기본 신체 뼈대(스켈레톤 계층)를 와이어로 표시합니다.",
    debug_colliders: "충돌체 표시 — 머리·몸통·팔·다리·바닥을 솔리드 3D 충돌체로 표시하고, 충돌 활성(시안)·충돌 중(빨강+링)·비활성(회색) 파티클 상태를 구분합니다.",
    gravity_scale: "전체 중력 배율(0~2). 0이면 무중력, 1이면 기본 중력(-9.81 m/s²), 2면 두 배로 무겁게 처집니다.",
    character_count: "화면에 동시 배치할 캐릭터 수를 -5/-3/-1/+1/+3/+5 단위로 증감합니다. 최소 1명 이상 항상 유지되며 음수로 내려가지 않습니다 (최대 30명).",
  };

  const PRESET_TOOLTIPS = {
    "Paragon Optimal": "파라곤 5종 스트레스 테스트(회전·점프·강풍 2.5) 검증 최적 프리셋 — 적정 강성·감쇠·관성 감쇠로 과신장과 폭발을 억제합니다.",
    Natural: "자연스러운 기본 천/헤어 감각 — 적당한 탄성과 감쇠로 일상 동작에 최적화됩니다.",
    Silky: "부드럽고 매끄러운 실크 — 낮은 굽힘·감쇠와 넓은 이동 범위로 유려하게 흐릅니다.",
    "Free Flow": "자유로운 찰랑임 — 제약과 감쇠를 최소화해 바람과 회전에 크게 반응합니다.",
    Stiff: "뻣뻣한 가죽/갑옷 — 높은 강성과 감쇠, 좁은 이동 범위로 형태를 단단히 유지합니다.",
    "Wind Test": "강풍 테스트 — 바람 세기를 높여 휘날림과 충돌 안정성을 즉시 확인합니다 (회전 관성 보정 반영).",
    "Zero-G": "무중력 부유 — 중력을 0으로 끄고 약한 바람으로 우주/수중 느낌을 확인합니다.",
  };

  const PROPERTY_TOOLTIPS = {
    // Standard Spring
    stiffness: "세로(체인) 방향 인접 파티클의 거리 유지 강성(0.1~1.0). 높일수록 탄력이 강하고 팽팽해지며, 낮출수록 부드럽게 처집니다.",
    lateral_stiffness: "가로(옆 열) 파티클 간 연결 강성(0~1). 높이면 천·머리카락 폭이 일정하게 유지되고, 낮추면 가닥이 자유롭게 벌어집니다.",
    shear_stiffness: "대각선(전단) 링크 강성(0~1). 높이면 사선으로 찌그러지는 변형을 막고, 낮추면 바이어스 방향 주름이 쉽게 잡힙니다.",
    stretch_limit: "Standard 스프링의 최대 신장 보정 배율(0.5~2.0, 기본 1.0). 큰 외력에서 늘어나는 정도를 조절합니다.",
    compression_limit: "Standard 스프링의 최소 압축 보정 배율(0.5~1.0, 기본 1.0). 낮출수록 안쪽으로 접히는 주름을 더 허용합니다.",
    standard_use_substep: "Standard 스프링 제약을 서브스텝마다 반복 적용해 고속 동작에서의 늘어남과 떨림을 줄입니다.",
    // Stretch Spring
    stretch_stiffness: "고정 뿌리~끝단 테더(Stretch) 보정 강성(0.1~1.0). 높일수록 원래 길이를 단단히 지킵니다.",
    allowed_stretch: "보정 없이 허용하는 추가 늘어남 비율(0~0.5). 값이 클수록 빠른 동작 시 천이 자연스럽게 더 늘어납니다.",
    stretch_rigid_factor: "Stretch 스프링을 강체처럼 단단하게 만드는 블렌드 계수(0~1). 높일수록 테더 강성이 1.0에 가깝게 고정됩니다.",
    stretch_use_substep: "Stretch(테더) 스프링 제약을 서브스텝마다 적용해 빠른 회전·점프 시 과신장을 억제합니다.",
    // Bend Spring
    bend_stiffness: "천·머리카락이 접히거나 휘는 데 저항하는 굽힘 강성(0~1). 높일수록 뻣뻣하고, 낮출수록 부드럽게 꺾입니다.",
    bend_curvature: "휴지 상태(Rest) 곡률 유지 배율(0~2.0, 기본 1.0). 0이면 평면으로 펴지려 하고, 높으면 원래 굴곡을 강하게 보존합니다.",
    bend_flatness: "굽힘 목표를 평평하게 펴는 강도(0~1). 높일수록 주름과 말림이 펴지고 빳빳한 패널처럼 유지됩니다.",
    bend_max_angle_deg: "인접 면(힌지) 간 허용 최대 꺾임 각도(1~180°). 낮출수록 급격한 접힘·뒤집힘을 강하게 억제합니다.",
    bend_use_substep: "Bend 스프링 제약을 서브스텝마다 계산해 주름 진동(플러터링)을 줄이고 안정성을 높입니다.",
    // Stitch Spring (separate SolveStitch solver)
    stitch_stiffness: "별도 SolveStitch 스프링의 봉합 강성(0~1). 인접 패널·심(seam) 경계 파티클이 갈라지지 않게 끌어당깁니다.",
    allowed_stitch_distance: "스티치 봉합을 적용하기 전 허용하는 간격 오차(m, 0~0.5). 이 거리를 초과할 때만 당깁니다.",
    stitch_use_substep: "Stitch(봉합) 스프링 제약을 서브스텝마다 적용해 고속 움직임에서도 경계 벌어짐을 막습니다.",
    // Local Range Spring
    local_range_scale: "원래 본 포즈에서 벗어날 수 있는 최대 이동 범위 배율(0.2~3.0). 높일수록 넓게 찰랑거립니다.",
    local_range_max_cm: "최대 허용 이탈 거리 상한(cm, -1=제한 해제). 0 이상으로 설정하면 Local Range 반경을 이 값으로 클램프합니다.",
    local_range_stiffness: "원래 본 포즈로 끌어당기는 복원 스프링 강도(0~1). 0이면 자유롭게 흐르고, 높일수록 포즈를 강하게 따라갑니다.",
    min_normal_dist: "표면 법선 안쪽(-) 최소 허용 거리(m). 라벨 클릭으로 ON/OFF 전환하며, 신체 쪽 파고듦을 제한합니다.",
    max_normal_dist: "표면 법선 바깥쪽(+) 최대 허용 거리(m). 라벨 클릭으로 ON/OFF 전환하며, 과도하게 뜨는 현상을 막습니다.",
    normal_stiffness: "Min/Max Normal Distance 경계를 벗어났을 때 밀어내는 법선 방향 보정 강성(0~1).",
    // Collision Mask · Contact
    collision_active: "충돌 활성 임계값 계수(0~1). 그래프 값 × 계수 ≥ 0.5 인 파티클만 충돌 처리하고, < 0.5 인 뿌리·가랑이 파티클은 충돌에서 제외합니다.",
    // Solver · Damping · Detail
    damping: "속도 감쇠 계수(0~0.45). 높일수록 진동이 빨리 잦아들어 묵직해지고, 낮출수록 오래 출렁거립니다.",
    particle_friction: "충돌체 표면에 닿았을 때의 마찰 계수(0~1). 높일수록 몸에 닿은 천이 미끄러지지 않고 걸립니다.",
    particle_radius: "각 파티클의 충돌 구체 반경(cm). 높일수록 충돌체로부터 더 여유 있게 떨어져 관통을 방지합니다.",
    world_damp_loc: "캐릭터 이동(병진) 시 전달되는 관성 감쇠(0~1). 높일수록 달리기·점프에 따른 뒤로 쏠림이 줄어듭니다.",
    world_damp_rot: "캐릭터 회전 시 전달되는 회전 관성 감쇠(0~1). 높일수록 턴테이블·공격 회전 시 흩날림이 완화됩니다.",
    radius_scale: "신체 충돌체 전체 반경 배율(0.8~1.2). 천이 몸을 뚫으면 높이고, 과하게 떠 보이면 낮춥니다.",
    wind_scale: "이 부위가 바람에 반응하는 세기 배율(0~2.5). 0이면 무풍, 높일수록 바람에 크게 휘날립니다.",
    iterations: "서브스텝당 제약 조건 반복 횟수(1~6). 높일수록 늘어남·관통이 줄지만 CPU 연산이 늘어납니다.",
    substeps: "프레임당 물리 분할 단계 수(1~4). 빠른 동작에서 안정성과 충돌 정확도를 높이지만 CPU 부하가 증가합니다.",
    // Cloth Build Setup
    pin_mode: "고정 파티클(핀) 판정 방식 — VertexColorAlpha(버텍스 알파 기준) 또는 BoundsTop(상단 Y 밴드 고정).",
    fixed_vertex_alpha: "버텍스 알파가 이 값 이하(0~255)인 파티클을 고정(핀) 처리하는 빌드 임계값입니다.",
    top_pin_band: "BoundsTop 모드에서 메쉬 상단으로부터 고정할 높이 비율(0~0.5).",
    particle_mass: "파티클 질량(0.01~50). 무거울수록 바람·외력 변화에 둔감하고 관성이 커집니다.",
    double_sided: "클로스 양면 렌더링(컬링 해제) 여부. OFF 시 뒷면이 컬링되어 안쪽 천이 보이지 않을 수 있습니다.",
    dummy_bone_length: "끝단 체인 본에 추가하는 가상(더미) 본 길이(cm). 끝단 방향 정렬과 팁 관성에 영향을 줍니다.",
    limit_angle: "빌드 시 본 체인 최대 회전 제한 각도(0~180°). 급격한 꺾임이나 뒤집힘을 방지합니다.",
    use_mesh_topology: "삼각형 메쉬 위상 연결을 그대로 제약 그래프로 빌드합니다. OFF 시 단순 체인 링크 위주로 구성합니다.",
    use_substep_collidable: "서브스텝마다 충돌 검사를 수행해 고속 이동 시 천이 몸을 뚫고 지나가는 터널링을 방지합니다.",
    use_fixed_timestep: "고정 시간 간격(1/targetFramerate)으로 적분해 프레임 변동에도 일정한 물리 감각을 유지합니다.",
    // Advanced Settings
    slow_motion_factor: "클로스 시뮬레이션 시간 배율(0.05~2.0, 기본 1.0). 낮출수록 슬로모션처럼 천천히 흐르고, 높일수록 빠르게 반응합니다.",
    target_framerate: "시뮬레이션 기준 프레임레이트(Hz). 프레임 편차와 무관하게 일정한 감쇠·안정성을 유지하는 기준입니다.",
    teleport_velocity: "캐릭터가 이 속도(cm/s) 이상 급격히 이동할 때 텔레포트로 판정하는 임계 속도입니다.",
    reset_after_teleport: "텔레포트 판정 시 파티클 위치·속도를 즉시 본 포즈로 초기화해 폭발·늘어남을 방지합니다.",
    use_blend_translation: "캐릭터 이동 관성 전달량을 최소/최대 블렌드 범위로 클램프합니다.",
    min_translation_blend: "이동 관성 최소 블렌드 계수(0~1). useBlendTranslation 활성 시 하한값으로 적용됩니다.",
    max_translation_blend: "이동 관성 최대 블렌드 계수(0~1). useBlendTranslation 활성 시 상한값으로 적용됩니다.",
    simulation_method: "솔버 적분 방식 — Phase P + Project(표준 투영), Phase P Pure Springs(순수 스프링), XPBD Soft(유연한 XPBD).",
    // Gravity / Wind / Hair Physics / Hair Shader
    gravity_scale: "중력 가속도 배율(0~2.0). 0이면 무중력, 1이면 기본 중력입니다.",
    strength: "바람 세기(0~3.0). 0이면 무풍, 값이 클수록 강하게 흩날립니다.",
    azimuth_deg: "바람이 불어오는 수평 방위각(-180°~180°).",
    elevation_deg: "바람의 상하 고도각(-45°~60°). 양수는 올려 부는 바람, 음수는 내려 부는 바람입니다.",
    gust: "돌풍(주기적 강약 변화) 진폭(0~1.5). 높일수록 불규칙하게 강해졌다 약해집니다.",
    freq: "난류 진동 주파수(Hz, 0.5~12). 높일수록 잔물결처럼 빠르게 흔들립니다.",
    face_clearance_mm: "얼굴 표면으로부터 앞머리·옆머리가 유지할 최소 이격 거리(mm). 관통을 방지합니다.",
    tail_anti_clump: "포니테일 가닥끼리 뭉치지 않게 밀어내는 반발 계수(0.4~1.6).",
    tail_anti_splay: "포니테일 가닥이 과하게 퍼지지 않게 모으는 응집 계수(0.4~1.6).",
    bang_alpha_stiff: "앞머리 알파 기반 강성 배율(0~1). 높일수록 뿌리 쪽 형태가 단단히 고정됩니다.",
    bang_bend_stiffness: "앞머리 전용 굽힘 강성(0.2~1.0). 높일수록 이마 위에서 갈라지지 않고 단정히 유지됩니다.",
    bang_max_bend_deg: "앞머리 최대 허용 꺾임 각도(2°~75°). 과도하게 들리거나 뒤집히는 것을 막습니다.",
    bang_lift: "앞머리 끝단이 바람에 살짝 떠오르는 부양력 배율(0~2.0).",
    side_wisp_scale: "귀밑 옆머리 가닥의 흔들림 스케일(0~1.0).",
    bangs_opacity: "앞머리 메인 카드 불투명도(0.25~1.0).",
    wisp_opacity: "잔머리(Wisp) 카드 불투명도(0.15~1.0).",
    wisp_softness: "잔머리 알파 가장자리 부드러움(0.6~2.2).",
    wisp_u_cutoff: "잔머리 가로 방향(U) 페이드 컷오프 위치(0.25~0.85).",
    rim_translucency: "역광에서 머리카락 가장자리가 비쳐 보이는 투과광 세기(0~0.6).",
    lash_opacity: "속눈썹 불투명도(0.15~1.0).",
    tip_softness: "머리카락 끝단 알파 페이드 부드러움(0~0.6).",
  };

  let tooltipControllerInstalled = false;
  function attachTooltip(el, titleText, descText) {
    if (!el || !descText) return;
    el.dataset.tooltip = descText;
    el.dataset.tooltipTitle = titleText || "";
    el.setAttribute("aria-description", descText);
    el.classList.add("has-tooltip");
    if (el.tagName === "SPAN") el.tabIndex = 0;
  }

  function installTooltipController() {
    if (tooltipControllerInstalled || typeof document === "undefined") return;
    tooltipControllerInstalled = true;
    const tip = document.createElement("div");
    tip.id = "prop-tooltip";
    tip.className = "prop-tooltip";
    tip.setAttribute("role", "tooltip");
    tip.hidden = true;
    const tipTitle = document.createElement("div");
    tipTitle.className = "prop-tooltip-title";
    const tipBody = document.createElement("div");
    tipBody.className = "prop-tooltip-body";
    tip.append(tipTitle, tipBody);
    document.body.appendChild(tip);

    let activeTarget = null;
    const hideTip = () => {
      activeTarget = null;
      tip.hidden = true;
    };
    const showTip = (target) => {
      if (!target || !target.dataset?.tooltip) return;
      activeTarget = target;
      const t = target.dataset.tooltipTitle || "";
      tipTitle.textContent = t;
      tipTitle.hidden = !t;
      tipBody.textContent = target.dataset.tooltip;
      tip.hidden = false;
      tip.style.left = "0px";
      tip.style.top = "0px";
      const rect = target.getBoundingClientRect();
      const tipRect = tip.getBoundingClientRect();
      let top = rect.top - tipRect.height - 8;
      if (top < 8) top = rect.bottom + 8;
      let left = rect.left;
      const maxLeft = Math.max(8, window.innerWidth - tipRect.width - 8);
      if (left > maxLeft) left = maxLeft;
      if (left < 8) left = 8;
      if (top + tipRect.height > window.innerHeight - 8) {
        top = Math.max(8, window.innerHeight - tipRect.height - 8);
      }
      tip.style.left = `${Math.round(left)}px`;
      tip.style.top = `${Math.round(top)}px`;
    };

    document.addEventListener("mouseover", (ev) => {
      if (ev.target instanceof Element && (ev.target.closest(".mp-marker") || document.body.classList.contains("is-mp-dragging") || document.body.classList.contains("is-param-marquee"))) {
        hideTip();
        return;
      }
      const target = ev.target instanceof Element ? ev.target.closest("[data-tooltip]") : null;
      if (target) {
        if (target !== activeTarget) showTip(target);
      } else if (activeTarget) {
        hideTip();
      }
    });
    document.addEventListener("mouseout", (ev) => {
      if (!activeTarget) return;
      const related = ev.relatedTarget instanceof Element ? ev.relatedTarget.closest("[data-tooltip]") : null;
      if (related !== activeTarget) hideTip();
    });
    document.addEventListener("focusin", (ev) => {
      if (ev.target instanceof Element && (ev.target.closest(".mp-marker") || document.body.classList.contains("is-mp-dragging") || document.body.classList.contains("is-param-marquee"))) {
        hideTip();
        return;
      }
      const target = ev.target instanceof Element ? ev.target.closest("[data-tooltip]") : null;
      if (target) showTip(target);
    });
    document.addEventListener("focusout", () => hideTip());
    document.addEventListener("pointerdown", () => hideTip());
    document.addEventListener("scroll", () => hideTip(), true);
  }

  const PARAGON_SLIDERS = EZ_SLIDERS.filter(([key]) => PARAGON_SLIDER_KEYS.has(key));

  function sanitizeSpringCurve(cv, base) {
    const b = base || DEFAULT_SPRING_CURVE;
    const ry = Math.max(0, Math.min(1, Number(cv?.root_y ?? b.root_y ?? 1)));
    const mx = Math.max(0.08, Math.min(0.92, Number(cv?.mid_x ?? b.mid_x ?? 0.5)));
    const my = Math.max(0, Math.min(1, Number(cv?.mid_y ?? b.mid_y ?? 1)));
    const ty = Math.max(0, Math.min(1, Number(cv?.tip_y ?? b.tip_y ?? 1)));
    return {
      root_y: Number(ry.toFixed(3)),
      mid_x: Number(mx.toFixed(3)),
      mid_y: Number(my.toFixed(3)),
      tip_y: Number(ty.toFixed(3)),
    };
  }

  function evalSpringCurve(t, curve) {
    const tt = Math.max(0, Math.min(1, Number(t)));
    const ry = Math.max(0, Math.min(1, Number(curve?.root_y ?? 1)));
    const mx = Math.max(0.08, Math.min(0.92, Number(curve?.mid_x ?? 0.5)));
    const my = Math.max(0, Math.min(1, Number(curve?.mid_y ?? 1)));
    const ty = Math.max(0, Math.min(1, Number(curve?.tip_y ?? 1)));
    if (tt <= mx) {
      const u = tt / mx;
      const s = u * u * (3 - 2 * u);
      return ry + (my - ry) * s;
    }
    const u2 = (tt - mx) / (1 - mx);
    const s2 = u2 * u2 * (3 - 2 * u2);
    return my + (ty - my) * s2;
  }

  const GRAPH_RANGE_PRESETS = [
    { id: "0_1",    label: "0~1",    min: 0,   max: 1,   dec: 2 },
    { id: "-1_1",   label: "-1~1",   min: -1,  max: 1,   dec: 2 },
    { id: "-10_10", label: "-10~10", min: -10, max: 10,  dec: 1 },
    { id: "0_100",  label: "0~100",  min: 0,   max: 100, dec: 0 },
  ];
  const GRAPH_POINT_COUNTS = [3, 4, 5];

  function curveRangeMeta(cv) {
    const rawMin = Number(cv?.y_min);
    const rawMax = Number(cv?.y_max);
    const yMin = Number.isFinite(rawMin) ? rawMin : 0;
    const yMax = Number.isFinite(rawMax) && rawMax > yMin ? rawMax : (yMin === 0 ? 1 : yMin + 1);
    for (const p of GRAPH_RANGE_PRESETS) {
      if (Math.abs(yMin - p.min) < 1e-4 && Math.abs(yMax - p.max) < 1e-4) return p;
    }
    return { id: "custom", label: `${yMin}~${yMax}`, min: yMin, max: yMax, dec: 2 };
  }

  function normToCurveY(u, cv) {
    const meta = curveRangeMeta(cv);
    const uu = Math.max(0, Math.min(1, Number(u)));
    return meta.min + uu * (meta.max - meta.min);
  }

  function formatCurveY(u, cv, signedPlus = false) {
    const meta = curveRangeMeta(cv);
    const v = normToCurveY(u, cv);
    const eps = 0.5 * Math.pow(10, -meta.dec);
    const clean = Math.abs(v) < eps ? 0 : v;
    const txt = clean.toFixed(meta.dec);
    if (signedPlus && meta.min < 0 && clean > 0) return `+${txt}`;
    return txt;
  }

  function evalLegacyAlphaCurve(t, curve) {
    const fe = Math.max(0, Math.min(0.92, Number(curve?.fixed_end ?? 0.10)));
    const fs = Math.max(fe + 0.04, Math.min(1.0, Number(curve?.free_start ?? 0.75)));
    const fl = Math.max(0, Math.min(0.95, Number(curve?.free_floor ?? 0.08)));
    if (t <= fe) return 1.0;
    if (t >= fs) return fl;
    const u = (t - fe) / (fs - fe);
    const uMid = Math.max(0.08, Math.min(0.92, (Number(curve?.mid_x ?? 0.5 * (fe + fs)) - fe) / (fs - fe)));
    const yMid = Math.max(0.04, Math.min(0.96, (Number(curve?.mid_y ?? 0.5 * (1.0 + fl)) - fl) / Math.max(1.0 - fl, 0.01)));
    const px = Math.log(0.5) / Math.log(uMid);
    const s = Math.pow(Math.max(0, Math.min(1, u)), px);
    const h = Math.max(0, Math.min(1, 1.0 - (3.0 * s * s - 2.0 * s * s * s)));
    const py = Math.log(yMid) / Math.log(0.5);
    return fl + (1.0 - fl) * Math.pow(h, py);
  }

  function evalAlphaCurve(t, curve) {
    const tt = Math.max(0, Math.min(1, Number(t)));
    const rawPts = curve?.points;
    if (Array.isArray(rawPts) && rawPts.length >= 3) {
      const pts = rawPts.slice(0, 5).map((p) => ({
        x: Math.max(0, Math.min(1, Number(p?.x ?? 0))),
        y: Math.max(0, Math.min(1, Number(p?.y ?? 0))),
      })).sort((a, b) => a.x - b.x);
      const n = pts.length;
      if (tt <= pts[0].x) return pts[0].y;
      if (tt >= pts[n - 1].x) return pts[n - 1].y;
      const d = new Array(n - 1);
      for (let i = 0; i < n - 1; i++) {
        d[i] = (pts[i + 1].y - pts[i].y) / Math.max(1e-6, pts[i + 1].x - pts[i].x);
      }
      const m = new Array(n);
      m[0] = d[0];
      m[n - 1] = d[n - 2];
      for (let i = 1; i < n - 1; i++) {
        if (d[i - 1] * d[i] <= 0) m[i] = 0;
        else m[i] = 2 / (1 / d[i - 1] + 1 / d[i]);
      }
      if (Math.abs(m[0]) > 3 * Math.abs(d[0])) m[0] = 3 * d[0];
      if (Math.abs(m[n - 1]) > 3 * Math.abs(d[n - 2])) m[n - 1] = 3 * d[n - 2];
      let seg = 0;
      for (let i = 0; i < n - 1; i++) {
        if (tt >= pts[i].x && tt <= pts[i + 1].x) { seg = i; break; }
      }
      const h = Math.max(1e-6, pts[seg + 1].x - pts[seg].x);
      const u = (tt - pts[seg].x) / h;
      const u2 = u * u;
      const u3 = u2 * u;
      const h00 = 2 * u3 - 3 * u2 + 1;
      const h10 = u3 - 2 * u2 + u;
      const h01 = -2 * u3 + 3 * u2;
      const h11 = u3 - u2;
      const val = h00 * pts[seg].y + h10 * h * m[seg] + h01 * pts[seg + 1].y + h11 * h * m[seg + 1];
      return Math.max(0, Math.min(1, val));
    }
    return evalLegacyAlphaCurve(tt, curve);
  }

  function sanitizeCurve(cv, base) {
    const b = base || DEFAULT_PARAGON_ALPHA_CURVE;
    const rawMin = Number(cv?.y_min);
    const rawMax = Number(cv?.y_max);
    const baseMin = Number.isFinite(Number(b?.y_min)) ? Number(b.y_min) : 0;
    const baseMax = Number.isFinite(Number(b?.y_max)) && Number(b.y_max) > baseMin ? Number(b.y_max) : (baseMin === 0 ? 1 : baseMin + 1);
    const yMin = Number.isFinite(rawMin) ? rawMin : baseMin;
    const yMax = Number.isFinite(rawMax) && rawMax > yMin ? rawMax : (baseMax > yMin ? baseMax : yMin + 1);

    let pts;
    if (Array.isArray(cv?.points) && cv.points.length >= 3) {
      pts = cv.points.slice(0, 5).map((p) => ({
        x: Math.max(0, Math.min(1, Number(p?.x ?? 0))),
        y: Math.max(0, Math.min(1, Number(p?.y ?? 0))),
      })).sort((a, b2) => a.x - b2.x);
      const minGap = 0.02;
      for (let i = 1; i < pts.length; i++) {
        if (pts[i].x < pts[i - 1].x + minGap) pts[i].x = Math.min(1, pts[i - 1].x + minGap);
      }
      for (let i = pts.length - 2; i >= 0; i--) {
        if (pts[i].x > pts[i + 1].x - minGap) pts[i].x = Math.max(0, pts[i + 1].x - minGap);
      }
      pts = pts.map((p) => ({ x: Number(p.x.toFixed(3)), y: Number(p.y.toFixed(3)) }));
    } else {
      const fe = Math.max(0, Math.min(0.92, Number(cv?.fixed_end ?? b.fixed_end)));
      const fs = Math.max(fe + 0.04, Math.min(1.0, Number(cv?.free_start ?? b.free_start)));
      const mx = Math.max(fe + 0.01, Math.min(fs - 0.01, Number(cv?.mid_x ?? b.mid_x)));
      const my = Math.max(0, Math.min(1.0, Number(cv?.mid_y ?? b.mid_y)));
      const fl = Math.max(0, Math.min(0.95, Number(cv?.free_floor ?? b.free_floor)));
      pts = [
        { x: Number(fe.toFixed(3)), y: 1.0 },
        { x: Number(mx.toFixed(3)), y: Number(my.toFixed(3)) },
        { x: Number(fs.toFixed(3)), y: Number(fl.toFixed(3)) },
      ];
    }

    const midIdx = Math.floor(pts.length / 2);
    const first = pts[0];
    const last = pts[pts.length - 1];
    return {
      fixed_end: Number(first.x.toFixed(3)),
      free_start: Number(last.x.toFixed(3)),
      mid_x: Number(pts[midIdx].x.toFixed(3)),
      mid_y: Number(pts[midIdx].y.toFixed(3)),
      free_floor: Number(last.y.toFixed(3)),
      y_min: yMin,
      y_max: yMax,
      point_count: pts.length,
      points: pts,
    };
  }

  function resampleCurvePoints(cv, newCount) {
    const n = Math.max(3, Math.min(5, Math.round(Number(newCount))));
    const cur = sanitizeCurve(cv);
    if (cur.points.length === n) return cur;
    const first = cur.points[0];
    const last = cur.points[cur.points.length - 1];
    const nextPts = [{ x: first.x, y: first.y }];
    for (let i = 1; i < n - 1; i++) {
      const frac = i / (n - 1);
      const x = first.x + frac * (last.x - first.x);
      const y = evalAlphaCurve(x, cur);
      nextPts.push({ x: Number(x.toFixed(3)), y: Number(y.toFixed(3)) });
    }
    nextPts.push({ x: last.x, y: last.y });
    return sanitizeCurve({ ...cur, point_count: n, points: nextPts }, cur);
  }

  function setCurveRange(cv, rangeIdOrMin, maybeMax) {
    const cur = sanitizeCurve(cv);
    let min = cur.y_min;
    let max = cur.y_max;
    if (typeof rangeIdOrMin === "string") {
      const preset = GRAPH_RANGE_PRESETS.find((p) => p.id === rangeIdOrMin);
      if (preset) { min = preset.min; max = preset.max; }
    } else if (Number.isFinite(Number(rangeIdOrMin)) && Number.isFinite(Number(maybeMax)) && Number(maybeMax) > Number(rangeIdOrMin)) {
      min = Number(rangeIdOrMin);
      max = Number(maybeMax);
    }
    return sanitizeCurve({ ...cur, y_min: min, y_max: max }, cur);
  }

  let mpDragPillEl = null;
  function ensureMarkerPill() {
    if (mpDragPillEl) return mpDragPillEl;
    const pill = document.createElement("div");
    pill.id = "mp-drag-pill";
    pill.className = "mp-drag-pill";
    pill.hidden = true;
    const dot = document.createElement("span");
    dot.className = "mp-pill-dot";
    const txt = document.createElement("span");
    txt.className = "mp-pill-txt";
    pill.append(dot, txt);
    document.body.appendChild(pill);
    mpDragPillEl = pill;
    return pill;
  }

  function showMarkerPill(anchorEl, label, valText, color) {
    if (!anchorEl) return;
    const pill = ensureMarkerPill();
    pill.style.setProperty("--mp-color", color || "#56efda");
    const txt = pill.querySelector(".mp-pill-txt");
    if (txt) txt.textContent = `${label} · ${valText}`;
    pill.hidden = false;
    pill.style.left = "0px";
    pill.style.top = "0px";
    const rect = anchorEl.getBoundingClientRect();
    const pr = pill.getBoundingClientRect();
    let top = rect.top - pr.height - 8;
    if (top < 8) top = rect.bottom + 8;
    let left = rect.left + rect.width * 0.5 - pr.width * 0.5;
    const maxLeft = Math.max(8, window.innerWidth - pr.width - 8);
    if (left > maxLeft) left = maxLeft;
    if (left < 8) left = 8;
    if (top + pr.height > window.innerHeight - 8) {
      top = Math.max(8, window.innerHeight - pr.height - 8);
    }
    pill.style.left = `${Math.round(left)}px`;
    pill.style.top = `${Math.round(top)}px`;
  }

  function hideMarkerPill() {
    if (mpDragPillEl) mpDragPillEl.hidden = true;
  }

  function makeValInput(label, min, max, dec, initVal, onDirectCommit) {
    const val = document.createElement("input");
    val.type = "text";
    val.inputMode = "decimal";
    val.className = "val val-input mono";
    val.value = Number(initVal).toFixed(dec);
    val.setAttribute("aria-label", `${label} 수치 입력`);
    let prevDisplay = val.value;
    let dirty = false;
    let cancelled = false;
    val.addEventListener("focus", () => {
      prevDisplay = val.value;
      dirty = false;
      cancelled = false;
      val.select();
    });
    val.addEventListener("input", () => {
      dirty = true;
    });
    val.addEventListener("keydown", (ev) => {
      if (ev.key === "Enter") {
        ev.preventDefault();
        dirty = true;
        val.blur();
      } else if (ev.key === "Escape") {
        ev.preventDefault();
        cancelled = true;
        val.value = prevDisplay;
        val.blur();
      }
    });
    val.addEventListener("blur", () => {
      if (cancelled) {
        cancelled = false;
        return;
      }
      if (!dirty) {
        val.value = prevDisplay;
        return;
      }
      dirty = false;
      const raw = val.value.trim().replace(/^avg\s*/i, "");
      const n = Number(raw);
      if (raw === "" || !Number.isFinite(n)) {
        val.value = prevDisplay;
        return;
      }
      let clamped = Math.max(min, Math.min(max, n));
      if (dec === 0) clamped = Math.round(clamped);
      val.value = clamped.toFixed(dec);
      prevDisplay = val.value;
      onDirectCommit(clamped);
    });
    return val;
  }

  function createMultiRangeControl(row, key, label, min, max, step, dec, initVal, callbacks) {
    const LANE_SLOT = 13;
    const TOP_CAP = 13;
    const TRACK_PAD = 2;

    const trackWrap = document.createElement("div");
    trackWrap.className = "slider-track-wrap";
    const lanesLayer = document.createElement("div");
    lanesLayer.className = "mp-lanes";
    lanesLayer.setAttribute("aria-hidden", "true");
    const inp = document.createElement("input");
    inp.type = "range";
    inp.setAttribute("aria-label", label);
    inp.min = String(min);
    inp.max = String(max);
    inp.step = String(step);
    inp.value = String(initVal);
    const markersLayer = document.createElement("div");
    markersLayer.className = "mp-markers";
    trackWrap.append(lanesLayer, inp, markersLayer);

    const valWrap = document.createElement("span");
    valWrap.className = "val-wrap";
    const avgTag = document.createElement("span");
    avgTag.className = "val-avg-tag";
    avgTag.setAttribute("aria-hidden", "true");
    avgTag.textContent = "avg";
    const val = makeValInput(label, min, max, dec, initVal, (n) => {
      inp.value = String(n);
      callbacks.onDirect(n);
    });
    valWrap.append(avgTag, val);

    inp.addEventListener("input", () => {
      const n = dec === 0 ? Math.round(Number(inp.value)) : Number(inp.value);
      val.value = n.toFixed(dec);
      callbacks.onDrag(n);
    });

    const clampSnap = (raw) => {
      const numStep = Number(step);
      let v = Number(raw);
      if (numStep > 0 && Number.isFinite(numStep)) {
        v = min + Math.round((v - min) / numStep) * numStep;
      }
      v = Math.max(min, Math.min(max, v));
      return dec === 0 ? Math.round(v) : Number(v.toFixed(Math.max(dec, 3)));
    };

    const fracFromClientX = (clientX) => {
      const rect = trackWrap.getBoundingClientRect();
      const inset = 4;
      const span = Math.max(1, rect.width - inset * 2);
      return Math.max(0, Math.min(1, (clientX - (rect.left + inset)) / span));
    };

    const valToFrac = (v) => {
      const span = max - min;
      return span > 1e-9 && Number.isFinite(Number(v)) ? Math.max(0, Math.min(1, (Number(v) - min) / span)) : 0.5;
    };

    let markerSig = "";
    let activeHandlers = null;
    const markerEls = new Map();

    const makeMarkerButton = (pid) => {
      const btn = document.createElement("button");
      btn.type = "button";
      btn.className = "mp-marker";
      btn.setAttribute("role", "slider");
      btn.dataset.key = key;
      btn.dataset.part = pid;
      btn.setAttribute("aria-valuemin", String(min));
      btn.setAttribute("aria-valuemax", String(max));
      let dragging = false;
      let moved = false;
      let downX = 0;
      let downY = 0;
      let startVal = Number(min);
      let startFrac = 0;
      let lastVal = Number(min);
      let lastFrac = 0;
      let activePid = pid;

      const finishDrag = (ev) => {
        if (!dragging) return;
        dragging = false;
        btn.classList.remove("is-dragging");
        document.body.classList.remove("is-mp-dragging");
        hideMarkerPill();
        if (moved) {
          activeHandlers?.onEnd?.(activePid, lastVal, { curFrac: lastFrac, startFrac, deltaFrac: lastFrac - startFrac });
        } else if (ev && ev.type === "pointerup") {
          activeHandlers?.onClick?.(activePid, ev);
        }
        moved = false;
      };

      btn.addEventListener("pointerdown", (ev) => {
        if (ev.button !== 0 && ev.pointerType === "mouse") return;
        ev.stopPropagation();
        ev.preventDefault();
        activePid = btn.dataset.part || pid;
        try { btn.setPointerCapture(ev.pointerId); } catch {}
        dragging = true;
        moved = false;
        downX = ev.clientX;
        downY = ev.clientY;
        startVal = Number(btn.dataset.value ?? min);
        startFrac = valToFrac(startVal);
        lastVal = startVal;
        lastFrac = startFrac;
      });

      btn.addEventListener("pointermove", (ev) => {
        if (!dragging) return;
        ev.stopPropagation();
        ev.preventDefault();
        if (!moved) {
          if (Math.hypot(ev.clientX - downX, ev.clientY - downY) < 3) return;
          moved = true;
          btn.classList.add("is-dragging");
          document.body.classList.add("is-mp-dragging");
          activeHandlers?.onStart?.(activePid, startVal, { startFrac });
        }
        const curFrac = fracFromClientX(ev.clientX);
        const nextVal = clampSnap(min + curFrac * (max - min));
        const deltaFrac = curFrac - startFrac;
        lastVal = nextVal;
        lastFrac = curFrac;
        btn.dataset.value = String(nextVal);
        btn.setAttribute("aria-valuenow", nextVal.toFixed(dec));
        callbacks.onAutoActivate?.(activePid);
        const pillOverride = activeHandlers?.onChange?.(activePid, nextVal, { curFrac, startFrac, deltaFrac });
        showMarkerPill(
          btn,
          pillOverride?.label || btn.dataset.label || activePid,
          pillOverride?.valText || nextVal.toFixed(dec),
          btn.style.getPropertyValue("--mp-color")
        );
      });

      btn.addEventListener("pointerup", (ev) => {
        if (!dragging) return;
        ev.stopPropagation();
        finishDrag(ev);
      });
      btn.addEventListener("pointercancel", (ev) => finishDrag(ev));
      btn.addEventListener("lostpointercapture", (ev) => finishDrag(ev));

      btn.addEventListener("pointerenter", () => {
        if (document.body.classList.contains("is-mp-dragging")) return;
        const curV = Number(btn.dataset.value ?? min);
        showMarkerPill(btn, btn.dataset.label || btn.dataset.part || pid, curV.toFixed(dec), btn.style.getPropertyValue("--mp-color"));
      });
      btn.addEventListener("pointerleave", () => {
        if (!dragging) hideMarkerPill();
      });

      btn.addEventListener("keydown", (ev) => {
        const delta = (ev.key === "ArrowRight" || ev.key === "ArrowUp") ? Number(step || 0.01)
          : (ev.key === "ArrowLeft" || ev.key === "ArrowDown") ? -Number(step || 0.01) : 0;
        if (!delta) return;
        ev.preventDefault();
        ev.stopPropagation();
        activePid = btn.dataset.part || pid;
        const curV = Number(btn.dataset.value ?? min);
        const sFrac = valToFrac(curV);
        const nextVal = clampSnap(curV + delta);
        const cFrac = valToFrac(nextVal);
        activeHandlers?.onStart?.(activePid, curV, { startFrac: sFrac });
        callbacks.onAutoActivate?.(activePid);
        btn.dataset.value = String(nextVal);
        btn.setAttribute("aria-valuenow", nextVal.toFixed(dec));
        const pillOverride = activeHandlers?.onChange?.(activePid, nextVal, { curFrac: cFrac, startFrac: sFrac, deltaFrac: cFrac - sFrac });
        activeHandlers?.onEnd?.(activePid, nextVal, { curFrac: cFrac, startFrac: sFrac, deltaFrac: cFrac - sFrac });
        showMarkerPill(
          btn,
          pillOverride?.label || btn.dataset.label || activePid,
          pillOverride?.valText || nextVal.toFixed(dec),
          btn.style.getPropertyValue("--mp-color")
        );
      });
      btn.addEventListener("blur", () => {
        if (!dragging) hideMarkerPill();
      });

      return btn;
    };

    const setPartMarkers = (markers, handlers) => {
      if (handlers) activeHandlers = handlers;
      if (!Array.isArray(markers) || markers.length <= 1) {
        row.classList.remove("is-multi");
        row.style.removeProperty("--mp-track-h");
        row.style.removeProperty("--mp-bar-h");
        if (markerSig !== "") {
          markersLayer.replaceChildren();
          lanesLayer.replaceChildren();
          markerEls.clear();
          markerSig = "";
        }
        return;
      }
      row.classList.add("is-multi");
      const n = markers.length;
      const trackH = TRACK_PAD * 2 + TOP_CAP + n * LANE_SLOT;
      const barH = TOP_CAP + n * LANE_SLOT - 2;
      row.style.setProperty("--mp-track-h", `${trackH}px`);
      row.style.setProperty("--mp-bar-h", `${barH}px`);

      const sig = markers.map((m) => m.pid).join("|");
      if (sig !== markerSig) {
        markerSig = sig;
        markerEls.clear();
        markersLayer.replaceChildren();
        lanesLayer.replaceChildren();
        for (let i = 0; i < n; i++) {
          const m = markers[i];
          const laneY = TRACK_PAD + TOP_CAP + i * LANE_SLOT + LANE_SLOT * 0.5;
          const rail = document.createElement("div");
          rail.className = "mp-lane-line";
          rail.style.top = `${laneY}px`;
          rail.style.setProperty("--mp-color", m.color || "#56efda");
          lanesLayer.appendChild(rail);

          const btn = makeMarkerButton(m.pid);
          markerEls.set(m.pid, btn);
          markersLayer.appendChild(btn);
        }
      }

      for (let i = 0; i < n; i++) {
        const m = markers[i];
        const btn = markerEls.get(m.pid);
        if (!btn) continue;
        const v = Number.isFinite(Number(m.value)) ? Number(m.value) : min;
        const frac = valToFrac(v);
        const laneY = TRACK_PAD + TOP_CAP + i * LANE_SLOT + LANE_SLOT * 0.5;
        const vStr = v.toFixed(dec);
        const isSel = Boolean(m.selected);
        btn.style.left = `calc(4px + (100% - 8px) * ${frac.toFixed(5)})`;
        btn.style.top = `${laneY}px`;
        btn.style.setProperty("--mp-color", m.color || "#56efda");
        btn.dataset.value = String(v);
        btn.dataset.label = m.label || m.pid;
        btn.classList.toggle("is-mp-selected", isSel);
        btn.setAttribute("aria-pressed", String(isSel));
        btn.setAttribute("aria-valuenow", vStr);
        btn.setAttribute("aria-label", `${m.label || m.pid} ${label}`);
        btn.title = `${m.label || m.pid}: ${vStr} (클릭: 선택 / 드래그: 개별·다중 조절)`;
      }
    };

    return {
      row, inp, val, valWrap, avgTag, trackWrap, lanesLayer, markersLayer, min, max, step, dec,
      setVal(n) { val.value = Number(n).toFixed(dec); },
      setPartMarkers,
    };
  }

  function buildSliderGroup(containerId, specs, onChange, opts = {}) {
    installTooltipController();
    const root = document.getElementById(containerId);
    const useMulti = Boolean(opts && opts.multiMarkers);
    const map = {};
    for (const [key, label, min, max, step, dec] of specs) {
      const row = document.createElement("div");
      row.className = "slider-row";
      row.dataset.key = key;
      if (PROPERTY_TOOLTIPS[key]) attachTooltip(row, label, PROPERTY_TOOLTIPS[key]);
      const lbl = document.createElement("span");
      lbl.textContent = label;
      if (useMulti) {
        const ctrl = createMultiRangeControl(row, key, label, min, max, step, dec, min, {
          onDrag: (n) => onChange(key, n, "drag"),
          onDirect: (n) => onChange(key, n, "direct"),
        });
        row.append(lbl, ctrl.trackWrap, ctrl.valWrap);
        root.appendChild(row);
        map[key] = ctrl;
      } else {
        const inp = document.createElement("input");
        inp.type = "range";
        inp.setAttribute("aria-label", label);
        inp.min = String(min);
        inp.max = String(max);
        inp.step = String(step);
        inp.value = String(min);
        const val = makeValInput(label, min, max, dec, min, (n) => {
          inp.value = String(n);
          onChange(key, n, "direct");
        });
        inp.addEventListener("input", () => {
          const n = Number(inp.value);
          val.value = n.toFixed(dec);
          onChange(key, n, "drag");
        });
        row.append(lbl, inp, val);
        root.appendChild(row);
        map[key] = { row, inp, val, min, max, step, dec, setVal(n) { val.value = Number(n).toFixed(dec); } };
      }
    }
    return map;
  }

  function populateParamLabel(lblEl, key, text) {
    lblEl.textContent = "";
    const iconSpan = document.createElement("span");
    iconSpan.className = "param-icon";
    iconSpan.dataset.paramIcon = key;
    iconSpan.setAttribute("aria-hidden", "true");
    const hasIcons = typeof window !== "undefined" && window.SpringIcons;
    const svg = hasIcons ? window.SpringIcons.getActiveSvg(key) : "";
    if (svg) {
      iconSpan.innerHTML = svg;
      iconSpan.dataset.iconCandidate = String(window.SpringIcons.getSelectedIndex(key));
    }
    const txtSpan = document.createElement("span");
    txtSpan.className = "param-lbl-txt";
    txtSpan.textContent = text;
    lblEl.append(iconSpan, txtSpan);
  }

  function buildSpringGroups(containerId, specs, groups, onSliderChange, onToggleChange, onNormalToggle = () => {}, onPropCurveChange = () => {}, onPropGraphToggle = () => {}, onBoolChange = () => {}) {
    installTooltipController();
    const root = document.getElementById(containerId);
    const specByKey = new Map(specs.map((s) => [s[0], s]));
    const boolByKey = new Map(SPRING_BOOL_SPECS.map((s) => [s.key, s]));
    const inputs = {};
    const boolControls = {};
    const toggles = {};
    const normalToggles = {};
    const propSelects = {};
    const propGraphToggles = {};
    const propMiniCanvases = {};
    const groupEls = {};

    for (const grp of groups) {
      const box = document.createElement("div");
      box.className = "spring-group";
      box.dataset.group = grp.id;
      if (grp.color) box.style.setProperty("--grp-color", grp.color);

      const hdr = document.createElement("div");
      hdr.className = "spring-group-hdr";
      const title = document.createElement("span");
      title.className = "spring-group-title";
      title.textContent = grp.label;
      if (SPRING_GROUP_TOOLTIPS[grp.id]) attachTooltip(title, grp.label, SPRING_GROUP_TOOLTIPS[grp.id]);
      hdr.appendChild(title);

      const actions = document.createElement("div");
      actions.className = "spring-group-actions";

      if (grp.toggleKey) {
        const btn = document.createElement("button");
        btn.type = "button";
        btn.className = "spring-toggle";
        btn.dataset.springToggle = grp.toggleKey;
        btn.setAttribute("aria-pressed", "true");
        btn.textContent = "ON";
        if (SPRING_GROUP_TOOLTIPS[grp.id]) attachTooltip(btn, `${grp.label} ON/OFF`, SPRING_GROUP_TOOLTIPS[grp.id]);
        btn.addEventListener("click", (ev) => {
          ev.stopPropagation();
          const next = btn.getAttribute("aria-pressed") !== "true";
          btn.setAttribute("aria-pressed", String(next));
          btn.textContent = next ? "ON" : "OFF";
          box.classList.toggle("is-off", !next);
          onToggleChange(grp.toggleKey, next);
        });
        actions.appendChild(btn);
        toggles[grp.toggleKey] = { btn, groupEl: box };
      }

      hdr.appendChild(actions);
      box.appendChild(hdr);

      const body = document.createElement("div");
      body.className = "spring-group-body slider-grid";
      const hasCurveSelect = Boolean(grp.curveKey);
      for (const key of grp.keys) {
        const spec = specByKey.get(key);
        if (!spec) continue;
        const [, label, min, max, step, dec] = spec;
        const row = document.createElement("div");
        row.className = "slider-row" + (hasCurveSelect ? " has-curve-select" : "");
        row.dataset.key = key;
        if (PROPERTY_TOOLTIPS[key]) attachTooltip(row, label, PROPERTY_TOOLTIPS[key]);
        const normalKey = NORMAL_TOGGLE_BY_KEY[key];
        let lbl;
        if (normalKey) {
          row.classList.add("is-self-toggle", "is-off");
          lbl = document.createElement("button");
          lbl.type = "button";
          lbl.className = "slider-toggle-btn";
          lbl.dataset.normalToggle = normalKey;
          lbl.setAttribute("aria-pressed", "false");
          populateParamLabel(lbl, key, label);
          lbl.addEventListener("click", () => {
            const next = lbl.getAttribute("aria-pressed") !== "true";
            lbl.setAttribute("aria-pressed", String(next));
            row.classList.toggle("is-off", !next);
            onNormalToggle(normalKey, next);
          });
          normalToggles[normalKey] = { btn: lbl, row };
        } else {
          lbl = document.createElement("span");
          populateParamLabel(lbl, key, label);
        }
        const ctrl = createMultiRangeControl(row, key, label, min, max, step, dec, min, {
          onDrag: (n) => {
            if (normalKey && lbl.getAttribute("aria-pressed") !== "true") {
              lbl.setAttribute("aria-pressed", "true");
              row.classList.remove("is-off");
              onNormalToggle(normalKey, true);
            }
            onSliderChange(key, n, "drag");
          },
          onDirect: (n) => {
            if (normalKey && lbl.getAttribute("aria-pressed") !== "true") {
              lbl.setAttribute("aria-pressed", "true");
              row.classList.remove("is-off");
              onNormalToggle(normalKey, true);
            }
            onSliderChange(key, n, "direct");
          },
          onAutoActivate: normalKey ? (pid) => {
            if (lbl.getAttribute("aria-pressed") !== "true") {
              lbl.setAttribute("aria-pressed", "true");
              row.classList.remove("is-off");
            }
            onNormalToggle(normalKey, true, pid);
          } : null,
        });
        row.append(lbl, ctrl.trackWrap, ctrl.valWrap);
        if (hasCurveSelect) {
          const inlineBox = document.createElement("div");
          inlineBox.className = "prop-graph-inline";
          inlineBox.dataset.propGraphInline = key;
          const miniCanvas = document.createElement("canvas");
          miniCanvas.className = "prop-mini-canvas";
          miniCanvas.width = 96;
          miniCanvas.height = 24;
          miniCanvas.dataset.propMini = key;
          miniCanvas.setAttribute("aria-hidden", "true");
          const sel = document.createElement("select");
          sel.className = "prop-curve-select";
          sel.dataset.propCurve = key;
          sel.setAttribute("aria-label", `${label} 그래프 선택`);
          sel.addEventListener("change", () => onPropCurveChange(key, sel.value));
          inlineBox.append(miniCanvas, sel);

          const graphBtn = document.createElement("button");
          graphBtn.type = "button";
          graphBtn.className = "prop-graph-toggle";
          graphBtn.dataset.propGraphToggle = key;
          graphBtn.setAttribute("aria-pressed", "false");
          graphBtn.setAttribute("aria-label", `${label} 그래프 연결 토글`);
          graphBtn.textContent = "그래프";
          attachTooltip(graphBtn, `${label} · 그래프 연결`, "OFF: 고정 상수 슬라이더 사용 / ON: 슬라이더를 숨기고 읽기 전용 축소 그래프와 그래프 선택 드롭리스트로 연결합니다.");
          graphBtn.addEventListener("click", () => {
            const next = graphBtn.getAttribute("aria-pressed") !== "true";
            onPropGraphToggle(key, next);
          });

          row.append(inlineBox, graphBtn);
          propSelects[key] = sel;
          propGraphToggles[key] = graphBtn;
          propMiniCanvases[key] = miniCanvas;
        }
        body.appendChild(row);
        inputs[key] = ctrl;
      }
      for (const bkey of (grp.boolKeys || [])) {
        const bsp = boolByKey.get(bkey);
        if (!bsp) continue;
        const brow = document.createElement("div");
        brow.className = "slider-row is-checkbox is-spring-bool";
        brow.dataset.key = bsp.key;
        if (PROPERTY_TOOLTIPS[bsp.key]) attachTooltip(brow, bsp.label, PROPERTY_TOOLTIPS[bsp.key]);
        const blbl = document.createElement("span");
        populateParamLabel(blbl, bsp.key, bsp.label);
        const binp = document.createElement("input");
        binp.type = "checkbox";
        binp.checked = Boolean(bsp.def);
        binp.setAttribute("aria-label", bsp.label);
        const bval = document.createElement("span");
        bval.className = "val mono";
        bval.textContent = binp.checked ? "ON" : "OFF";
        binp.addEventListener("change", () => {
          bval.textContent = binp.checked ? "ON" : "OFF";
          onBoolChange(bsp.key, binp.checked);
        });
        brow.append(blbl, binp, bval);
        body.appendChild(brow);
        boolControls[bsp.key] = { type: "checkbox", row: brow, inp: binp, val: bval };
      }
      box.appendChild(body);
      root.appendChild(box);
      groupEls[grp.id] = { el: box, keys: grp.keys.slice(), boolKeys: (grp.boolKeys || []).slice(), toggleKey: grp.toggleKey, curveKey: grp.curveKey, color: grp.color, short: grp.short };
    }

    return { inputs, boolControls, toggles, normalToggles, propSelects, propGraphToggles, propMiniCanvases, groups: groupEls };
  }

  function _buildSpecDetailsGroup(containerId, idAttr, classExtra, titleText, openByDefault, specs, onChange) {
    installTooltipController();
    const parent = document.getElementById(containerId);
    if (!parent) return {};
    const details = document.createElement("details");
    details.id = idAttr;
    details.className = "advanced-group" + (classExtra ? " " + classExtra : "");
    if (openByDefault) details.open = true;
    const summary = document.createElement("summary");
    summary.className = "advanced-group-summary";
    summary.textContent = titleText;
    details.appendChild(summary);
    const body = document.createElement("div");
    body.className = "advanced-group-body slider-grid";
    const controls = {};
    for (const sp of specs) {
      const row = document.createElement("div");
      row.className = "slider-row advanced-row";
      row.dataset.key = sp.key;
      if (PROPERTY_TOOLTIPS[sp.key]) attachTooltip(row, sp.label, PROPERTY_TOOLTIPS[sp.key]);
      const lbl = document.createElement("span");
      lbl.textContent = sp.label;
      if (sp.type === "checkbox") {
        row.classList.add("is-checkbox");
        const inp = document.createElement("input");
        inp.type = "checkbox";
        inp.checked = Boolean(sp.def);
        inp.setAttribute("aria-label", sp.label);
        const val = document.createElement("span");
        val.className = "val mono";
        val.textContent = inp.checked ? "ON" : "OFF";
        inp.addEventListener("change", () => {
          val.textContent = inp.checked ? "ON" : "OFF";
          onChange(sp.key, inp.checked);
        });
        row.append(lbl, inp, val);
        controls[sp.key] = { type: "checkbox", row, inp, val };
      } else if (sp.type === "select") {
        row.classList.add("is-select");
        const inp = document.createElement("select");
        inp.className = "advanced-select";
        inp.setAttribute("aria-label", sp.label);
        for (const opt of sp.options) {
          const o = document.createElement("option");
          o.value = String(opt.value);
          o.textContent = opt.label;
          inp.appendChild(o);
        }
        inp.value = String(sp.def);
        const val = document.createElement("span");
        val.className = "val mono";
        val.textContent = String(sp.def);
        inp.addEventListener("change", () => {
          const n = Number(inp.value);
          val.textContent = String(n);
          onChange(sp.key, n);
        });
        row.append(lbl, inp, val);
        controls[sp.key] = { type: "select", row, inp, val };
      } else {
        const ctrl = createMultiRangeControl(row, sp.key, sp.label, sp.min, sp.max, sp.step, sp.dec, sp.def, {
          onDrag: (n) => onChange(sp.key, n, "drag"),
          onDirect: (n) => onChange(sp.key, n, "direct"),
        });
        row.append(lbl, ctrl.trackWrap, ctrl.valWrap);
        controls[sp.key] = Object.assign({ type: "range" }, ctrl);
      }
      body.appendChild(row);
    }
    details.appendChild(body);
    parent.appendChild(details);
    return controls;
  }

  function buildBuildSetupGroup(containerId, specs, onChange) {
    return _buildSpecDetailsGroup(containerId, "build-setup-group", "build-setup-group", "Cloth Build Setup", true, specs, onChange);
  }

  function buildAdvancedGroup(containerId, specs, onChange) {
    return _buildSpecDetailsGroup(containerId, "advanced-settings-group", "", "고급 설정", false, specs, onChange);
  }

  function mountWind(windState, onChange) {
    const windInputs = buildSliderGroup("wind-sliders", WIND_SLIDERS, (k, v) => {
      windState[k] = v;
      drawWindCompass();
      onChange();
    });

    function syncWindUI() {
      for (const [k, obj] of Object.entries(windInputs)) {
        if (windState[k] === undefined) continue;
        obj.inp.value = String(windState[k]);
        obj.setVal(windState[k]);
      }
      drawWindCompass();
    }

    const compass = document.getElementById("wind-compass");
    const wctx = compass.getContext("2d");
    const windReadout = document.getElementById("wind-readout");
    let draggingCompass = false;

    function drawWindCompass() {
      const w = compass.width, h = compass.height, cx = w / 2, cy = h / 2, r = w * 0.31;
      wctx.clearRect(0, 0, w, h);
      wctx.strokeStyle = "#243750";
      wctx.lineWidth = 1;
      for (const f of [0.33, 0.66, 1.0]) {
        wctx.beginPath(); wctx.arc(cx, cy, r * f, 0, Math.PI * 2); wctx.stroke();
      }
      wctx.beginPath(); wctx.moveTo(cx - r, cy); wctx.lineTo(cx + r, cy); wctx.moveTo(cx, cy - r); wctx.lineTo(cx, cy + r); wctx.stroke();

      wctx.fillStyle = "#8ea5c0";
      wctx.font = "600 10px ui-monospace, monospace";
      wctx.textAlign = "center";
      wctx.fillText("BACK", cx, 12);
      wctx.fillText("FRONT", cx, h - 6);
      wctx.fillText("L +X", w - 22, cy + 3);
      wctx.fillText("R -X", 22, cy + 3);

      wctx.fillStyle = "#ffa85b";
      wctx.beginPath(); wctx.arc(cx, cy, 5, 0, Math.PI * 2); wctx.fill();

      const azRad = windState.azimuth_deg * Math.PI / 180;
      const len = r * Math.min(1.0, 0.22 + (windState.strength / 3.0) * 0.78);
      const ex = cx + Math.cos(azRad) * len;
      const ey = cy + Math.sin(azRad) * len;
      wctx.strokeStyle = windState.strength > 0.02 ? "#56efda" : "#4b627d";
      wctx.lineWidth = 3;
      wctx.beginPath(); wctx.moveTo(cx, cy); wctx.lineTo(ex, ey); wctx.stroke();

      const ang = Math.atan2(ey - cy, ex - cx);
      wctx.fillStyle = wctx.strokeStyle;
      wctx.beginPath();
      wctx.moveTo(ex, ey);
      wctx.lineTo(ex - Math.cos(ang - 0.45) * 11, ey - Math.sin(ang - 0.45) * 11);
      wctx.lineTo(ex - Math.cos(ang + 0.45) * 11, ey - Math.sin(ang + 0.45) * 11);
      wctx.closePath(); wctx.fill();

      windReadout.textContent = `AZ ${windState.azimuth_deg >= 0 ? "+" : ""}${Math.round(windState.azimuth_deg)}° · EL ${windState.elevation_deg >= 0 ? "+" : ""}${Math.round(windState.elevation_deg)}° · STR ${windState.strength.toFixed(2)}`;
    }

    function compassPointer(ev) {
      const rect = compass.getBoundingClientRect();
      const x = ev.clientX - rect.left - rect.width / 2;
      const y = ev.clientY - rect.top - rect.height / 2;
      const rMax = rect.width * 0.31;
      const az = Math.round(Math.atan2(y, x) * 180 / Math.PI);
      const str = Math.max(0, Math.min(3.0, Number(((Math.hypot(x, y) / rMax) * 3.0).toFixed(2))));
      windState.azimuth_deg = az;
      windState.strength = str;
      syncWindUI();
      onChange();
    }
    compass.addEventListener("pointerdown", (e) => { draggingCompass = true; compass.setPointerCapture(e.pointerId); compassPointer(e); });
    compass.addEventListener("pointermove", (e) => { if (draggingCompass) compassPointer(e); });
    compass.addEventListener("pointerup", () => { draggingCompass = false; });

    document.querySelectorAll("#wind-presets button").forEach((btn) => {
      btn.addEventListener("click", () => {
        Object.assign(windState, WIND_PRESETS[btn.dataset.wp]);
        syncWindUI();
        onChange();
      });
    });

    compass.addEventListener("lostpointercapture", () => { draggingCompass = false; });
    syncWindUI();
    return {
      syncWindUI,
      drawWindCompass,
      editing: () => draggingCompass || Object.values(windInputs).some(o => document.activeElement === o.inp),
    };
  }

  function toolbar(onChange) {
    const bar = document.getElementById("physics-toolbar");
    const toggles = { bone_mapping: "본 매핑", debug_sim_mesh: "심 메시", debug_bones: "본 보기", debug_skeleton: "캐릭터 스켈레톤", debug_colliders: "충돌체" };
    const buttons = {};
    for (const [key, label] of Object.entries(toggles)) {
      const button = document.createElement("button");
      button.id = key;
      button.textContent = label;
      button.type = "button";
      button.setAttribute("aria-pressed", "false");
      if (TOOLBAR_TOOLTIPS[key]) attachTooltip(button, label, TOOLBAR_TOOLTIPS[key]);
      button.onclick = () => {
        const value = button.getAttribute("aria-pressed") !== "true";
        button.setAttribute("aria-pressed", String(value));
        onChange(key, value);
      };
      bar.append(button);
      buttons[key] = button;
    }
    const gravity = buildSliderGroup(bar.id, [["gravity_scale", "중력", 0, 2, 0.05, 2]], onChange).gravity_scale;
    gravity.inp.id = "gravity";
    const MIN_CHAR_COUNT = 1;
    const MAX_CHAR_COUNT = 30;
    const charCtrl = document.createElement("div");
    charCtrl.id = "char-count-ctrl";
    charCtrl.className = "char-count-ctrl";
    charCtrl.setAttribute("role", "group");
    charCtrl.setAttribute("aria-label", "캐릭터 수 조절");
    if (TOOLBAR_TOOLTIPS.character_count) attachTooltip(charCtrl, "캐릭터 수 증감", TOOLBAR_TOOLTIPS.character_count);
    const minusBtns = [];
    const plusBtns = [];
    for (const delta of [-5, -3, -1]) {
      const btn = document.createElement("button");
      btn.type = "button";
      btn.className = "char-cnt-btn is-minus";
      btn.dataset.charDelta = String(delta);
      btn.textContent = String(delta);
      btn.title = `캐릭터 ${Math.abs(delta)}명 감소 (최소 1명 유지)`;
      btn.addEventListener("click", () => onChange("character_count_delta", delta));
      charCtrl.append(btn);
      minusBtns.push(btn);
    }
    const charBadge = document.createElement("span");
    charBadge.id = "char-count-badge";
    charBadge.className = "char-count-badge mono";
    charBadge.textContent = "1명";
    charBadge.dataset.count = "1";
    charCtrl.append(charBadge);
    for (const delta of [1, 3, 5]) {
      const btn = document.createElement("button");
      btn.type = "button";
      btn.className = "char-cnt-btn is-plus";
      btn.dataset.charDelta = String(delta);
      btn.textContent = `+${delta}`;
      btn.title = `캐릭터 ${delta}명 추가 (최대 ${MAX_CHAR_COUNT}명)`;
      btn.addEventListener("click", () => onChange("character_count_delta", delta));
      charCtrl.append(btn);
      plusBtns.push(btn);
    }
    bar.append(charCtrl);
    const sync = values => {
      for (const [key, button] of Object.entries(buttons)) {
        if (typeof values[key] === "boolean") button.setAttribute("aria-pressed", String(values[key]));
      }
      if (values.gravity_scale != null && !gravity.inp.matches(":active") && document.activeElement !== gravity.val) {
        gravity.inp.value = values.gravity_scale;
        gravity.setVal(values.gravity_scale);
      }
      if (values.character_count != null) {
        const cnt = Math.max(MIN_CHAR_COUNT, Math.min(MAX_CHAR_COUNT, Math.round(Number(values.character_count) || 1)));
        charBadge.textContent = `${cnt}명`;
        charBadge.dataset.count = String(cnt);
        for (const b of minusBtns) b.disabled = cnt <= MIN_CHAR_COUNT;
        for (const b of plusBtns) b.disabled = cnt >= MAX_CHAR_COUNT;
      }
    };
    sync({ gravity_scale: 1, character_count: 1 });
    return sync;
  }

  // A single v2 document on loopback. Read-only mobile previews keep local overrides.
  function storage(character = "") {
    const key = "ms_tuning_state_v1" + (character ? ":" + character : "");
    const integrated = !character || document.body.hasAttribute("data-studio");
    const local = integrated && ["localhost", "127.0.0.1"].includes(location.hostname);
    const endpoint = "/api/tuning" + (character ? "/paragon/" + encodeURIComponent(character) : "");
    async function save(snapshot) {
      const body = JSON.stringify(snapshot);
      let cached = false;
      try { localStorage.setItem(key, body); cached = true; } catch {}
      if (local) {
        try {
          const res = await fetch(endpoint, { method: "POST", headers: { "Content-Type": "application/json" }, body });
          if (res.ok && (await res.json()).ok) return "서버";
        } catch {}
      }
      return cached ? "브라우저" : "";
    }
    async function load() {
      let cached;
      try { cached = JSON.parse(localStorage.getItem(key)); } catch {}
      if (local || (integrated && !cached)) {
        try {
          const res = await fetch(local ? endpoint : "/api/tuning", { cache: "no-store" });
          const data = res.ok && await res.json();
          const snap = !local && character ? data.state?.paragon?.[character] : data.state;
          if (snap) return { snap, src: "서버" };
        } catch {}
      }
      return { snap: cached, src: "브라우저" };
    }
    return { save, load };
  }

  function paragonProfiles(onChange = () => {}) {
    const profiles = new Map();
    let active = null;
    const windDefaults = { ...WIND_PRESETS.calm };
    const ranges = new Map([
      ...EZ_SLIDERS.map(([key, , min, max]) => [key, [min, max]]),
      ...BUILD_SETUP_SPECS.filter((s) => s.type !== "checkbox").map((s) => [s.key, s.type === "select" ? [0, 1] : [s.min, s.max]]),
      ...ADVANCED_SPECS.filter((s) => s.type !== "checkbox").map((s) => [s.key, s.type === "select" ? [0, 2] : [s.min, s.max]]),
      ["travel_scale", [0.2, 3.0]],
      ["gravity_scale", [0, 2]],
      ...WIND_SLIDERS.map(([key, , min, max]) => [key, [min, max]]),
    ]);
    const paramKeys = new Set([...EZ_SLIDERS.map(([key]) => key), ...BUILD_SETUP_SPECS.filter((s) => s.type !== "checkbox").map((s) => s.key), ...ADVANCED_SPECS.filter((s) => s.type !== "checkbox").map((s) => s.key), "travel_scale", "gravity_scale"]);
    const boolKeys = new Set([...SPRING_BOOL_SPECS.map((s) => s.key), ...BUILD_SETUP_SPECS.filter((s) => s.type === "checkbox").map((s) => s.key), ...ADVANCED_SPECS.filter((s) => s.type === "checkbox").map((s) => s.key)]);
    const windKeys = new Set(WIND_SLIDERS.map(([key]) => key));

    function publicProfile(profile = active) {
      if (!profile) return null;
      return {
        id: profile.id,
        params: { ...profile.params },
        wind: { ...profile.wind },
        part_params: structuredClone(profile.part_params || {}),
        selected_part: profile.selected_part || "all",
        segments: profile.segments || 4,
        status: profile.status,
        part: profile.part,
      };
    }
    function notify(profile = active, opts = {}) {
      onChange(publicProfile(profile), opts);
    }
    function clampKnown(target, patch, allowed) {
      if (!patch || typeof patch !== "object" || Array.isArray(patch)) return;
      for (const [key, value] of Object.entries(patch)) {
        if (!allowed.has(key) || !ranges.has(key) || !Number.isFinite(Number(value))) continue;
        const [min, max] = ranges.get(key);
        target[key] = Math.max(min, Math.min(max, Number(value)));
      }
      if (target.local_range_scale !== undefined && patch.travel_scale === undefined && target.travel_scale !== undefined) {
        target.travel_scale = target.local_range_scale;
      } else if (patch.travel_scale !== undefined && patch.local_range_scale === undefined && target.travel_scale !== undefined) {
        target.local_range_scale = target.travel_scale;
      }
    }
    function defaults(profile) {
      const range = Number(profile.defaults.local_range_scale ?? profile.defaults.travel_scale ?? 1.0);
      profile.params = {
        ...profile.defaults,
        lateral_stiffness: Number(profile.defaults.lateral_stiffness ?? 1.0),
        shear_stiffness: Number(profile.defaults.shear_stiffness ?? 1.0),
        stretch_limit: Number(profile.defaults.stretch_limit ?? 1.0),
        compression_limit: Number(profile.defaults.compression_limit ?? 1.0),
        standard_use_substep: Boolean(profile.defaults.standard_use_substep ?? false),
        stretch_rigid_factor: Number(profile.defaults.stretch_rigid_factor ?? 0.0),
        stretch_use_substep: Boolean(profile.defaults.stretch_use_substep ?? false),
        bend_curvature: Number(profile.defaults.bend_curvature ?? 1.0),
        bend_flatness: Number(profile.defaults.bend_flatness ?? 0.0),
        bend_max_angle_deg: Number(profile.defaults.bend_max_angle_deg ?? 180.0),
        bend_use_substep: Boolean(profile.defaults.bend_use_substep ?? false),
        stitch_stiffness: Number(profile.defaults.stitch_stiffness ?? 0.0),
        allowed_stitch_distance: Number(profile.defaults.allowed_stitch_distance ?? 0.05),
        stitch_use_substep: Boolean(profile.defaults.stitch_use_substep ?? false),
        use_min_normal_dist: Boolean(profile.defaults.use_min_normal_dist ?? false),
        min_normal_dist: Number(profile.defaults.min_normal_dist ?? -0.04),
        use_max_normal_dist: Boolean(profile.defaults.use_max_normal_dist ?? false),
        max_normal_dist: Number(profile.defaults.max_normal_dist ?? 0.25),
        normal_stiffness: Number(profile.defaults.normal_stiffness ?? 1.0),
        local_range_max_cm: Number(profile.defaults.local_range_max_cm ?? -1.0),
        iterations: Number(profile.defaults.iterations ?? 3),
        substeps: Number(profile.defaults.substeps ?? 1),
        local_range_scale: range,
        travel_scale: range,
        wind_scale: Number(profile.defaults.wind_scale ?? 1.0),
        enabled: profile.defaults.enabled !== false,
        enable_standard: profile.defaults.enable_standard !== false,
        enable_stretch: profile.defaults.enable_stretch !== false,
        enable_bend: profile.defaults.enable_bend !== false,
        enable_stitch: Boolean(profile.defaults.enable_stitch ?? false),
        enable_local_range: profile.defaults.enable_local_range !== false,
        enable_collision: profile.defaults.enable_collision !== false,
        collision_active: Number(profile.defaults.collision_active ?? 1.0),
        pin_mode: Number(profile.defaults.pin_mode ?? 0),
        fixed_vertex_alpha: Number(profile.defaults.fixed_vertex_alpha ?? 10),
        top_pin_band: Number(profile.defaults.top_pin_band ?? 0.10),
        particle_mass: Number(profile.defaults.particle_mass ?? 15.0),
        double_sided: profile.defaults.double_sided !== false,
        dummy_bone_length: Number(profile.defaults.dummy_bone_length ?? 0.0),
        limit_angle: Number(profile.defaults.limit_angle ?? 180.0),
        use_mesh_topology: profile.defaults.use_mesh_topology !== false,
        use_substep_collidable: profile.defaults.use_substep_collidable !== false,
        use_fixed_timestep: profile.defaults.use_fixed_timestep !== false,
        teleport_velocity: Number(profile.defaults.teleport_velocity ?? 1500.0),
        reset_after_teleport: profile.defaults.reset_after_teleport !== false,
        target_framerate: Number(profile.defaults.target_framerate ?? 60.0),
        slow_motion_factor: Number(profile.defaults.slow_motion_factor ?? 1.0),
        use_blend_translation: Boolean(profile.defaults.use_blend_translation ?? false),
        min_translation_blend: Number(profile.defaults.min_translation_blend ?? 0.0),
        max_translation_blend: Number(profile.defaults.max_translation_blend ?? 1.0),
        simulation_method: Number(profile.defaults.simulation_method ?? 0),
      };
      profile.wind = { ...windDefaults };
      profile.part_params = {};
      profile.selected_part = "all";
      profile.status = "기본값";
    }

    async function restore(profile, automatic = false) {
      const request = ++profile.revision;
      let loaded = { snap: null, src: "브라우저" };
      try { loaded = await profile.store.load(); } catch {}
      if (profile.revision !== request) return publicProfile(profile);
      const snap = loaded?.snap;
      if (snap?.active_char === profile.id && snap.version === 2 && snap.ez_params && snap.wind) {
        defaults(profile);
        if (snap.ez_params.solve_stitch !== undefined && snap.ez_params.stitch_stiffness === undefined) {
          snap.ez_params.stitch_stiffness = Number(snap.ez_params.solve_stitch);
          if (snap.ez_params.enable_stitch === undefined) snap.ez_params.enable_stitch = Number(snap.ez_params.solve_stitch) > 0.001;
        }
        if (snap.ez_params.distance_max_cm !== undefined && snap.ez_params.local_range_max_cm === undefined) {
          snap.ez_params.local_range_max_cm = Number(snap.ez_params.distance_max_cm);
        }
        clampKnown(profile.params, snap.ez_params, paramKeys);
        clampKnown(profile.wind, snap.wind, windKeys);
        profile.params.enabled = snap.ez_params.enabled !== false;
        if (snap.ez_params.use_min_normal_dist !== undefined) {
          profile.params.use_min_normal_dist = Boolean(snap.ez_params.use_min_normal_dist);
        }
        if (snap.ez_params.use_max_normal_dist !== undefined) {
          profile.params.use_max_normal_dist = Boolean(snap.ez_params.use_max_normal_dist);
        }
        for (const bk of boolKeys) {
          if (snap.ez_params[bk] !== undefined) profile.params[bk] = Boolean(snap.ez_params[bk]);
        }
        for (const fk of SPRING_TOGGLE_KEYS) {
          profile.params[fk] = fk === "enable_stitch" ? Boolean(snap.ez_params[fk] ?? false) : snap.ez_params[fk] !== false;
        }
        if (snap.part_params && typeof snap.part_params === "object" && !Array.isArray(snap.part_params)) {
          profile.part_params = structuredClone(snap.part_params);
        }
        if (typeof snap.selected_part === "string" && snap.selected_part) {
          profile.selected_part = snap.selected_part;
        }
        if (snap.segments === 2 || snap.segments === 4) {
          profile.segments = snap.segments;
        }
        profile.status = `${loaded.src || "브라우저"} 로드`;
        if (profile === active) notify(profile, { full: true });
      } else if (!automatic) {
        profile.status = "저장된 상태 없음";
        if (profile === active) notify(profile, { full: false });
      }
      return publicProfile(profile);
    }

    function bind(state) {
      if (!state || !state.model || !state.tuning_defaults || typeof state.tuning_defaults !== "object") return null;
      if (active?.id === state.model) return null;
      const existing = profiles.get(state.model);
      if (existing) {
        active = existing;
        notify(active, { full: true });
        return publicProfile(active);
      }
      const profile = {
        id: state.model,
        defaults: { ...state.tuning_defaults },
        params: {},
        wind: {},
        part_params: {},
        selected_part: "all",
        segments: state.segments === 2 ? 2 : 4,
        status: "기본값",
        part: state.tuning_part || "",
        revision: 0,
        store: storage(state.model),
      };
      defaults(profile);
      profiles.set(profile.id, profile);
      active = profile;
      notify(active, { full: false });
      return restore(profile, true);
    }

    function update(patch = {}, windPatch = {}, opts = {}) {
      if (!active) return null;
      clampKnown(active.params, patch, paramKeys);
      clampKnown(active.wind, windPatch, windKeys);
      if (patch && typeof patch === "object" && patch.enabled !== undefined) {
        active.params.enabled = patch.enabled !== false;
      }
      if (patch && typeof patch === "object") {
        if (patch.use_min_normal_dist !== undefined) active.params.use_min_normal_dist = Boolean(patch.use_min_normal_dist);
        if (patch.use_max_normal_dist !== undefined) active.params.use_max_normal_dist = Boolean(patch.use_max_normal_dist);
        for (const bk of boolKeys) {
          if (patch[bk] !== undefined) active.params[bk] = Boolean(patch[bk]);
        }
        for (const fk of SPRING_TOGGLE_KEYS) {
          if (patch[fk] !== undefined) active.params[fk] = Boolean(patch[fk]);
        }
      }
      active.revision++;
      active.status = "변경됨";
      notify(active, { full: Boolean(opts.full) });
      return publicProfile(active);
    }

    function updatePart(partId, patch = {}) {
      if (!active || !partId || partId === "all") return update(patch);
      const cur = { ...(active.part_params[partId] || {}) };
      clampKnown(cur, patch, paramKeys);
      if (patch.enabled !== undefined) cur.enabled = patch.enabled !== false;
      for (const bk of boolKeys) {
        if (patch[bk] !== undefined) {
          cur[bk] = Boolean(patch[bk]);
          if (partId === "main") active.params[bk] = Boolean(patch[bk]);
        }
      }
      for (const fk of SPRING_TOGGLE_KEYS) {
        if (patch[fk] !== undefined) {
          cur[fk] = Boolean(patch[fk]);
          if (partId === "main") active.params[fk] = Boolean(patch[fk]);
        }
      }
      if (patch.use_alpha_curve !== undefined) cur.use_alpha_curve = Boolean(patch.use_alpha_curve);
      if (patch.use_min_normal_dist !== undefined) {
        cur.use_min_normal_dist = Boolean(patch.use_min_normal_dist);
        if (partId === "main") active.params.use_min_normal_dist = Boolean(patch.use_min_normal_dist);
      }
      if (patch.use_max_normal_dist !== undefined) {
        cur.use_max_normal_dist = Boolean(patch.use_max_normal_dist);
        if (partId === "main") active.params.use_max_normal_dist = Boolean(patch.use_max_normal_dist);
      }
      if (patch.alpha_curve && typeof patch.alpha_curve === "object") {
        cur.alpha_curve = sanitizeCurve(patch.alpha_curve, cur.alpha_curve || DEFAULT_PARAGON_ALPHA_CURVE);
        cur.use_alpha_curve = patch.use_alpha_curve !== false;
      }
      for (const ckey of SPRING_CURVE_KEYS) {
        if (patch[ckey] && typeof patch[ckey] === "object") {
          cur[ckey] = sanitizeSpringCurve(patch[ckey], cur[ckey] || DEFAULT_SPRING_CURVE);
        }
      }
      if (Array.isArray(patch.root_bones)) {
        cur.root_bones = patch.root_bones.map(String);
      }
      active.part_params[partId] = cur;
      if (partId === "main") {
        clampKnown(active.params, patch, paramKeys);
      }
      active.revision++;
      active.status = "변경됨";
      notify(active, { full: false, skipGlobalPush: partId !== "main" });
      return publicProfile(active);
    }

    function updateCurve(partId, curve) {
      const target = !partId || partId === "all" ? "main" : partId;
      const base = active?.part_params?.[target]?.alpha_curve || DEFAULT_PARAGON_ALPHA_CURVE;
      return updatePart(target, { alpha_curve: sanitizeCurve(curve, base), use_alpha_curve: true });
    }

    function applyPreset(presetName, partId = "all") {
      if (!active) return null;
      const preset = PARAGON_CLOTH_PRESETS[presetName];
      if (!preset) return null;
      const { wind_strength, ...clothPatch } = preset;
      const windPatch = wind_strength !== undefined ? { strength: wind_strength } : {};
      if (!partId || partId === "all") {
        return update(clothPatch, windPatch, { full: true });
      }
      if (wind_strength !== undefined) {
        clampKnown(active.wind, windPatch, windKeys);
      }
      return updatePart(partId, clothPatch);
    }

    function resetPart(partId = "all") {
      if (!active) return null;
      if (!partId || partId === "all") {
        active.revision++;
        defaults(active);
        notify(active, { full: true });
        return publicProfile(active);
      }
      delete active.part_params[partId];
      if (partId === "main") {
        const range = Number(active.defaults.local_range_scale ?? active.defaults.travel_scale ?? 1.0);
        Object.assign(active.params, {
          stiffness: active.defaults.stiffness,
          stretch_stiffness: active.defaults.stretch_stiffness,
          bend_stiffness: active.defaults.bend_stiffness,
          damping: active.defaults.damping,
          particle_friction: active.defaults.particle_friction,
          local_range_scale: range,
          travel_scale: range,
          wind_scale: 1.0,
          enable_standard: true,
          enable_stretch: true,
          enable_bend: true,
          enable_local_range: true,
          enable_collision: true,
          collision_active: 1.0,
        });
      }
      active.revision++;
      active.status = "변경됨";
      notify(active, { full: false, skipGlobalPush: true });
      return publicProfile(active);
    }

    function setSelectedPart(partId) {
      if (!active) return;
      active.selected_part = partId || "all";
    }

    function setSegments(seg) {
      if (!active || (seg !== 2 && seg !== 4)) return;
      active.segments = seg;
    }

    async function save() {
      if (!active) return null;
      const profile = active;
      const revision = ++profile.revision;
      let where = "";
      try {
        const range = Number(profile.params.local_range_scale ?? profile.params.travel_scale ?? 1.0);
        const payload = {
          version: 2,
          active_char: profile.id,
          saved_at: new Date().toISOString(),
          ez_params: { ...profile.params, local_range_scale: range, travel_scale: range },
          wind: { ...profile.wind },
          part_params: structuredClone(profile.part_params || {}),
          selected_part: profile.selected_part || "all",
          segments: profile.segments || 4,
        };
        where = await profile.store.save(payload);
      } catch {}
      if (profile.revision !== revision) return publicProfile(profile);
      profile.status = where ? `${where} 저장` : "저장 실패";
      if (active === profile) notify(profile, { full: false, skipGlobalPush: true });
      return publicProfile(profile);
    }

    function reset() {
      if (!active) return null;
      active.revision++;
      defaults(active);
      notify(active, { full: true });
      return publicProfile(active);
    }

    function clear() {
      active = null;
      notify(null, { full: false });
    }

    return {
      bind,
      current: () => publicProfile(),
      update,
      updatePart,
      updateCurve,
      applyPreset,
      resetPart,
      setSelectedPart,
      setSegments,
      save,
      load: () => active ? restore(active, false) : Promise.resolve(null),
      reset,
      clear,
    };
  }

  return {
    CHARACTERS,
    BACKGROUNDS,
    EZ_SLIDERS,
    SPRING_BOOL_SPECS,
    BUILD_SETUP_SPECS,
    ADVANCED_SPECS,
    SPRING_PROP_KEYS,
    HAIR_PHYS_SLIDERS,
    WIND_PRESETS,
    WIND_SLIDERS,
    PARAGON_SLIDERS,
    PARAGON_SLIDER_KEYS,
    SPRING_GROUPS,
    SPRING_GROUP_TOOLTIPS,
    TOOLBAR_TOOLTIPS,
    PRESET_TOOLTIPS,
    PROPERTY_TOOLTIPS,
    SPRING_TOGGLE_KEYS,
    SPRING_CURVE_KEYS,
    DEFAULT_SPRING_CURVE,
    SPRING_CURVE_PRESETS,
    PARAGON_CLOTH_PRESETS,
    DEFAULT_PARAGON_ALPHA_CURVE,
    CURVE_PRESETS,
    GRAPH_RANGE_PRESETS,
    GRAPH_POINT_COUNTS,
    curveRangeMeta,
    normToCurveY,
    formatCurveY,
    evalAlphaCurve,
    sanitizeCurve,
    resampleCurvePoints,
    setCurveRange,
    evalSpringCurve,
    sanitizeSpringCurve,
    attachTooltip,
    installTooltipController,
    buildSliderGroup,
    buildSpringGroups,
    buildBuildSetupGroup,
    buildAdvancedGroup,
    mountWind,
    toolbar,
    MIN_CHAR_COUNT: 1,
    MAX_CHAR_COUNT: 30,
    storage,
    paragonProfiles,
  };
})();
