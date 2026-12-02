@echo off
title Antigravity Remote Bridge - Disable Autostart

reg delete "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v "AntigravityBridge" /f >nul 2>&1
if %ERRORLEVEL% EQU 0 (
    echo ========================================================
    echo  [BERHASIL] Antigravity Remote Bridge Autostart DINONAKTIFKAN!
    echo ========================================================
    echo  Bridge tidak akan lagi berjalan otomatis saat startup.
    echo ========================================================
) else (
    echo [INFO] Entri Autostart tidak ditemukan atau sudah nonaktif.
)
echo.
pause
