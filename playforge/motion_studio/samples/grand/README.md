# MotionStudio Sample - Grand (HAT-Native Core + NM Demo)

`samples/grand/` is a standalone sample showcasing the **MotionStudio Core + `motion_studio_nm`** HAT-native feature set (zero demo-specific addon code), reusing the 100-clip **Hero** asset library from `samples/hero/`.

## Asset Reuse
- `.local-assets/Hero` is an NTFS junction pointing to `../hero/.local-assets/Hero` (automatically created by `Studio.bat` / `Edit.cmd`).
- `addons/motion_studio` and `addons/motion_studio_nm` are linked via `tools/link_samples_addon.py`.
- `Content/Clips/Hero.bundles.json` splits all 100 clips into `base` (44), `combat` (14), and `parkour` (42).
- Two v6 characters (paired with `Grand.st.json` / `GrandPartner.st.json` and `ragdoll_hero`):
  - `Grand.character.json` (`StreetBrawler` / `BaseExploration`)
  - `GrandPartner.character.json` (`Bladesman` / `CombatSword`)

## Features Demonstrated
1. **Locomotion & Cover Docking (`docking` generator + `probe_surface_fan`)**: `IntoCover`, `VaultWall`, and `ClimbUp` cast surface-fan raycasts via `MotionBehaviorScript` and warp smoothly into aligned contact against `GrandCourse` obstacles (`CoverWall`, `LowVaultBarrier`, `HighClimbPlatform`).
2. **Parkour & Obstacle Stage (`stages/grand/course.scn`)**: Low vault barrier (`0.85m`), high climb platform (`1.75m`), cover wall (`1.15m`), FootIK sloped ramp, and 3-step stairs.
3. **Normalized 4-Phase Cancel Window Melee (`triggerNormalized: true`)**: `MeleeKick`, `SwordAttack`, and `SwordExtend` use normalized phase windows (`0.00–0.22` Startup Dodge cancel, `0.22–0.38` Active lock, `0.38–0.65` HitConfirm/Chain, `0.65–1.00` Recovery cancel) independent of clip length and `FatigueSpeedScale`.
4. **Upper-Body Layer & Attachments**: `Ribcage` mask excluding `Neck1` (preserves Head/LookAt), `Broadsword` holstered on `SheathBack` when sheathed and mounted on `RightArmPalm` when drawn (`ragdoll_detach: true`), `Scabbard` on `SheathBack`.
5. **Powered Ragdoll, Local Chain Gain & Balance Error (`NM.PoweredDrive` + `NM.Protect`)**: Stacks `NM.PoweredDrive` (`gravityComp: 0.45`) and `NM.Protect` on `"Ragdoll"`, updates `BalanceError`, and supports `ToggleArmInjury` (`U`) to drop the `RightArmUpperarm` chain gain to `0.15`.
6. **3-Clip Pose Matching & Zero-Pop Recovery**: `RecoverFront` / `RecoverBack` use `pose_matching` across `["OutOfCover", "LandStop", "Idle"]` paired with 0.30s C2 quintic inertialization recovery blending.
7. **Multi-Character Sparring & Debug Overlays**: Load `GrandPartner.character.json` via the `Behaviors` `"+"` button for side-by-side multi-actor play with `CameraMode.TRACKING` midpoint framing, `raise_pair_events()`, and toggleable `docking_targets`, `foot_ik_contacts`, and `physics_ragdoll` viewport overlays.

## Controls (Play Mode)
- Movement: `W`/`A`/`S`/`D` (`Shift` Sprint, `Ctrl` Walk, `Alt` Crouch / Double-tap Roll, `Space` Jump / Climb)
- Camera: `C` Shoulder Swap (hold for 1st-Person), `RMB` Aim / Orbit, `1`/`2` Face View / Move
- Combat & Actions: `J` LightAttack (`MeleeKick`), `K` HeavyAttack (`SwordAttack`), `L` ChainExtend (`SwordExtend`), `E` WeaponToggle, `Q` ToggleCover (with fan-probe docking), `F` Dodge (`RunDiveRoll`), `H` Shove (`WallPush`), `R` Turn180, `G` LookAround, `T` CycleArchetype, `U` ToggleArmInjury (`RightArmUpperarm` gain `0.15`), `X` Ragdoll / Pose-Matching Recover

## Launch & Verification
- Open in Godot Editor: `Studio.bat`
- Open standalone History editor: `Edit.cmd`
- Rebuild assets & cook:
  ```powershell
  & "..\..\engine\Godot_v4.8-stable_win64_console.exe" --headless --path . -s res://tools/build_grand_demo.gd
  ```
- Run headless parity verification:
  ```powershell
  & "..\..\engine\Godot_v4.8-stable_win64_console.exe" --headless --path . -s res://tests/grand_demo_parity.gd
  ```
