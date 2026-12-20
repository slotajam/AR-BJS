@echo off
rem One-click start for Freon TankTracker (used by the desktop shortcut).
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0start.ps1" %*
rem Keep the window open briefly so the addresses can be read.
ping -n 9 127.0.0.1 >nul
