@echo off
title Tiryak (PostgreSQL 17 + Backend API + Phone Tunnel)
setlocal
set "ROOT_DIR=%~dp0.."
set "BACKEND_DIR=%ROOT_DIR%\backend"

echo ====================================================
echo   Tiryak (ترياق) Local Server & Database Launcher
echo ====================================================

echo [1/4] Checking PostgreSQL 17 on port 5432...
if exist "C:\final_project\tools\pgsql17\pgsql\bin\pg_ctl.exe" (
  "C:\final_project\tools\pgsql17\pgsql\bin\pg_ctl.exe" -D "C:\final_project\tools\pgdata" status >nul 2>&1
  if %errorlevel% neq 0 (
    echo Starting PostgreSQL 17...
    "C:\final_project\tools\pgsql17\pgsql\bin\pg_ctl.exe" -D "C:\final_project\tools\pgdata" -l "C:\final_project\tools\pg.log" -o "-p 5432" start
  ) else (
    echo PostgreSQL 17 is already running.
  )
) else (
  echo Checking local PostgreSQL service or Docker...
)

echo [2/4] Setting up USB tunnel for connected Android phone (if any)...
if exist "C:\AndroidSDK\AndroidSDK\platform-tools\adb.exe" (
  "C:\AndroidSDK\AndroidSDK\platform-tools\adb.exe" reverse tcp:5050 tcp:5050 >nul 2>&1
)

echo [3/4] Checking if Tiryak Backend is already running on port 5050...
curl.exe -s --max-time 2 http://127.0.0.1:5050/api/health >nul 2>&1
if %errorlevel% equ 0 (
  echo [OK] Tiryak Backend is ALREADY RUNNING at http://127.0.0.1:5050/api
  ipconfig | findstr /i "IPv4"
  pause
  exit /b 0
)

echo [4/4] Seeding database and starting Tiryak Backend Server on port 5050...
cd /d "%BACKEND_DIR%"
node src/config/seedDb.js
echo Your local Wi-Fi IP addresses:
ipconfig | findstr /i "IPv4"
node src/server.js
pause
