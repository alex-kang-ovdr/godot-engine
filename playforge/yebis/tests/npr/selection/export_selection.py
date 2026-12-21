"""Read UE parameter defaults and instance overrides without compiling scene shaders."""
from pathlib import Path
import json
import unreal

out = Path(__file__).resolve().parents[3] / "demo/npr/private/selection"
out.mkdir(parents=True, exist_ok=True)
lib = unreal.MaterialEditingLibrary
data = {}
for name in ["Chameleon/Materials/M_CustomDepthHighlighter", "Chameleon/Materials/M_CustomDepthHighlighterClip",
             "TS_PostProcess/PostProcess/PPM_TS_Crosshatch", "TS_PostProcess/PostProcess/PPM_TS_Crosshatch_CustomDepth"]:
    material = unreal.load_asset("/Game/" + name)
    if not material:
        raise RuntimeError(name)
    params = {}
    for key in lib.get_scalar_parameter_names(material):
        params[str(key)] = lib.get_material_default_scalar_parameter_value(material, key)
    for key in lib.get_vector_parameter_names(material):
        color = lib.get_material_default_vector_parameter_value(material, key)
        params[str(key)] = [color.r, color.g, color.b, color.a]
    data[material.get_name()] = params
    unreal.log("NPR_PARAMS " + str(params))
for suffix in ["Inst", "Larger", "Shadows"]:
    name = "PPM_TS_Crosshatch_" + suffix
    instance = unreal.load_asset("/Game/TS_PostProcess/PostProcess/Instances/" + name)
    params = {}
    for kind in ["scalar", "vector"]:
        for entry in instance.get_editor_property(kind + "_parameter_values"):
            key = str(entry.get_editor_property("parameter_info").get_editor_property("name"))
            v = entry.get_editor_property("parameter_value")
            params[key] = v if kind == "scalar" else [v.r, v.g, v.b, v.a]
    data[name] = params
(out / "profiles.json").write_text(json.dumps(data, indent=2), encoding="utf-8")
unreal.log("NPR_SELECTION_OK")
