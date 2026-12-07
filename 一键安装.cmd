@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
where pwsh >nul 2>nul
if errorlevel 1 (
  echo.
  echo [ERROR] PowerShell 7 not found.
  echo Install it first:  winget install --id Microsoft.PowerShell -e
  echo Then double-click this file again.
  echo.
  pause
  exit /b 1
)
pwsh -NoProfile -ExecutionPolicy Bypass -File ".\tools\oneclick-install.ps1"
echo.
pause
