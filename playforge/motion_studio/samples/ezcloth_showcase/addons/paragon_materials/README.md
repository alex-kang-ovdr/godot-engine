# Paragon Materials (`addons/paragon_materials`)

Reusable Godot 4 spatial shader addon porting Unreal Engine 4 Paragon character shaders for **OpenGL 3.3 Compatibility** and **Forward+**. Registers no autoloads so existing Motion Studio addon-subset checks stay clean.

## Shaders
- `shaders/paragon_layered_pbr.gdshader`: Ports `MatLayerBlend_TenLayerBlend`, `MLC_ScratchAndGrime` (`R=Scratch, G=EdgeWear, B=Grime/Dirt, A=AO`), `MF_ClothShading` / `MF_SparrowSilk`, `BlendAngleCorrectedNormals`, and `MF_OrionRimlight` with optional UE DirectX normal Y-flip and procedural wool/twill/silk micro-weave bump.
- `shaders/paragon_skin.gdshader`: Ports `ML_Skin` + `MF_SkinPores` with wrapped Lambert diffuse, warm subsurface terminator/backscatter, and GGX specular in `light()`.
- `shaders/paragon_hair.gdshader`: Ports `M_HairSheet_Master2` with alpha-card cutout, root-mid-tip color ramp, per-strand ID/depth shading, and Kajiya-Kay dual-lobe anisotropic specular in `light()`.
- `shaders/paragon_eye.gdshader`: Ports `M_EyeRefractive` with tangent-space iris parallax refraction, limbus darkening, and wet cornea clearcoat.
- `shaders/paragon_eyelash.gdshader`: Ports `M_EyelashMaster` with cutout alpha scissor.

## Runtime & Tools
- `runtime/paragon_material_library.gd` (`class_name ParagonMaterialLibrary`): Loads extracted PNG textures with `Image.load_from_file()`, generates mipmaps, converts linear UE4 vector parameters to Godot `source_color` uniforms, and builds `ShaderMaterial`s from `materials.json`.
- `tools/extract_paragon_textures.py`: Extracts full-resolution lossless PNGs from uncooked UE 4.19 `Texture2D` `.uasset` zlib chunks (`0x9E2A83C1`, skipping the 256×256 editor thumbnail) and emits `materials.json` for all 5 Paragon characters (`--character all|<id>`). Writes a `.needs_swap_rb` marker whenever fresh PNGs are extracted.
- `tools/resize_textures.gd`: Headless Godot Lanczos downscaler (`--max-size 1024`) with idempotent `--swap-rb` conversion (runs only when `.needs_swap_rb` exists and removes it afterward) to fix UE 4.19 `TSF_BGRA8` channel order to standard RGBA.

## Verification
```powershell
& 'D:/Github/GoDot-Engine/Godot_v4.7.2-stable_win64_console.exe' --headless --path 'forge/Projects/Godot-MotionStudio' --script 'res://addons/paragon_materials/tests/paragon_materials_test.gd'
```
