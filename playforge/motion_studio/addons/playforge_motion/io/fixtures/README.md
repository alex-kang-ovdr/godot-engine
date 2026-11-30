# Owned Binary FBX test fixture

`Walk_Fwd_Binary_7400.fbx` is an animation-only binary FBX 7.4 fixture generated from the project's own `samples/Walk_Fwd_ASCII_7400.fbx`. It contains the same 17-bone, 30 FPS, 2-second clip. The known v4 Creator axis declaration is corrected to FrontAxisSign=+1 before serialization, and qualified object names are encoded with the binary FBX separator. Arrays are uncompressed.

The fixture builder is an **offline test-data tool**, not the addon export implementation. Python is not required to run the Godot addon. User-facing FBX export remains the native GDScript ASCII writer.

Recreate from the project root:

```bash
python addons/playforge_motion/io/fixtures/build_binary_fixture.py \
  --source samples/Walk_Fwd_ASCII_7400.fbx \
  --output addons/playforge_motion/io/fixtures/Walk_Fwd_Binary_7400.fbx
```

Godot 4.7.2 FBXDocument actually loaded this binary, and canonical samples were compared in `tests/test_io.gd`.

- Bytes: 44395
- SHA-256: `48273f3f7a5623c3a594a5a257c01b3448795b4252ede2babbcc67b138290c56`
- External DCC / Autodesk SDK validation: not performed.
