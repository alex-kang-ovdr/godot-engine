@tool
extends RefCounted

# Havok Animation Studio (HAS) & Havok Animation Tool (HAT) 2015.1.0-r1
# Authoritative shortcut registry, node-type color palette, and F1 shortcut list dialog.
# Extracted directly from hkKeyboardShortcutList.Designer.cs, hkAnimationTool.xaml.cs,
# hkBehaviorEditorKbd.cs, hkBehaviorEditorMouse.cs, hkFlowViewKbd.cs, hkOrbitCamera.cs,
# hkTimelineCanvas.cs, hkPlaybackControl.cs, and hkAssetViewerKbd.cs.

const NODE_COLORS := {
	"clip": Color("#AECAE9"),
	"blend": Color("#5FABE5"),
	"layer": Color("#5FABE5"),
	"state_machine": Color("#C0EDC2"),
	"state": Color("#C0EDC2"),
	"modifier": Color("#EEC18F"),
	"modifier_generator": Color("#EEC18F"),
	"transition": Color("#F0F0F0"),
	"behavior_ref": Color("#4BD7AF"),
	"generator": Color("#F0F078"),
	"script": Color("#F0F078"),
	"event_track": Color("#B0BAC4"),
	"cursor": Color("#FDE578"),
	"cursor_drag": Color("#FDE500"),
}

const LAYOUT_PRESETS := [
	"Default",
	"Graph Editing",
	"Debug",
	"Movie",
	"Scripting",
	"Legacy",
]

