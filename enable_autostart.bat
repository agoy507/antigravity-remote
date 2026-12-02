@echo off
title Antigravity Remote Bridge - Enable Autostart
set EXE_PATH=%~dp0antigravity_bridge.exe

if not exist "%EXE_PATH%" (
    echo [ERROR] File antigravity_bridge.exe tidak ditemukan di:
    echo %EXE_PATH%
    pause
    exit /b 1
)

reg add "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v "AntigravityBridge" /t REG_SZ /d "\"%EXE_PATH%\"" /f >nul 2>&1
if %ERRORLEVEL% EQU 0 (
    echo ========================================================
    echo  [BERHASIL] Antigravity Remote Bridge Autostart AKTIF!
    echo ========================================================
    echo  Bridge akan otomatis berjalan di latar belakang
    echo  setiap kali komputer Windows Anda dinyalakan/login.
    echo.
    echo  Lokasi file: "%EXE_PATH%"
    echo ========================================================
) else (
    echo [GAGAL] Tidak dapat menambahkan ke Registry Windows.
)
echo.
pause
