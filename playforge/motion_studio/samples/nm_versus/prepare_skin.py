"""Build private skinned assets with the supplied Character Studio converter."""
import sys
from pathlib import Path

source = Path(sys.argv[1]).resolve()
sys.path.insert(0, str(source))
import assembler

target = Path(__file__).resolve().parents[3] / "local" / "nm"
target.mkdir(parents=True, exist_ok=True)
for role, preset in (("amber", "longsleeve_leggings"), ("jade", "oda_rig_casual_run")):
    cfg = next(p["cfg"] for p in assembler.SHOWCASE_PRESETS if p["id"] == preset)
    model = assembler.assemble_character(dict(cfg, rigMode="oda"), original_skin=True)
    data = assembler.export_glb(model["parts"], scale_to_meters=0.01, skeleton=model["skeleton"], kawaii_chains=[])
    (target / (role + ".glb")).write_bytes(data)
    print(role, preset, len(data))
