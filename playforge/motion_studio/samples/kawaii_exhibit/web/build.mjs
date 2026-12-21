import { spawnSync } from 'node:child_process';
import {
  copyFileSync,
  renameSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  rmSync,
  statSync,
  writeFileSync,
} from 'node:fs';
import { gzipSync } from 'node:zlib';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const scriptDir = dirname(fileURLToPath(import.meta.url));
const addonDir = resolve(scriptDir, '..');
const projectRoot = resolve(addonDir, '..', '..');
const localDir = join(projectRoot, 'local');
const outputDir = join(localDir, 'kawaii-web');
const logsDir = join(localDir, 'test-results');
const logPath = join(logsDir, 'kawaii-web-build.log');
const godotBin = process.env.GODOT_BIN || 'D:/Github/GoDotProjects/Godot_v4.7.2-stable_win64.exe';
const addonRelative = 'addons/motion_studio_kawaii';
const stagedAddon = (stageDir) => join(stageDir, addonRelative);
const logLines = [];

function log(message) {
  const line = `${new Date().toISOString()} ${message}`;
  logLines.push(line);
  console.log(message);
}

function saveLog() {
  mkdirSync(logsDir, { recursive: true });
  writeFileSync(logPath, `${logLines.join('\n')}\n`, 'utf8');
}

function runGodot(args, label) {
  log(`RUN ${label}: ${godotBin} ${args.join(' ')}`);
  const result = spawnSync(godotBin, args, {
    cwd: projectRoot,
    encoding: 'utf8',
    windowsHide: true,
    maxBuffer: 32 * 1024 * 1024,
  });
  const stdout = result.stdout || '';
  const stderr = result.stderr || '';
  if (stdout) log(`STDOUT ${label}\n${stdout.trimEnd()}`);
  if (stderr) log(`STDERR ${label}\n${stderr.trimEnd()}`);
  if (result.error) throw new Error(`${label}: failed to start Godot: ${result.error.message}`);
  if (result.status !== 0) throw new Error(`${label}: Godot exited with status ${result.status}${result.signal ? ` (${result.signal})` : ''}`);
  const combined = `${stdout}\n${stderr}`;
  const fatal = combined.match(/^.*(?:SCRIPT ERROR|Parse Error|ERROR:|Failed to load).*/im);
  if (fatal) throw new Error(`${label}: Godot reported an error: ${fatal[0].trim()}`);
}

function copyGdFiles(sourceDir, destinationDir, requiredNames = []) {
  if (!existsSync(sourceDir)) throw new Error(`Missing staging source directory: ${sourceDir}`);
  mkdirSync(destinationDir, { recursive: true });
  const names = readdirSync(sourceDir, { withFileTypes: true })
    .filter((entry) => entry.isFile() && entry.name.endsWith('.gd'))
    .map((entry) => entry.name)
    .sort();
  for (const name of requiredNames) {
    if (!names.includes(name)) throw new Error(`Required staging source is missing: ${join(sourceDir, name)}`);
  }
  const selected = requiredNames.length ? requiredNames : names;
  for (const name of selected) copyFileSync(join(sourceDir, name), join(destinationDir, name));
  return selected.length;
}

function writeStageProject(stageDir) {
  const text = `config_version=5

[application]
config/name="Motion Studio Kawaii Web"
run/main_scene="res://${addonRelative}/web/main.tscn"
config/features=PackedStringArray("4.7", "GL Compatibility")

[display]
window/size/viewport_width=1100
window/size/viewport_height=540
window/stretch/mode="disabled"

[rendering]
renderer/rendering_method="gl_compatibility"
environment/defaults/default_clear_color=Color(0.0784314, 0.1058824, 0.1882353, 1)
anti_aliasing/quality/msaa_3d=2
`;
  writeFileSync(join(stageDir, 'project.godot'), text, 'utf8');
  writeFileSync(join(stageDir, 'export_presets.cfg'), `[preset.0]
name="Web"
platform="Web"
runnable=true
dedicated_server=false
custom_features=""
export_filter="all_resources"
include_filter="local/kawaii-map/*.bytes,local/kawaii-map/gallery.json,local/kawaii-map/*/graph.modifiers.json,local/kawaii-map/*/graph.st.json"
exclude_filter=""
export_path=""
patches=PackedStringArray()
encryption_include_filters=""
encryption_exclude_filters=""
seed=0
encrypt_pck=false
encrypt_directory=false

[preset.0.options]
custom_template/debug=""
custom_template/release=""
variant/extensions_support=false
variant/thread_support=false
vram_texture_compression/for_desktop=true
vram_texture_compression/for_mobile=false
html/export_icon=false
html/custom_html_shell=""
html/head_include=""
html/canvas_resize_policy=0
html/focus_canvas_on_start=false
progressive_web_app/enabled=false
` , 'utf8');
}

