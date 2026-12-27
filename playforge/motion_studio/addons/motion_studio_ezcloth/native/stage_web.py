"""Stage the same EzCloth runtime and binaries for the two Godot web viewers."""
from pathlib import Path
import shutil


def stage_extension(project: Path, *, sheet: bool = False) -> None:
    source = Path(__file__).resolve().parent.parent
    dest = project / "addons" / "motion_studio_ezcloth"
    for subdir in ("runtime", "bin"):
        (dest / subdir).mkdir(parents=True, exist_ok=True)
    for script in ("binding.gd", "chain.gd", "cloth.gd", "cloth_lod.gd", "profile.gd"):
        shutil.copy2(source / "runtime" / script, dest / "runtime" / script)
    for name in (("ezcloth", "ezcloth_sheet") if sheet else ("ezcloth",)):
        for suffix in (".dll", ".wasm"):
            binary = source / "bin" / (name + suffix)
            if not binary.is_file():
                raise FileNotFoundError(f"Build the native and web extensions before export: {binary}")
            shutil.copy2(binary, dest / "bin" / binary.name)
        descriptor = name + ".gdextension"
        shutil.copy2(source / "native" / (descriptor + ".in"), dest / "bin" / descriptor)
