# PhysicsTests 4-Engine x64 Benchmark Suite

Modernized VS2022 x64 benchmark harness integrating the 75 standard scenarios from `D:\HavokSDK\PhysicsTests` (`App_Testsuite` + `Lib_Framework`) across 4 physics engines:

| Engine ID | Description | Threading | Build Flags / Optimizations |
|---|---|---|---|
| `havok2025` | **Havok Physics 2025.1.1 r1 (`hknp`)** | 1T / MT (`hknpTaskGraph` + `hkDefaultTaskQueue`) | VS2022 x64 Release, `SOLVER_TYPE_4ITERS_MEDIUM` |
| `jolt-forge` | **Jolt Physics (`Godot-Refactoring` `b78c4070` / `Godot-Refactoring-Physics` `2ae083f3`, Stage 3–6)** | 1T (`JobSystemSingleThreaded`) / MT (`JobSystemThreadPool`) | `/arch:AVX2`, Stage 3 (4B octahedral GSK mode 2), Stage 4B (64-bit 63-color `LargeIslandSplitter` + `cBatchSize=64`, analytical 15-axis rounded-box SAT, L2 `SortContacts`), Stage 5 (spin-backoff, solver L2/L3 prefetch, 256-bucket MSD Radix `SortContacts`, direct Box SAT, 2-hop partial sleep), Stage 6 (6A TLS 67KB collector & batched pair-queue, 6B precomputed shrunk + 8-wide AVX2 SoA `ConvexHullShape`, 6C analytical primitive colliders & sqrt-free Box SAT edges, 6D lazy TLS `MeshShape` BVH, 6E compact sequential packed velocity solver, 6F templated fast position solver) |
| `jolt-stock` | **Jolt Physics (Godot 4.7.2 Stock `ed003ce5`)** | 1T / MT | Default x64 SSE2 (no `/arch:AVX2`, no Stage 3–6 patches) |
| `bullet276` | **Bullet 2.76** (`D:\HavokSDK\PhysicsTests\Externals\Bullet\bullet-2.76`) | 1T (`btDbvtBroadphase` + `btSequentialImpulseConstraintSolver`) | VS2022 x64 Release |

## Architecture (Dual-Jolt Isolation)

Both `jolt-stock` (`ed003ce5`) and `jolt-forge` (`c1469f4b`) share identical `JPH::*` symbols. To run both side-by-side inside one executable (both headless CLI and interactive OpenGL GUI switching via `F2`/`F3`), each commit is extracted read-only via `git archive` and compiled into its own DLL (`pb_jolt_stock.dll`, `pb_jolt_forge.dll`) behind a thin C-ABI factory (`src/pbJoltBridge.h`).

External SDKs (`D:\HavokSDK\PhysicsTests`, `D:\HavokSDK\hk2025_1_1_r1`) and `D:\Github\GoDotProjects\godot-engine` are referenced read-only at build time and are never modified or committed.

## Build

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File HavokProfile\physics_tests\build.ps1
```

Optional overrides: `-PhysicsTestsRoot`, `-HavokRoot`, `-GodotEngineRepo`, `-JoltStockCommit`, `-JoltForgeCommit`, `-UseWorkingTree`, `-ForgeOnly`, `-ForceRebuildLibs`.

## Run Benchmarks (Headless CLI)

```powershell
# Full 75-benchmark suite (1T single P-core 0x40 + 4T homogeneous 4 P-cores 0x3C0 + 18-demo 5-stage ablation, 3-repeat median)
powershell -NoProfile -ExecutionPolicy Bypass -File HavokProfile\physics_tests\run_benchmark.ps1 -Suite all -Repeats 3

# Single-suite or custom CLI invocation
HavokProfile\physics_tests\bin\PhysicsBench_x64.exe --list
HavokProfile\physics_tests\bin\PhysicsBench_x64.exe --headless --engines havok2025,jolt-forge,jolt-stock,bullet276 --threads 1 --affinity 0x40 --repeats 3 --median-repeats --demos all --csv results\custom.csv
HavokProfile\physics_tests\bin\PhysicsBench_x64.exe --headless --verify --engines all --threads 1 --affinity 0x40 --max-frames 120 --demos 0,13,17,20,34,40,41,45,47,55,62,67
```

## Interactive OpenGL 4-Engine GUI

Run `Run_PhysicsTests_GUI.bat` (or `bin\PhysicsBench_x64.exe`):
- `F1`: Havok 2025.1.1 (`hknp`)
- `F2`: Jolt Physics (`Godot-Refactoring` `b78c4070`, Stage 3–6)
- `F3`: Jolt Physics (Godot 4.7.2 Stock `ed003ce5`)
- `F4`: Bullet 2.76
- `1`–`8`: Thread count
- `Up`/`Down`/`Left`/`Right`: Switch demos (`0..74`)
- `R`: Reset, `P`: Pause/Resume, `Space`: Single-step when paused

## Live 3D Web Runner (All 75 Demos + Side-by-Side Comparison)

Streams real-time 3D geometry & per-step telemetry from the headless native worker (`bin\PhysicsWebWorker_x64.exe`) over a zero-dependency Node.js 24 WebSocket server (`web_server.mjs`) to a browser WebGL2 instanced renderer (`web/index.html`) for desktop and mobile (LTE/5G via `cloudflared`).

- Supports **Side-by-Side Compare** and **Single View** across all 75 original `PhysicsTests` demos:
  - `Jolt Stock (ed003ce5)` vs `Jolt Forge Stage 6 (b78c4070)`
  - `Havok 2025.1.1 r1` vs `Jolt Forge Stage 6`
  - Live Jolt ablation comparison: `Stage 3` / `Stage 4B` / `Stage 5` vs `Stage 6`
  - `Bullet 2.76` vs `Jolt Forge Stage 6`
- Unified routes on port `18140`: `/` (Live 3D Runner), `/dashboard` (75-demo benchmark report with per-demo `▶ 3D비교` deep-links), `/lecture` (optimization lecture note).

```powershell
# Start local server (builds PhysicsWebWorker_x64.exe automatically if missing)
HavokProfile\physics_tests\Run_PhysicsTests_Web.bat 18140

# Expose via external HTTPS/WSS tunnel for mobile/remote access
artifacts\local-runtime\cloudflared\cloudflared.exe tunnel --url http://127.0.0.1:18140 --no-autoupdate
```
