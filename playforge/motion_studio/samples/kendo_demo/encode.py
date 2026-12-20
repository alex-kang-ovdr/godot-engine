"""Encode synchronized Godot capture pairs, then decode the whole video."""
from pathlib import Path
import subprocess
import sys
import imageio_ffmpeg

before = "--before" in sys.argv
stellar = "--stellarblade" in sys.argv
sb_motion = "--sb-motion" in sys.argv
versus = "--versus" in sys.argv
sub = "versus" if versus else ("sb_motion" if sb_motion else ("stellarblade" if stellar else ("footwork" if before or "--footwork" in sys.argv else "exchange" if "--exchange" in sys.argv else "patterns" if "--patterns" in sys.argv else "guard" if "--guard" in sys.argv else "nm")))
folder = Path(__file__).resolve().parents[3] / "captures" / sub
ffmpeg = imageio_ffmpeg.get_ffmpeg_exe()
target = Path(sys.argv[1]).resolve()
if versus:
    for i in range(540):
        if not (folder / f"0_{i:04d}.jpg").is_file():
            raise FileNotFoundError(("versus", i))
    subprocess.run([ffmpeg, "-hide_banner", "-loglevel", "error", "-y",
        "-framerate", "30", "-i", str(folder / "0_%04d.jpg"),
        "-vf", "format=yuv420p", "-frames:v", "540", "-c:v", "libx264", "-crf", "16", "-movflags", "+faststart",
        str(target)], check=True)
    frames, seconds = imageio_ffmpeg.count_frames_and_secs(str(target))
    assert frames == 540 and abs(seconds - 18) < 0.05
    print(target, frames, seconds, target.stat().st_size)
    sys.exit(0)
for state in (0, 1):
    for i in range(540):
        if not (folder / f"{state}_{i:04d}.jpg").is_file():
            raise FileNotFoundError((state, i))
left = folder.parent / "exchange/1_%04d.jpg" if before else folder / "0_%04d.jpg"
def panel(i, label, out):
    filters = "crop=960:720:96:0"
    if before:
        filters += (",drawbox=x=0:y=0:w=iw:h=71:color=0x0c1625:t=fill,"
                    f"drawtext=fontfile=arialbd.ttf:text='{label}    /    NM ON':x=20:y=27:fontsize=33:fontcolor=white")
    return f"[{i}:v]{filters}[{out}];"
subprocess.run([ffmpeg, "-hide_banner", "-loglevel", "error", "-y",
    "-framerate", "30", "-i", str(left),
    "-framerate", "30", "-i", str(folder / "1_%04d.jpg"),
    "-filter_complex", panel(0,"BEFORE","l") + panel(1,"AFTER","r") +
    "[l][r]hstack=inputs=2,drawbox=x=958:y=0:w=4:h=ih:color=0x091525:t=fill,format=yuv420p",
    "-frames:v", "540", "-c:v", "libx264", "-crf", "16", "-movflags", "+faststart",
    str(target)], check=True, cwd="C:/Windows/Fonts" if before else None)
frames, seconds = imageio_ffmpeg.count_frames_and_secs(str(target))
assert frames == 540 and abs(seconds - 18) < 0.05
print(target, frames, seconds, target.stat().st_size)
