@echo off
chcp 65001 >nul
title Antigravity Drive Mover - 反重力迁盘与会话整理助手
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\menu.ps1" -Lang zh
if errorlevel 1 pause
