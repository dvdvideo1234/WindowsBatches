@echo off

rem Test permissions by calling net session
net session >nul 2>&1

rem If errorlevel is 0, you are an admin. If 1 or higher, you are not.
if %errorLevel% neq 0 (
    echo [ERROR] This script requires Administrator privileges!
    echo Please right-click the script and select "Run as administrator".
    pause
    exit /b
)

bcdedit /set {current} safeboot minimal && shutdown /r /t 0
