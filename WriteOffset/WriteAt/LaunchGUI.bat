@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0DiskEndWriterGUI.ps1" "%~1"
