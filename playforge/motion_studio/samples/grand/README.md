# MotionStudio Sample - Grand (GTA-Level HAT-Native Core + NM Demo)

`samples/grand/` is a standalone sample showcasing the **MotionStudio Core + `motion_studio_nm`** HAT-native feature set (zero demo-specific addon code), reusing the 100-clip **Hero** asset library from `samples/hero/`.

## Asset Reuse
- `.local-assets/Hero` is an NTFS junction pointing to `../hero/.local-assets/Hero` (automatically created by `Studio.bat` / `Edit.cmd` / `Play_Grand_GTA_Arena.bat`).
- `addons/motion_studio` and `addons/motion_studio_nm` are linked via `tools/link_samples_addon.py`.
- `Content/Clips/Hero.bundles.json` splits all 100 clips into `base` (44), `combat` (14), and `parkour` (42).
- Two v6 characters (paired with `Grand.st.json` / `GrandPartner.st.json` and `ragdoll_hero`):
  - `Grand.character.json` (`StreetBrawler` / `BaseExploration`)
  - `GrandPartner.character.json` (`Bladesman` / `CombatSword`)

## Features Demonstrated
1. **Back-to-Wall Cover Docking (`docking` generator + `probe_surface_fan`)**: `IntoCover`, `VaultWall`, and `ClimbUp` cast surface-fan raycasts via `MotionBehaviorScript` and warp smoothly into aligned contact against `GrandCourse` obstacles (`CoverWall`, `LowVaultBarrier`, `HighClimbPlatform`), preserving outward chest-facing (`orbit` + `heading` synced with docking target).
2. **Parkour & Obstacle Stage (`stages/grand/course.scn`)**: Low vault barrier (`0.85m`), high climb platform (`1.75m`), cover wall (`1.15m`), FootIK sloped ramp, and 3-step stairs.
3. **Normalized 4-Phase Cancel Window Melee (`triggerNormalized: true`)**: `MeleeKick`, `SwordAttack`, and `SwordExtend` use normalized phase windows (`0.00–0.22` Startup Dodge cancel, `0.22–0.38` Active lock, `0.38–0.65` HitConfirm/Chain, `0.65–1.00` Recovery cancel) with `Broadsword` aligned cleanly inside `RightArmPalm`.
4. **GTA-Style Combat Hit Reactions**: Real melee hit detection drains `HP`, drives `HitStaggerLight` / `HitStaggerHeavy` knockback recoil, and triggers directional Euphoria ragdoll knockdowns (`NM.PoweredDrive` + `NM.Protect`, `RightArmUpperarm` injury gain `0.15`, `BalanceError`).
5. **Overhead Lift, Carry & Vault-Wall Throw**: `PickupBody` (`V`) raises both arms via Hand IK and lifts a downed ragdoll overhead (dangling limbs free); `CarryWalk` carries the body toward `LowVaultBarrier`; `ThrowBody` (`B`) launches all 14 ragdoll bodies over/into the barrier before recovering via 3-clip `pose_matching` + 0.30s C2 quintic blending.
6. **Autonomous Player Bot vs NPC AI**: Toggle live AI combat with `N` (`ToggleBotDemo`), or launch directly with `Play_Grand_GTA_Arena.bat`. Includes head-on spacing, circle-strafing, low-stamina cover retreats, melee dodge rolls, 4-phase chains, and overhead lift-and-throw finishers.

## Controls (Play Mode)
- Movement: `W`/`A`/`S`/`D` (`Shift` Sprint, `Ctrl` Walk, `Alt` Crouch / Double-tap Roll, `Space` Jump / Climb)
- Camera: `C` Shoulder Swap (hold for 1st-Person), `RMB` Aim / Orbit, `1`/`2` Face View / Move
- Combat & Actions: `J` LightAttack (`MeleeKick`), `K` HeavyAttack (`SwordAttack`), `L` ChainExtend (`SwordExtend`), `E` WeaponToggle, `Q` ToggleCover (back-to-wall docking), `F` Dodge (`RunDiveRoll`), `H` Shove (`WallPush`), `V` PickupBody (overhead lift), `B` ThrowBody (vault-wall throw), `N` ToggleBotDemo (Player Bot vs NPC AI), `R` Turn180, `G` LookAround, `T` CycleArchetype, `U` ToggleArmInjury (`RightArmUpperarm` gain `0.15`), `X` Ragdoll / Pose-Matching Recover

## Launch & Verification
- Launch Player Bot vs NPC AI Arena immediately: `Play_Grand_GTA_Arena.bat`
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
