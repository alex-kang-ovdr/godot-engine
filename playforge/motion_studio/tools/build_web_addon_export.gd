extends SceneTree

# Builds pure Godot 4.8 WebGL2 WASM MotionStudio Addon bundle in res://test-results/MotionStudio-Web/
# Uses PCKPacker with minimal Godot canvas host HTML (NO web_studio/custom HTML UI).

func _initialize():
	build.call_deferred()

func _collect_files(res_dir: String, exts: Array, out: Array):
	var abs_dir := ProjectSettings.globalize_path(res_dir)
	if not DirAccess.dir_exists_absolute(abs_dir):
		return
	for d in DirAccess.get_directories_at(abs_dir):
		if d.begins_with("."):
			continue
		_collect_files(res_dir.path_join(d), exts, out)
	for f in DirAccess.get_files_at(abs_dir):
		if f.ends_with(".uid") or f.ends_with(".import") or f.ends_with(".tmp"):
			continue
		if exts.is_empty() or exts.any(func(e): return f.ends_with(e)):
			out.append(res_dir.path_join(f))

func build():
	var out_dir := ProjectSettings.globalize_path("res://test-results/MotionStudio-Web")
	var src_web := ProjectSettings.globalize_path("res://test-results/RallyOn-Web")
	DirAccess.make_dir_recursive_absolute(out_dir)
	DirAccess.make_dir_recursive_absolute(out_dir.path_join("evidence"))

	# Copy Godot 4.8 WebGL2 runtime binaries from RallyOn-Web
	for fname in ["godot.js", "godot.wasm", "godot.audio.worklet.js", "godot.audio.position.worklet.js"]:
		var sp := src_web.path_join(fname)
		if not FileAccess.file_exists(sp):
			printerr("Missing Godot Web runtime file: ", sp)
			quit(1)
			return
		var bytes := FileAccess.get_file_as_bytes(sp)
		var outf := FileAccess.open(out_dir.path_join(fname), FileAccess.WRITE)
		outf.store_buffer(bytes)
		outf.close()

	# Prepare web project.godot with main_scene pointing to web_addon_harness.tscn
	var tmp_proj := out_dir.path_join("web_project.godot.tmp")
	var orig_proj := FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://project.godot"))
	var web_proj := orig_proj.replace("res://examples/tennis/main.tscn", "res://tools/web_addon_harness.tscn")
	var pf := FileAccess.open(tmp_proj, FileAccess.WRITE)
	pf.store_string(web_proj)
	pf.close()

	var pck_path := out_dir.path_join("godot.pck")
	var packer := PCKPacker.new()
	if packer.pck_start(pck_path) != OK:
		printerr("PCKPacker start failed")
		quit(1)
		return
	packer.add_file("res://project.godot", tmp_proj)

	var files: Array = [
		"res://tools/web_addon_harness.gd",
		"res://tools/web_addon_harness.tscn",
		"res://Maps/History/RallyPlayer.json",
		"res://Content/Layouts/Orcs_Captain.layout.json",
		"res://.cooked/deploy_manifest.res",
	]
	_collect_files("res://addons", [".gd", ".tscn", ".cfg"], files)
	_collect_files("res://runtime", [".gd"], files)
	_collect_files("res://scripts", [".gd"], files)
	_collect_files("res://.local-assets/RallyPlayer", [".json", ".tracks", ".png", ".glb", ".wav"], files)

	var added := {}
	for res_p in files:
		if added.has(res_p):
			continue
		added[res_p] = true
		var abs_p := ProjectSettings.globalize_path(res_p)
		if FileAccess.file_exists(abs_p):
			packer.add_file(res_p, abs_p)

	if packer.flush(true) != OK:
		printerr("PCKPacker flush failed")
		quit(1)
		return
	DirAccess.remove_absolute(tmp_proj)

	var pck_size := FileAccess.get_file_as_bytes(pck_path).size()
	var html := """<!doctype html>
<html lang="ko">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1" />
  <title>Godot 4.8 WebGL2 · MotionStudio Addon</title>
  <style>
    html,body{margin:0;height:100%;background:#0a1019;overflow:hidden;color:#e5effa;font:12px system-ui,sans-serif}
    #canvas{display:block;width:100vw;height:100vh;outline:none}
    #boot{position:fixed;top:8px;left:50%;transform:translateX(-50%);padding:4px 12px;border-radius:999px;background:#132033;border:1px solid #4bd7af;z-index:5}
    #boot[hidden]{display:none}
  </style>
</head>
<body>
  <div id="boot">Godot 4.8 WebGL2 WASM 로딩 중...</div>
  <canvas id="canvas" tabindex="0"></canvas>
  <script src="godot.js"></script>
  <script>
  (async function() {
    const boot = document.getElementById('boot');
    const canvas = document.getElementById('canvas');
    const wasmBytes = (await fetch('godot.wasm', {method:'HEAD'}).catch(()=>null))?.headers?.get('content-length');
    const engine = new Engine({
      canvas,
      executable: 'godot',
      mainPack: 'godot.pck',
      canvasResizePolicy: 2,
      focusCanvas: true,
      fileSizes: { 'godot.wasm': Number(wasmBytes || 0), 'godot.pck': __PCK_SIZE__ },
      onPrint: (text) => {
        console.log('[Godot]', text);
        const s = String(text);
        if (s.includes('WEB_GODOT_ADDON_LOCK_PASS')) window.__webGodotPass = true;
        if (s.includes('WEB_SPLIT_PCK_STREAM_PASS')) {
          window.__webSplitPckPass = true;
          window.__webSplitPckLine = s;
        }
      },
      onPrintError: (text) => { console.error('[GodotErr]', text); (window.__webGodotErrors ||= []).push(String(text)); },
    });
    await engine.startGame();
    boot.hidden = true;
    canvas.focus();
  })();
  </script>
</body>
</html>
""".replace("__PCK_SIZE__", str(pck_size))
	var hf := FileAccess.open(out_dir.path_join("index.html"), FileAccess.WRITE)
	hf.store_string(html)
	hf.close()

	print("WEB_ADDON_EXPORT_READY pck_bytes=", pck_size, " packed_files=", added.size())
	quit(0)