const SHORTCUTS := [
	# Global / File / Edit
	{"key": "F1", "component": "Global", "action": "Keyboard Shortcuts / User Guide", "ko": "단축키 목록 열기"},
	{"key": "F11", "component": "Global", "action": "Expand / Restore 3D Viewport", "ko": "3D 뷰포트 크게 보기 토글"},
	{"key": "Shift+F11", "component": "Global", "action": "Maximize / Distraction-Free View", "ko": "모션 스튜디오 전체 크게 보기 토글"},
	{"key": "Ctrl+Shift+U", "component": "Global", "action": "UnDock / Dock to Main Viewport Tab", "ko": "에디터 메인 뷰포트 탭 UnDock(별도 창 분리) / 다시 도킹"},
	{"key": "Ctrl+N", "component": "Global", "action": "File > New Project / Map", "ko": "새 맵 생성"},
	{"key": "Ctrl+O", "component": "Global", "action": "File > Open", "ko": "작업 이력 열기"},
	{"key": "Ctrl+S", "component": "Global", "action": "File > Save Modified", "ko": "작업 이력 저장"},
	{"key": "Ctrl+Shift+S", "component": "Global", "action": "File > Save All", "ko": "맵(.scn) + 이력 저장"},
	{"key": "Ctrl+Z", "component": "Global", "action": "Edit > Undo", "ko": "실행 취소"},
	{"key": "Ctrl+Y", "component": "Global", "action": "Edit > Redo", "ko": "다시 실행"},
	{"key": "Ctrl+E", "component": "Global", "action": "Rebuild All Graphs", "ko": "전체 그래프 검증·리빌드"},
	{"key": "Ctrl+F", "component": "Global", "action": "Find / Select", "ko": "상태·전이·변수·이벤트 검색"},
	{"key": "Shift+N", "component": "Network", "action": "Network > Connect...", "ko": "로컬/리모트(MCP)/무비 연동 창"},
	{"key": "F2", "component": "Global / Graph / Tree", "action": "Rename Selected Node", "ko": "선택 노드 이름 변경"},
	{"key": "R", "component": "Global / Graph", "action": "Auto-Rename Selected Node", "ko": "바인딩 클립 기준 자동 이름 변경"},
	{"key": "Delete", "component": "Global / Graph", "action": "Remove This Use / Delete", "ko": "선택 상태/전이 삭제"},
	{"key": "Shift+Delete", "component": "Global / Graph", "action": "Force Delete Selected", "ko": "선택 노드 삭제"},
	{"key": "N", "component": "Global", "action": "Focus Review Notes", "ko": "선택 상태 리뷰 노트(#태그) 편집"},
	# Navigation
	{"key": "X", "component": "Navigation", "action": "Select Previous (Back)", "ko": "이전 선택 노드로 이동"},
	{"key": "C", "component": "Navigation", "action": "Select Parent", "ko": "상위 상태머신/루트 선택"},
	{"key": "V", "component": "Navigation", "action": "Select Next (Forward)", "ko": "다음 선택 노드로 이동"},
	{"key": "Shift+C", "component": "Navigation", "action": "Select Character", "ko": "캐릭터 도크 포커스"},
	{"key": "Shift+E", "component": "Navigation", "action": "Select First Event", "ko": "Events 도크 포커스"},
	{"key": "Shift+V", "component": "Navigation", "action": "Select First Variable", "ko": "Variables 도크 포커스"},
	# Playback & Record (hkPlaybackControl / hkVdbPlaybackHandler)
	{"key": "Space", "component": "Playback & Record", "action": "Simulate / Pause (or Movie Play / Pause)", "ko": "시뮬레이션·무비 재생/일시정지"},
	{"key": "Ctrl+Space", "component": "Playback & Record", "action": "Simulate from Root StateMachine", "ko": "루트 상태머신 리셋 후 시뮬레이션"},
	{"key": "Shift+Space", "component": "Playback & Record", "action": "Toggle Movie State (Record -> Stop & Load -> Unload)", "ko": "녹화 시작 -> 종료·무비 전환 -> 무비 해제"},
	{"key": "[", "component": "Playback & Record", "action": "Previous Frame (Step Backward)", "ko": "이전 1프레임 이동"},
	{"key": "]", "component": "Playback & Record", "action": "Next Frame (Step Forward)", "ko": "다음 1프레임 이동"},
	{"key": "Ctrl+[", "component": "Playback & Record", "action": "Go to First Frame", "ko": "첫 프레임 이동"},
	{"key": "Ctrl+]", "component": "Playback & Record", "action": "Go to Last Frame", "ko": "마지막 프레임 이동"},
	# 3D Viewport (hkOrbitCamera / hkVdbCameraHandler)
	{"key": "LMB Drag", "component": "3D Viewport", "action": "Orbit Camera (-0.005 rad/px)", "ko": "3D 카메라 궤도 회전"},
	{"key": "MMB Drag", "component": "3D Viewport", "action": "Pan Camera (0.005)", "ko": "3D 카메라 평행이동"},
	{"key": "RMB Drag", "component": "3D Viewport", "action": "Dolly / Zoom Camera (0.005)", "ko": "3D 카메라 줌/돌리"},
	{"key": "Mouse Wheel", "component": "3D Viewport", "action": "Dolly / Zoom Camera", "ko": "3D 카메라 휠 줌"},
	{"key": "W / S", "component": "3D Viewport", "action": "Move Camera Forward / Backward", "ko": "뷰포트 카메라 전진/후진 (Viewport Cam 모드)"},
	{"key": "A / D", "component": "3D Viewport", "action": "Pan Camera Left / Right", "ko": "뷰포트 카메라 좌/우 패닝"},
	{"key": "Q / Z", "component": "3D Viewport", "action": "Pan Camera Up / Down", "ko": "뷰포트 카메라 상/하 패닝"},
	{"key": "T", "component": "3D Viewport", "action": "Toggle Camera Tracking (Orbit <-> Tracking)", "ko": "캐릭터 추적 카메라 토글"},
	{"key": "Y", "component": "3D Viewport", "action": "Zoom Extents Current Character (AABB)", "ko": "현재 캐릭터 AABB 화면 맞춤"},
	# Graph View & Flow View (hkBehaviorEditorKbd / hkBehaviorEditorMouse / hkFlowViewKbd)
	{"key": "G", "component": "Graph / Flow View", "action": "Show Graph View", "ko": "상태머신 Graph View 전환"},
	{"key": "F", "component": "Graph / Flow View", "action": "Show Flow View", "ko": "노드 트리 Flow View 전환"},
	{"key": "Shift+F", "component": "Graph / Flow View", "action": "Make Selected Flow View Root", "ko": "선택 상태를 Flow View 루트로 표시"},
	{"key": "Ctrl+A", "component": "Graph View", "action": "Select All States & Transitions", "ko": "모든 상태 및 전이 선택"},
	{"key": "Shift+A", "component": "Graph View", "action": "Select All States", "ko": "모든 상태만 선택"},
	{"key": "Ctrl+Shift+A", "component": "Graph View", "action": "Select All Transitions", "ko": "모든 전이 선택"},
	{"key": "Shift+Z", "component": "Graph / Flow View", "action": "Zoom Extents All", "ko": "그래프 전체 보기"},
	{"key": "Ctrl+Shift+Z", "component": "Graph / Flow View", "action": "Zoom Extents Selected (Alt+Z in FlowView)", "ko": "선택 노드 맞춤 보기"},
	{"key": "Ctrl+RMB", "component": "Graph View", "action": "Add Empty State at Cursor", "ko": "커서 위치에 즉시 빈 상태 추가"},
	{"key": "Alt+RMB", "component": "Graph View", "action": "Zoom Extents All", "ko": "그래프 전체 맞춤"},
	{"key": "Shift+LMB", "component": "Graph View", "action": "Live Raise Event on State / Transition", "ko": "시뮬레이션 중 상태/전이 이벤트 실시간 발화"},
	{"key": "Double-Click", "component": "Graph View", "action": "Drill Down Child Generator / Focus Scratchpad", "ko": "하위 클립·블렌드 드릴다운 / 속성 편집"},
	{"key": "Ctrl+Double-Click", "component": "Graph View", "action": "Open / Focus Scratchpad", "ko": "Scratchpad 속성 패널 열기"},
	{"key": "LMB Drag Edge", "component": "Graph View", "action": "Create / Rewire Transition", "ko": "포트 드래그로 전이 생성·재연결"},
	{"key": "MMB / RMB Drag", "component": "Graph / Flow View", "action": "Pan / Zoom Canvas", "ko": "캔버스 패닝·줌"},
	# Timeline (hkTimelineCanvas / hkPanZoomCanvas)
	{"key": "LMB Click/Drag", "component": "Timeline", "action": "Scrub Yellow Frame Cursor", "ko": "현재 프레임 커서 스크럽 (3D 포즈 실시간 반영)"},
	{"key": "MMB Drag", "component": "Timeline", "action": "Pan Timeline X / Y", "ko": "타임라인 X/Y 패닝"},
	{"key": "RMB Drag", "component": "Timeline", "action": "Zoom Timeline X / Y about Anchor", "ko": "타임라인 X/Y 줌"},
	{"key": "Mouse Wheel", "component": "Timeline", "action": "Zoom Timeline X about Mouse", "ko": "타임라인 마우스 기준 X 줌"},
	# Asset / Scene Tree (hkAssetViewerKbd)
	{"key": "0 - 9 / `", "component": "Asset View", "action": "Expand / Collapse Hierarchy to Depth N", "ko": "장면 트리 계층 깊이 N 펼치기/접기"},
	{"key": "F3", "component": "Asset View", "action": "Re-Sort Current Branch", "ko": "장면 트리 현재 분기 정렬"},
]

