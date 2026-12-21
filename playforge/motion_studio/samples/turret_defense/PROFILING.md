# Turret Defense: profiling report (P7)

RTX 4070 Laptop, Godot 4.8 Forward+, 1600×900, Kepler after assets (PBR), directional shadows
(PSSM 4 splits, 260 m), 5,000 turrets, `--mode=st`, 4 players, combat on, unless noted.
Each run: 2 s warmup + 6 s measured, off-screen. Reproduce with:

```cmd
python tools\profile.py --set factors     :: where the frame goes (P3 render path)
python tools\profile.py --set opt         :: optimization levers
python tools\bench.py --modes track,st --extra --players=4
```

GPU ms = `viewport_get_measured_render_time_gpu`. Render CPU = viewport CPU render time plus
frame setup. Mprims = `RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME`, all passes including shadows.

## 1. Where the frame goes (before optimization)

| config | isolates | FPS | frame ms | GPU ms | render CPU ms | logic ms | Mprims | draws |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| baseline | P3 path: one MultiMesh per kind | 22.4 | 44.5 | 44.5 | 0.24 | 2.47 | 154.0 | 92 |
| no_shadows | shadow map passes | 37.8 | 26.4 | 26.4 | 0.19 | 2.48 | 51.3 | 40 |
| low_res (800×450) | pixel cost | 21.9 | 45.7 | 45.7 | 0.26 | 2.68 | 154.0 | 92 |
| closeup | few turrets on screen | 15.5 | 64.7 | 64.6 | 0.28 | 3.06 | 256.6 | 139 |
| before_assets | PBR textures vs plain materials | 24.8 | 40.3 | 40.2 | 0.25 | 2.66 | 154.1 | 92 |
| placeholder | low-poly stand-in mesh | 128.4 | 7.8 | 7.6 | 0.16 | 2.21 | 37.9 | 34 |
| no_combat | gameplay CPU | 20.5 | 48.8 | 48.7 | 0.24 | 2.69 | 155.9 | 88 |
| count_2500 | turret count | 41.0 | 24.4 | 24.3 | 0.24 | 1.32 | 76.0 | 94 |

Findings:

1. **The frame is entirely GPU-bound:** frame ms equals GPU ms, while CPU render submission is
   0.2 ms and game logic 2.5 ms.
2. **Geometry is the cost, not pixels or materials.** Quarter resolution changes nothing, and
   plain materials save about 10%. The low-poly placeholder is 6× faster. The Kepler modules are
   about 10k triangles per turret, which comes to 52M triangles per pass at 5,000 turrets.
3. **Nothing was culled.** With one MultiMesh per kind, the AABB of each batch covers the whole
   field, so every batch is drawn in the main pass and in every shadow split. Shadows are 2/3 of
   all primitives (154M vs 51M without them). Close-up is *slower* (257M) because more shadow
   splits overlap the field.
4. **Scaling is linear in turret count** (2,500 is half the cost of 5,000). Gameplay adds
   no measurable GPU cost.

## 2. Levers

| config | FPS | frame ms | GPU ms | render CPU ms | Mprims | draws | MultiMeshes |
|---|---:|---:|---:|---:|---:|---:|---:|
| baseline (P3 path) | 21.9 | 45.6 | 45.5 | 0.27 | 154.1 | 92 | 3 |
| chunks 48 u | 28.5 | 35.1 | 35.0 | 1.28 | 81.1 | 2415 | 192 |
| chunks 96 u | 27.4 | 36.5 | 36.4 | 0.52 | 88.4 | 667 | 48 |
| mesh LOD | 45.8 | 21.8 | 21.8 | 0.26 | 14.4 | 92 | 3 |
| **LOD + chunks 48 (new default)** | **72.8** | **13.7** | **13.6** | 1.30 | 8.5 | 2415 | 192 |
| LOD + chunks 96 | 68.0 | 14.7 | 14.6 | 0.54 | 8.5 | 667 | 48 |
| LOD + chunks 48 + 2 shadow splits | 72.0 | 13.9 | 13.7 | 1.30 | 8.0 | 2229 | 192 |
| LOD + chunks 48 + shadow distance 120 | 83.0 | 12.0 | 11.9 | 1.14 | 5.5 | 1529 | 192 |
| close-up, P3 path | 13.2 | 75.9 | 75.8 | 0.34 | 257.1 | 139 | 3 |
| close-up, LOD + chunks 48 | 43.8 | 22.8 | 22.8 | 1.41 | 12.9 | 3070 | 192 |

- **Chunked MultiMesh** (`TurretField.chunk_size`): one MultiMesh per (kind, 48×48 u tile).
  Each chunk gets its own AABB, so the renderer frustum-culls it and leaves it out of shadow
  splits it does not touch. Shadow primitives roughly halve. Draw calls rise to about 2.4k, which
  costs about 1 ms of render CPU and is still far from the bottleneck.
- **Mesh LOD** (`TurretModel.build_lods`, `ImporterMesh.generate_lods`): only the index buffers
  are simplified, so the vertex COLOR motion mask, UVs and recoil pivots stay valid with the same
  shader. Godot picks an LOD per MultiMesh from its AABB.
  - Without chunks, the whole field gets one LOD.
  - With chunks, near chunks keep LOD0 and far chunks drop.
