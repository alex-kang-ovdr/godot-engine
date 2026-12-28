import json
import os
import unreal

OUT_DIR = r"D:\Github\output\motion-studio-grand-demo-kit\scratch_ue_als\exports"
CURVES_OUT = r"D:\Github\GoDotProjects-worktrees\Godot-Refactoring-MotionStudio\playforge\motion_studio\samples\grand\Content\Data\als_mantle_curves.json"

os.makedirs(OUT_DIR, exist_ok=True)
os.makedirs(os.path.dirname(CURVES_OUT), exist_ok=True)

ANIM_ASSETS = [
    "/Game/AdvancedLocomotionV4/CharacterAssets/MannequinSkeleton/AnimationExamples/Actions/ALS_CLF_GetUp_Front",
    "/Game/AdvancedLocomotionV4/CharacterAssets/MannequinSkeleton/AnimationExamples/Actions/ALS_CLF_GetUp_Back",
    "/Game/AdvancedLocomotionV4/CharacterAssets/MannequinSkeleton/AnimationExamples/Actions/ALS_N_Mantle_1m_RH",
    "/Game/AdvancedLocomotionV4/CharacterAssets/MannequinSkeleton/AnimationExamples/Actions/ALS_N_Mantle_1m_LH",
    "/Game/AdvancedLocomotionV4/CharacterAssets/MannequinSkeleton/AnimationExamples/Actions/ALS_N_Mantle_2m",
]

exported = []
for asset_path in ANIM_ASSETS:
    asset = unreal.EditorAssetLibrary.load_asset(asset_path)
    if asset is None:
        unreal.log_error(f"FAILED to load asset: {asset_path}")
        continue
    name = asset_path.rsplit("/", 1)[-1]
    out_fbx = os.path.join(OUT_DIR, f"{name}.fbx")
    opts = unreal.FbxExportOption()
    opts.ascii = False
    opts.force_front_x_axis = False
    opts.export_preview_mesh = False
    opts.export_local_time = True
    opts.export_morph_targets = False
    opts.vertex_color = False
    opts.level_of_detail = False

    task = unreal.AssetExportTask()
    task.object = asset
    task.filename = out_fbx
    task.automated = True
    task.replace_identical = True
    task.prompt = False
    task.options = opts
    ok = unreal.Exporter.run_asset_export_task(task)
    size = os.path.getsize(out_fbx) if os.path.exists(out_fbx) else 0
    unreal.log(f"EXPORT {name}: ok={ok} size={size} path={out_fbx}")
    exported.append({"name": name, "ok": bool(ok), "size": size})

# Export Mantle_1m and Mantle_2m CurveVector tables sampled at 30Hz
curve_assets = {
    "Mantle_1m": "/Game/AdvancedLocomotionV4/Data/Curves/MantleCurves/Mantle_1m",
    "Mantle_2m": "/Game/AdvancedLocomotionV4/Data/Curves/MantleCurves/Mantle_2m",
}

curve_data = {
    "source": "AdvancedLocomotionCpp / ALSV4_CPP",
    "heightThresholdsMeters": {
        "lowMantleMax": 1.25,
        "highMantleMin": 1.25,
        "highMantleMax": 2.25,
    },
    "startingOffsetsMeters": {
        "lowMantle": {"forward": 0.65, "up": 1.00},
        "highMantle": {"forward": 0.65, "up": 2.00},
    },
    "sampleRateHz": 30,
    "curves": {},
}

for cname, cpath in curve_assets.items():
    cv = unreal.EditorAssetLibrary.load_asset(cpath)
    if cv is None:
        unreal.log_error(f"FAILED to load curve: {cpath}")
        continue
    # Determine curve time span across X/Y/Z rich curves if available
    t_min, t_max = 0.0, 1.0
    try:
        rmin, rmax = cv.get_time_range()
        t_min, t_max = float(rmin), float(rmax)
    except Exception:
        t_min, t_max = 0.0, 1.5
    if t_max <= t_min:
        t_max = t_min + 1.0
    samples = []
    dt = 1.0 / 30.0
    t = t_min
    while t < t_max - 1e-5:
        v = cv.get_vector_value(t)
        samples.append({
            "t": round(t, 4),
            "pos_alpha": round(float(v.x), 5),
            "xy_alpha": round(float(v.y), 5),
            "z_alpha": round(float(v.z), 5),
        })
        t += dt
    v_end = cv.get_vector_value(t_max)
    samples.append({
        "t": round(t_max, 4),
        "pos_alpha": round(float(v_end.x), 5),
        "xy_alpha": round(float(v_end.y), 5),
        "z_alpha": round(float(v_end.z), 5),
    })
    curve_data["curves"][cname] = {
        "tMin": round(t_min, 4),
        "tMax": round(t_max, 4),
        "samples": samples,
    }
    unreal.log(f"CURVE {cname}: t=[{t_min:.3f}, {t_max:.3f}] samples={len(samples)}")

with open(CURVES_OUT, "w", encoding="utf-8", newline="\n") as f:
    json.dump(curve_data, f, indent=2)
    f.write("\n")

unreal.log(f"DONE exported={len(exported)} curves={len(curve_data['curves'])}")
