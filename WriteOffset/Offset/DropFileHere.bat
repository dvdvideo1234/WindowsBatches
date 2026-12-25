@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Write-Offset.ps1" "%~1"
