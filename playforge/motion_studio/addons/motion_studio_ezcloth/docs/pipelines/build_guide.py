"""Publish the self-contained guide without distributing example sources."""
from pathlib import Path
from shutil import copyfile
import sys

root = Path(__file__).resolve().parent
out = Path(sys.argv[1]).resolve()
out.mkdir(parents=True, exist_ok=True)
copyfile(root / "guide.html", out / "index.html")