static func find_shortcut(key_combo: String) -> Dictionary:
	for item in SHORTCUTS:
		if item.key == key_combo:
			return item
	return {}

static func show_dialog(parent: Node) -> AcceptDialog:
	var existing := parent.get_node_or_null("HatShortcutDialog") as AcceptDialog
	if is_instance_valid(existing):
		existing.popup_centered_clamped(Vector2i(860, 620), 0.92)
		return existing
	var dialog := AcceptDialog.new()
	dialog.name = "HatShortcutDialog"
	dialog.title = "MotionStudio  ·  Keyboard Shortcuts & Controls (F1)"
	dialog.ok_button_text = "닫기"
	parent.add_child(dialog)

	var root := VBoxContainer.new()
	root.custom_minimum_size = Vector2(820, 540)
	root.add_theme_constant_override("separation", 8)
	dialog.add_child(root)

	var header := Label.new()
	header.text = "HAS / HAT 2015.1.0-r1 공식 단축키 및 마우스 조작 1:1 매핑 (%d개 항목)" % SHORTCUTS.size()
	header.add_theme_color_override("font_color", Color("74e8c9"))
	header.add_theme_font_size_override("font_size", 15)
	root.add_child(header)

	var filter_row := HBoxContainer.new()
	filter_row.add_theme_constant_override("separation", 8)
	root.add_child(filter_row)

	var search := LineEdit.new()
	search.placeholder_text = "단축키, UI 영역 또는 기능 검색..."
	search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	filter_row.add_child(search)

	var category := OptionButton.new()
	category.add_item("전체 영역 (All)")
	var seen_cats := {}
	for entry in SHORTCUTS:
		var comp: String = entry.component
		if not seen_cats.has(comp):
			seen_cats[comp] = true
			category.add_item(comp)
	filter_row.add_child(category)

	var tree := Tree.new()
	tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tree.columns = 4
	tree.column_titles_visible = true
	tree.hide_root = true
	tree.set_column_title(0, "Shortcut / Mouse")
	tree.set_column_title(1, "UI Component")
	tree.set_column_title(2, "HAT 2015.1 Function")
	tree.set_column_title(3, "MotionStudio 동작")
	tree.set_column_expand(0, false)
	tree.set_column_custom_minimum_width(0, 140)
	tree.set_column_expand(1, false)
	tree.set_column_custom_minimum_width(1, 145)
	tree.set_column_expand(2, true)
	tree.set_column_expand(3, true)
	root.add_child(tree)

	var populate := func():
		tree.clear()
		var root_item := tree.create_item()
		var q := search.text.strip_edges().to_lower()
		var cat := "" if category.selected <= 0 else category.get_item_text(category.selected)
		for entry in SHORTCUTS:
			if cat != "" and entry.component != cat:
				continue
			if q != "":
				var blob: String = (str(entry.key) + " " + str(entry.component) + " " + str(entry.action) + " " + str(entry.ko)).to_lower()
				if not blob.contains(q):
					continue
			var row := tree.create_item(root_item)
			row.set_text(0, entry.key)
			row.set_custom_color(0, Color("fde578"))
			row.set_text(1, entry.component)
			row.set_custom_color(1, Color("8cc8f0"))
			row.set_text(2, entry.action)
			row.set_text(3, entry.ko)

	search.text_changed.connect(func(_t): populate.call())
	category.item_selected.connect(func(_i): populate.call())
	populate.call()

	dialog.visibility_changed.connect(func():
		if not dialog.visible:
			dialog.queue_free())
	dialog.popup_centered_clamped(Vector2i(860, 620), 0.92)
	return dialog