function stageProject(stageDir) {
  const targetAddon = stagedAddon(stageDir);
  mkdirSync(targetAddon, { recursive: true });
  const runtimeCount = copyGdFiles(join(addonDir, 'runtime'), join(targetAddon, 'runtime'));
  const demoCount = copyGdFiles(join(addonDir, 'demo'), join(targetAddon, 'demo'), ['subject.gd', 'overlay.gd']);
  const webCount = copyGdFiles(scriptDir, join(targetAddon, 'web'), [
    'exhibit.gd', 'gallery.gd', 'gallery_subject.gd', 'main.gd',
  ]);
  const mainScene = join(scriptDir, 'main.tscn');
  if (!existsSync(mainScene)) throw new Error(`Required staging source is missing: ${mainScene}`);
  copyFileSync(mainScene, join(targetAddon, 'web', 'main.tscn'));
  const mapDir = join(stageDir, 'local', 'kawaii-map');
  mkdirSync(mapDir, {recursive:true});
  const props = ['Pedestal', 'BoardFrame', 'Placard_176', 'Placard_230', 'Placard_280'];
  for (const file of ['gallery.json', 'Chain.bytes', 'SkirtFinal.bytes', ...props.map(p => 'SM_KPS_' + p + '.bytes')]) {
    copyFileSync(join(localDir, 'kawaii-map', file), join(mapDir, file));
  }
  for (const name of ['GrayChan', 'Kano']) {
    mkdirSync(join(mapDir, name), { recursive: true });
    for (const file of [name + '.bytes', name + '/graph.modifiers.json', name + '/graph.st.json']) {
      const input = join(localDir, 'kawaii-map', file);
      if (!existsSync(input)) throw Error('Run prepare-models.mjs and prepare-graphs.mjs first: ' + file);
      copyFileSync(input, join(mapDir, file));
    }
  }
  writeStageProject(stageDir);
  log(`STAGE ${targetAddon}: runtime=${runtimeCount}, demo=${demoCount}, web=${webCount + 1}; copied .gd files without UID sidecars`);
}

function validateAndCompress(outputDir) {
  const extensions = ['wasm', 'js', 'pck'];
  const sizes = {};
  for (const extension of extensions) {
    const file = join(outputDir, `kawaii.${extension}`);
    if (!existsSync(file)) throw new Error(`Web export is missing ${file}`);
    const size = statSync(file).size;
    if (size <= 0) throw new Error(`Web export file is empty: ${file}`);
    sizes[extension] = size;
    const compressed = gzipSync(readFileSync(file), { level: 6 });
    writeFileSync(`${file}.gz`, compressed);
    if (statSync(`${file}.gz`).size <= 0) throw new Error(`gzip output is empty: ${file}.gz`);
  }
  const htmlFile = join(outputDir, 'kawaii.html');
  if (!existsSync(htmlFile) || statSync(htmlFile).size <= 0) throw new Error(`Web export is missing/empty: ${htmlFile}`);
  for (const extension of ['wasm', 'js', 'pck']) {
    const plain = sizes[extension];
    const zipped = statSync(join(outputDir, `kawaii.${extension}.gz`)).size;
    log(`OUTPUT kawaii.${extension}: ${plain} bytes (${(plain / 1048576).toFixed(2)} MiB), gzip ${zipped} bytes`);
  }
  log(`OUTPUT kawaii.html: ${statSync(htmlFile).size} bytes`);
}

function main() {
  let stageDir;
  try {
    mkdirSync(localDir, { recursive: true });
    mkdirSync(outputDir, { recursive: true });
    stageDir = mkdtempSync(join(localDir, 'kawaii-web-stage-'));
    const pending = join(stageDir, '.export');
    mkdirSync(pending);
    log(`BUILD root=${projectRoot}`);
    log(`GODOT ${godotBin}`);
    stageProject(stageDir);
    runGodot(['--headless', '--path', stageDir, '--editor', '--import', '--quit'], 'import');
    runGodot(['--headless', '--path', stageDir, '--export-release', 'Web', join(pending, 'kawaii.html')], 'export-release');
    validateAndCompress(pending);
    for (const file of readdirSync(pending)) {
      const from = join(pending, file);
      const to = join(outputDir, file);
      // A running Windows server may still have the unchanged engine open.
      if (existsSync(to) && statSync(from).size === statSync(to).size &&
          readFileSync(from).equals(readFileSync(to))) continue;
      renameSync(from, to);
    }
    log(`PASS Web export: ${outputDir}`);
  } catch (error) {
    log(`FAIL ${error.stack || error.message || String(error)}`);
    process.exitCode = 1;
  } finally {
    if (stageDir && stageDir.startsWith(localDir) && existsSync(stageDir)) {
      rmSync(stageDir, { recursive: true, force: true });
      log('CLEAN temporary local staging directory');
    }
    log(`LOG ${logPath}`);
    saveLog();
  }
}

main();
