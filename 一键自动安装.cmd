@echo off
chcp 65001 >nul
setlocal
title VLC 音乐插件 - 一键自动下载安装

echo.
echo ==================================================
echo    VLC 多来源音乐插件 - 一键自动安装
echo    只需运行本文件，自动下载、解压并完成安装
echo ==================================================
echo.

tasklist /FI "IMAGENAME eq vlc.exe" 2>nul | find /I "vlc.exe" >nul
if not errorlevel 1 (
    echo [提示] 检测到 VLC 正在运行，请先关闭 VLC 播放器（防止文件被占用）。
    echo 关闭 VLC 后，回到本窗口按任意键继续安装...
    pause >nul
)

set "WORK=%TEMP%\vlc_music_oneclick_setup"
if exist "%WORK%" rd /s /q "%WORK%" >nul 2>nul
mkdir "%WORK%" >nul 2>nul

echo [1/3] 正在从 GitHub 公开仓库下载最新插件包，请稍候...
powershell -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference='Stop'; [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; $work=Join-Path $env:TEMP 'vlc_music_oneclick_setup'; $zip=Join-Path $work 'pkg.zip'; $dest=Join-Path $work 'src'; Invoke-WebRequest -Uri 'https://github.com/X0X00WOW/vlc-music-plugin/archive/refs/heads/main.zip' -OutFile $zip -UseBasicParsing -Headers @{'User-Agent'='Mozilla/5.0'} -TimeoutSec 120; Expand-Archive -LiteralPath $zip -DestinationPath $dest -Force; Write-Host '[完成] 插件包已下载并自动解压'"

if errorlevel 1 (
    echo.
    echo [失败] 自动下载或解压失败，请检查网络连接（是否能正常打开 github.com）。
    echo 你也可以直接用 README 里的「一键下载完整压缩包 ZIP」手动下载后解压安装。
    rd /s /q "%WORK%" >nul 2>nul
    echo.
    pause
    exit /b 1
)

set "PKGDIR=%WORK%\src\vlc-music-plugin-main"
if not exist "%PKGDIR%\netease_lib.lua" (
    echo [失败] 解压后的插件文件不完整，请重试。
    rd /s /q "%WORK%" >nul 2>nul
    pause
    exit /b 1
)

echo [2/3] 下载解压成功！下面自动执行安装脚本（请勿关闭本窗口）...
echo --------------------------------------------------
call "%PKGDIR%\一键安装VLC音乐插件.cmd"
set "RC=%ERRORLEVEL%"
echo --------------------------------------------------

echo [3/3] 正在清理下载的临时文件...
rd /s /q "%WORK%" >nul 2>nul

echo.
if "%RC%"=="0" (
    echo 全部搞定！现在重新打开 VLC，点击顶部菜单「视图」即可看到音乐插件。
) else (
    echo 安装脚本返回了非零状态，如未安装成功请关闭 VLC 后重试本脚本。
)
echo.
pause
endlocal
