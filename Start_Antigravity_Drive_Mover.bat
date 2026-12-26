@echo off
chcp 65001 >nul
title Antigravity Drive Mover - Session Relocator & Archiver
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\menu.ps1" -Lang en
if errorlevel 1 pause
