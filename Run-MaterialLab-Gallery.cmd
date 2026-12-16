@echo off
setlocal
set "GODOT=%~dp0..\..\GoDotProjects\Godot_v4.7.2-stable_win64.exe"
if not exist "%GODOT%" (
    echo Godot 4.7.2 not found at "%GODOT%"
    exit /b 1
)
start "Material Lab Gallery" "%GODOT%" --path "%~dp0playforge\material_lab" res://demo/gallery.tscn -- "--material=%~1"
