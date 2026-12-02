@echo off
setlocal enabledelayedexpansion
title Antigravity Mobile Remote Bridge

echo ============================================================
echo   ANTIGRAVITY MOBILE REMOTE - BRIDGE LAUNCHER
echo ============================================================
echo [*] Fitur Baru: Dukungan System Tray Aktif!
echo [*] Ikon Antigravity akan muncul di Notification Area (dekat jam).
echo [*] Klik kanan ikon tray untuk:
echo     - Sembunyikan/Tampilkan Console (Minimize to Tray)
echo     - Salin PIN Pairing ke Clipboard
echo     - Buka Web Status atau Keluar
echo ============================================================
echo.

:: Pindah ke direktori workspace root
cd /d "%~dp0"

:: Cek apakah file standalone executable antigravity_bridge.exe tersedia
if exist "%~dp0antigravity_bridge.exe" (
    echo [*] Menjalankan Standalone Executable: antigravity_bridge.exe
    echo [*] Mode mandiri (tanpa butuh instalasi Python eksternal)
    echo.
    "%~dp0antigravity_bridge.exe"
    goto :end
)
if exist "%~dp0antigravity_remote\antigravity_bridge.exe" (
    echo [*] Menjalankan Standalone Executable: antigravity_remote\antigravity_bridge.exe
    echo [*] Mode mandiri (tanpa butuh instalasi Python eksternal)
    echo.
    "%~dp0antigravity_remote\antigravity_bridge.exe"
    goto :end
)

:: Deteksi instalasi Python (utamakan py -3.12, lalu py, lalu python)
set "PYTHON_CMD="

py -3.12 --version >nul 2>&1
if %errorlevel% equ 0 (
    set "PYTHON_CMD=py -3.12"
    goto :python_found
)

py --version >nul 2>&1
if %errorlevel% equ 0 (
    set "PYTHON_CMD=py"
    goto :python_found
)

python --version >nul 2>&1
if %errorlevel% equ 0 (
    set "PYTHON_CMD=python"
    goto :python_found
)

:python_found
if "%PYTHON_CMD%"=="" (
    echo [ERROR] Python tidak ditemukan di sistem ini.
    echo Pastikan Python 3.10+ sudah terinstal dan ditambahkan ke PATH.
    echo.
    pause
    exit /b 1
)

echo [*] Menggunakan: %PYTHON_CMD%
%PYTHON_CMD% --version

:: Cek dependensi utama (fastapi, uvicorn, websockets, pydantic)
echo [*] Memeriksa dependensi...
%PYTHON_CMD% -c "import fastapi, uvicorn, websockets, pydantic" >nul 2>&1
if %errorlevel% neq 0 (
    echo [!] Dependensi belum lengkap. Memasang modul yang diperlukan...
    %PYTHON_CMD% -m pip install --upgrade fastapi uvicorn websockets pydantic httpx psutil
    if %errorlevel% neq 0 (
        echo [ERROR] Gagal memasang dependensi Python.
        pause
        exit /b 1
    )
)

echo.
echo ============================================================
echo   Menjalankan Bridge Server di port 8765...
echo   Tekan CTRL + C untuk menghentikan server kapan saja.
echo ============================================================
echo.

%PYTHON_CMD% antigravity_remote\run_bridge.py

if %errorlevel% neq 0 (
    echo.
    echo [ERROR] Server berhenti dengan kode error: %errorlevel%
    pause
)

:end
exit /b %errorlevel%
