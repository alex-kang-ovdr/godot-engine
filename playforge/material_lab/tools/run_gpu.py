"""Run Vulkan tests on a separate, non-interactive Windows desktop."""
import argparse
import ctypes as ct
from ctypes import wintypes as w
from pathlib import Path
import subprocess
import uuid

class Startup(ct.Structure):
    _fields_ = [("cb", w.DWORD), ("reserved", w.LPWSTR), ("desktop", w.LPWSTR),
                ("title", w.LPWSTR), ("dimensions", w.DWORD * 8),
                ("show", w.WORD), ("length", w.WORD), ("handles", w.HANDLE * 4)]

class ProcessInfo(ct.Structure):
    _fields_ = [("process", w.HANDLE), ("thread", w.HANDLE), ("pid", w.DWORD), ("tid", w.DWORD)]


def run(project, godot, script, resolution="960x540", timeout=180, persistent=False):
    project = Path(project).resolve(strict=True)
    godot = Path(godot).resolve(strict=True)
    script = script.removeprefix("res://")
    if not (project / script).resolve(strict=True).is_relative_to(project):
        raise ValueError("Script outside project")
    log = project / "results" / (Path(script).stem + ".log")
    log.parent.mkdir(exist_ok=True)
    argv = [str(godot), "--audio-driver", "Dummy", "--disable-vsync", "--windowed",
            "--resolution", resolution, "--rendering-method", "mobile", "--log-file", str(log),
            "--script", "res://" + script]
    user = ct.WinDLL("user32", use_last_error=True)
    kernel = ct.WinDLL("kernel32", use_last_error=True)
    user.CreateDesktopW.restype = w.HANDLE
    user.CloseDesktop.argtypes = [w.HANDLE]
    kernel.CloseHandle.argtypes = [w.HANDLE]
    kernel.WaitForSingleObject.argtypes = [w.HANDLE, w.DWORD]
    kernel.WaitForSingleObject.restype = w.DWORD
    kernel.TerminateProcess.argtypes = [w.HANDLE, w.UINT]
    kernel.GetExitCodeProcess.argtypes = [w.HANDLE, ct.POINTER(w.DWORD)]
    si = Startup()
    si.cb = ct.sizeof(si)
    si.desktop = "MaterialLab_" + uuid.uuid4().hex
    desktop = user.CreateDesktopW(si.desktop, None, None, 0, 0x01ff, None)
    if not desktop:
        raise ct.WinError(ct.get_last_error())
    pi = ProcessInfo()
    try:
        cmd = ct.create_unicode_buffer(subprocess.list2cmdline(argv))
        if not kernel.CreateProcessW(str(godot), cmd, None, None, False, subprocess.CREATE_NO_WINDOW,
                                     None, str(project), ct.byref(si), ct.byref(pi)):
            raise ct.WinError(ct.get_last_error())
        if persistent:
            # Keep the desktop handle alive until Windows has attached the first GUI thread.
            for _ in range(150):
                if kernel.WaitForSingleObject(pi.process, 100) == 0:
                    raise RuntimeError("Renderer exited during startup")
                if ct.windll.user32.WaitForInputIdle(w.HANDLE(pi.process), 50) == 0:
                    return str(pi.pid)
            kernel.TerminateProcess(pi.process, 1)
            raise TimeoutError("Renderer startup timed out")
        if kernel.WaitForSingleObject(pi.process, int(timeout * 1000)) != 0:
            kernel.TerminateProcess(pi.process, 1)
            kernel.WaitForSingleObject(pi.process, 5000)
            raise TimeoutError(script)
        code = w.DWORD()
        if not kernel.GetExitCodeProcess(pi.process, ct.byref(code)):
            raise ct.WinError(ct.get_last_error())
        output = log.read_text(encoding="utf-8", errors="replace")
        if code.value or any(marker in output for marker in ("ERROR", "WARNING", "Assertion failed")):
            raise RuntimeError(f"{script} failed ({code.value})\n{output[-1200:]}")
        return output
    finally:
        if pi.process:
            kernel.CloseHandle(pi.thread)
            kernel.CloseHandle(pi.process)
        user.CloseDesktop(desktop)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("script")
    parser.add_argument("--godot", default="D:/Github/GoDotProjects/Godot_v4.7.2-stable_win64.exe")
    parser.add_argument("--resolution", default="960x540")
    parser.add_argument("--timeout", type=int, default=180)
    parser.add_argument("--persistent", action="store_true")
    print(run(Path(__file__).resolve().parents[1], **vars(parser.parse_args()))[-600:])