- **Together** they give 3.3× at 5,000 turrets (21.9 → 72.8 FPS) and 3.3× in close-up.
  Primitives drop 18× (154M → 8.5M).
- **Image check.** Close-up stills with LOD + chunks match the P3 path pixel for pixel (mean
  diff 0.01/255). In the wide view the mean diff is 1.5–4/255, mostly orientation differences
  between runs; turrets there are about 10 px tall.
- **Shadow distance 120** gives another +14% (far turrets lose shadows). It is not the default,
  because it is a look decision. **Two splits** change nothing once chunks are on.

## 3. Result with the new defaults (`--chunk=48`, LOD on)

`python tools\bench.py --modes track,st --extra --players=4`:

| turrets | mode | FPS before → after | frame ms | logic ms | upload ms | draws |
|---:|---|---:|---:|---:|---:|---:|
| 2,500 | track | 41.4 → 111.0 | 9.0 | 1.79 | 0.105 | 1817 |
| 2,500 | st | 39.2 → 106.6 | 9.4 | 1.28 | 0.110 | 1819 |
| 5,000 | track | 19.6 → 73.5 | 13.6 | 3.93 | 0.211 | 2413 |
| 5,000 | st | 18.9 → 72.8 | 13.7 | 2.39 | 0.175 | 2415 |

The UE demo measured 41.4 FPS at 5,000 turrets with 4 players on different hardware, so this is
not a like-for-like comparison.

## 4. What is next

The frame is still GPU-bound (about 13.6 ms GPU vs about 4 ms CPU), in this order:

1. **Shadow cost.** Use a shadow distance or per-chunk `cast_shadow` off beyond N m, or a
   cheaper shadow proxy mesh (the mount only). This is +14% at 120 m.
2. **Far-field impostors.** Swap the MultiMesh `visibility_range` per chunk to a billboard or a
   very low-poly mesh beyond about 150 m. LOD bottoms out at meshoptimizer's limit per surface.
3. **Surfaces per turret.** heavy_turret has 9 material surfaces, so each chunk costs 9 draws per
   pass. A texture atlas and one material per kind would cut draw calls about 5× (render CPU 1.3
   → about 0.3 ms). That only matters once the GPU cost is lower.
4. **CPU, once the GPU is under 8 ms.** At 5,000 turrets and 4 players, track logic is 3.9 ms and
   st 2.4 ms (GDScript). Next steps on the CPU side:
   - move aiming and target selection to the ST group level (already batched) or to native code;
   - more `SLICES`;
   - upload only the dirty chunk ranges (now 0.2 ms).

## 5. OVDR optimized LOD meshes (2026-12-17)

WorkPC's `Kepler_Optimized_GLB` (MountMesh + RotatingMesh, 3 authored LODs: heavy 2,923 / 1,549 /
730, cannon 2,951 / 1,564 / 738, aa 858 / 456 / 214 triangles; `Shader/` variant with `COLOR_0`)
is baked as one Godot LOD chain (`Baker.load_lod_chain`). LOD switches use the UE screen sizes
1.0 / 0.24 / 0.085. Godot edge = 2r / (1080 · s), with `mesh_lod_threshold` = viewport height / 1080.

`python tools\profile.py --set assets` (5,000 turrets, st, 4 players, shadows):

| config | FPS | frame ms | GPU ms | render CPU ms | draws | MultiMeshes |
|---|---:|---:|---:|---:|---:|---:|
| Kepler after + Godot auto LOD, chunks 48 (previous default) | 80.0 | 12.5 | 12.4 | 1.03 | 2415 | 192 |
| **OVDR LODs, chunks 48 (new default)** | **231.8** | 4.3 | 2.4 | 1.05 | 2415 | 192 |
| OVDR LODs, chunks 24 | 123.7 | 8.1 | 2.8 | 3.64 | 8607 | 767 |
| OVDR LODs, one MultiMesh per kind | 315.2 | 3.2 | 3.0 | 0.17 | 92 | 3 |
| OVDR LOD0 only (LOD off) | 140.1 | 7.1 | 7.0 | 1.08 | 2415 | 192 |
| close-up, Kepler after + auto LOD | 50.7 | 19.7 | 19.6 | 1.08 | 3070 | 192 |
| close-up, OVDR LODs | 200.9 | 5.0 | 2.5 | 1.32 | 3053 | 192 |

- **GPU cost is no longer the limit.** The GPU now takes 2.4 ms; the frame is bound by CPU
  (logic 2.4 ms + render submission 1 ms). That is why one MultiMesh per kind is fastest here: it
  has the fewest draws, and the whole field falls to LOD2. Chunks 48 stay the default because
  near turrets keep LOD0 and the frame stays far under budget.
- **Measured switch distance** (1 heavy turret, 1600×900, FOV 75): LOD1 at 15.5 m and LOD2 at
  41.5 m, against 12.8 m / 36.1 m by the UE formula. Godot measures distance to the AABB surface
  (`render_forward_clustered.cpp`), UE to the bounds center, so Godot keeps each LOD a little
  longer. With MultiMesh chunks the LOD is chosen per chunk, while UE ISM chooses per instance.
- `RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME` reads implausibly low with authored LOD chains
  (0.2M), so use FPS and GPU ms for these runs.
- **Image check:** with the OVDR meshes all 5,000 turrets render; close-up uses LOD0 with the
  Flow materials.

