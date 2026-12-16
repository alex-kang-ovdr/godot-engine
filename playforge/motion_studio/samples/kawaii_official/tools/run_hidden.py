#!/usr/bin/env python3
"""Run a tool without a console popup and without stealing mouse/keyboard focus.

Usage:
    python run_hidden.py [--log FILE] [--timeout SEC] -- <exe> <args...>

* Windows: the child is created with CREATE_NO_WINDOW (no console window for console-subsystem
  executables such as Godot *_console.exe or UnrealEditor-Cmd.exe) and STARTUPINFO SW_HIDE/
  SW_SHOWNOACTIVATE so GUI children never take focus.
* stdout/stderr are captured to --log (default: stdout) so nothing needs a visible console.
Exit code is the child's exit code (124 on timeout).
"""
from __future__ import annotations

import argparse
import os
import subprocess
import sys


def run_hidden(cmd: list[str], log_path: str | None = None, timeout: float | None = None, cwd: str | None = None, show_no_activate: bool = False) -> int:
    kwargs: dict = {"cwd": cwd}
    if os.name == "nt":
        si = subprocess.STARTUPINFO()
        si.dwFlags |= subprocess.STARTF_USESHOWWINDOW
        si.wShowWindow = 4 if show_no_activate else 0  # SW_SHOWNOACTIVATE / SW_HIDE
        kwargs["startupinfo"] = si
        kwargs["creationflags"] = subprocess.CREATE_NO_WINDOW
    out = open(log_path, "w", encoding="utf-8", errors="replace") if log_path else None
    try:
        proc = subprocess.run(cmd, stdout=out or sys.stdout, stderr=subprocess.STDOUT, timeout=timeout, stdin=subprocess.DEVNULL, **kwargs)
        return proc.returncode
    except subprocess.TimeoutExpired:
        return 124
    finally:
        if out:
            out.close()


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--log")
    ap.add_argument("--timeout", type=float)
    ap.add_argument("--cwd")
    ap.add_argument("--show-no-activate", action="store_true", help="GUI child may show its window but never activates it")
    ap.add_argument("cmd", nargs=argparse.REMAINDER)
    a = ap.parse_args()
    cmd = a.cmd[1:] if a.cmd and a.cmd[0] == "--" else a.cmd
    if not cmd:
        ap.error("missing command")
    return run_hidden(cmd, a.log, a.timeout, a.cwd, a.show_no_activate)


if __name__ == "__main__":
    sys.exit(main())
