@echo off
rem XINGHE Trae CN breakarmor - single entry
rem   xh             : do everything needed, then open Trae
rem   xh check       : status only
rem   xh repair      : fix missing pieces
rem   xh uninstall   : revert everything
chcp 65001 >nul
setlocal
cd /d "%~dp0"
where pwsh >nul 2>nul
if errorlevel 1 (
  echo.
  echo [ERROR] PowerShell 7 is required.
  echo Install:  winget install --id Microsoft.PowerShell -e
  echo.
  pause
  exit /b 1
)
pwsh -NoProfile -ExecutionPolicy Bypass -File ".\tools\xh.ps1" %*
set RC=%ERRORLEVEL%
if "%~1"=="" pause
exit /b %RC%
