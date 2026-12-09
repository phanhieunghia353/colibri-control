@echo off
rem Colibri Control: menu bat/tat, trang thai va so do cho colibri.
rem Nhan dup de mo. Them tham so de chay nhanh, vi du:
rem     Colibri.bat -Action start      bat
rem     Colibri.bat -Action stop       tat
rem     Colibri.bat -Action status     xem trang thai
rem     Colibri.bat -Action dash       in bang so do
rem     Colibri.bat -Action threads    xem so luong CPU va cac lua chon
rem     Colibri.bat -Action threads -Value 12       dat 12 luong (default: colibri tu chon)
rem     Colibri.bat -Action models                  liet ke model GGUF tim thay
rem     Colibri.bat -Action use-model -Value 2      dung model so 2 (hoac duong dan file .gguf)
rem     Colibri.bat -Action folders                 xem cac thu muc tim model
rem     Colibri.bat -Action add-folder -Value D:\models    them thu muc (remove-folder de bo)
rem     Colibri.bat -Action ram                     xem muc RAM va bo dem du kien
rem     Colibri.bat -Action ram -Value 16           co dinh 16 GB (auto: tu dong)
setlocal
chcp 65001 >nul
title Colibri Control
cd /d "%~dp0"
set "CCTL_MENU_PS1=%~dp0menu\colibri-menu.ps1"
where pwsh >nul 2>&1
if not errorlevel 1 (
    pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%CCTL_MENU_PS1%" %*
) else (
    powershell -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%CCTL_MENU_PS1%" %*
)
set "CCTL_RC=%ERRORLEVEL%"
rem chi dung cho khi mo bang nhan dup (khong co tham so), de script/agent khong bi treo
if "%~1"=="" if not "%CCTL_RC%"=="0" pause
exit /b %CCTL_RC%
