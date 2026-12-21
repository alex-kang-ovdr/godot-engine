# PlayForge Material · MMD (`playforge_material_mmd`)

Standalone Godot 4.7.2 addon for Cartoon / MMD character rendering parity between **Blender 4.3 EEVEE Next**, **(drop-in) Marmoset Toolbag**, and **Godot 4.7.2**.

## Migrated Foundations
- **`runtime/mmd_studio.gd` (`MmdMaterialStudio`)**: Migrated from `UnrealMaterial` (`studio.gd`) with `PRESET_BLENDER_TOON_PARITY` (`BG_COLOR`, `TONE_MAPPER_LINEAR`, exact Blender `KeySun` basis) plus `UE4 Studio`, `Dramatic Rim`, and `Neutral Lab` presets and debug views (`0=Final Lit`, `1=Albedo`, `2=Lighting`, `3=Detail`).
- **`runtime/mmd_material_binder.gd` (`MmdMaterialBinder`)**: Patterned on `UnrealMaterialBinder` with manifest loading, original material preservation/rollback, and live shader style switching.
- **`shaders/mmd_anime_4tone.gdshader` & `shaders/mmd_vrm_mtoon.gdshader`**: Migrated from `playforge_material_fortlab` (`ml_anime_shading`, `ml_vrm_mtoon`) and extended with `albedo_tex` + `debug_view_mode`.
- **`shaders/npr_common.gdshaderinc`**: Synced from `Godot-Refactoring-Rendering/playforge/rendering/_shared_src/npr_common.gdshaderinc`.

## Shaders
- `mmd_toon.gdshader`: Analytical Blender EEVEE Next `ShaderToRGB` toon parity (opaque, double-sided normal flip).
- `mmd_toon_alpha.gdshader`: Same equation with smooth alpha blending for eyelashes/blush/highlights/lenses, plus optional `clip_tex` scissor cutout mode.
- `mmd_outline.gdshader`: Inverted-hull outline matching Blender `SOLIDIFY` / `bmesh` offset and linear ink color.
- `mmd_anime_4tone.gdshader`: 4-tone cel ramp + anisotropic hair/cloth highlight.
- `mmd_vrm_mtoon.gdshader`: MToon shade shift/toony + procedural spherical MatCap + rim.

## Verification
```sh
godot --headless --path forge/Godot --script res://tests/mmd_material/test_mmd_studio.gd
godot --headless --path forge/Godot --script res://tests/mmd_material/test_mmd_binder.gd
```
