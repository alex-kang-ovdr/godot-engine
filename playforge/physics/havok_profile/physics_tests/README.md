# PhysicsTests 4-Engine x64 Benchmark Suite

Modernized VS2022 x64 benchmark harness integrating the 75 standard scenarios from `D:\HavokSDK\PhysicsTests` (`App_Testsuite` + `Lib_Framework`) across 4 physics engines:

| Engine ID | Description | Threading | Build Flags / Optimizations |
|---|---|---|---|
| `havok2025` | **Havok Physics 2025.1.1 r1 (`hknp`)** | 1T / MT (`hknpTaskGraph` + `hkDefaultTaskQueue`) | VS2022 x64 Release, `SOLVER_TYPE_4ITERS_MEDIUM` |
| `jolt-forge` | **Jolt Physics (`Forge-Refactoring-Physics` `c5d16751`)** | 1T (`JobSystemSingleThreaded`) / MT (`JobSystemThreadPool`) | `/arch:AVX2`, Stage 3 4B octahedral GSK warm-start (mode 2), Stage 4B (`LargeIslandSplitter` 64-bit 63-color + `cBatchSize=64`, analytical 15-axis rounded-box SAT `sCollideBoxVsBox`, L2 Schwartzian `SortContacts`) |
| `jolt-stock` | **Jolt Physics (Godot 4.7.2 Stock `ed003ce5`)** | 1T / MT | Default x64 SSE2 (no `/arch:AVX2`, no Stage 3/4/4B patches) |
| `bullet276` | **Bullet 2.76** (`D:\HavokSDK\PhysicsTests\Externals\Bullet\bullet-2.76`) | 1T (`btDbvtBroadphase` + `btSequentialImpulseConstraintSolver`) | VS2022 x64 Release |

## Architecture (Dual-Jolt Isolation)

Both `jolt-stock` (`ed003ce5`) and `jolt-forge` (`c5d16751`) share identical `JPH::*` symbols. To run both side-by-side inside one executable (both headless CLI and interactive OpenGL GUI switching via `F2`/`F3`), each commit is extracted read-only via `git archive` and compiled into its own DLL (`pb_jolt_stock.dll`, `pb_jolt_forge.dll`) behind a thin C-ABI factory (`src/pbJoltBridge.h`).

External SDKs (`D:\HavokSDK\PhysicsTests`, `D:\HavokSDK\hk2025_1_1_r1`) and `D:\Github\GoDotProjects\godot-engine` are referenced read-only at build time and are never modified or committed.

## Build

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File HavokProfile\physics_tests\build.ps1
```

Optional overrides: `-PhysicsTestsRoot`, `-HavokRoot`, `-GodotEngineRepo`, `-JoltStockCommit`, `-JoltForgeCommit`, `-ForceRebuildLibs`.

## Run Benchmarks (Headless CLI)

```powershell
# Full 75-benchmark suite (1T single P-core 0x40 + 4T homogeneous 4 P-cores 0x3C0 + Stage 3/4B ablation, 3-repeat median)
powershell -NoProfile -ExecutionPolicy Bypass -File HavokProfile\physics_tests\run_benchmark.ps1 -Suite all -Repeats 3

# Single-suite or custom CLI invocation
HavokProfile\physics_tests\bin\PhysicsBench_x64.exe --list
HavokProfile\physics_tests\bin\PhysicsBench_x64.exe --headless --engines havok2025,jolt-forge,jolt-stock,bullet276 --threads 1 --affinity 0x40 --repeats 3 --median-repeats --demos all --csv results\custom.csv
HavokProfile\physics_tests\bin\PhysicsBench_x64.exe --headless --verify --engines all --threads 1 --affinity 0x40 --max-frames 120 --demos 0,13,17,34,41,55
```

## Interactive OpenGL 4-Engine GUI

Run `Run_PhysicsTests_GUI.bat` (or `bin\PhysicsBench_x64.exe`):
- `F1`: Havok 2025.1.1 (`hknp`)
- `F2`: Jolt Physics (`Forge-Refactoring-Physics` `c5d16751`)
- `F3`: Jolt Physics (Godot 4.7.2 Stock `ed003ce5`)
- `F4`: Bullet 2.76
- `1`–`8`: Thread count
- `Up`/`Down`/`Left`/`Right`: Switch demos (`0..74`)
- `R`: Reset, `P`: Pause/Resume, `Space`: Single-step when paused
