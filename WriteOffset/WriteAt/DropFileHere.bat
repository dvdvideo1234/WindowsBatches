@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Write-ToEnd.ps1" "%~1"
