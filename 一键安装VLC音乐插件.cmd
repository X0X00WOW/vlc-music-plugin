@echo off
chcp 65001 >nul
setlocal enabledelayedexpansion
title 安装 VLC 多来源音乐插件

set "SRC=%~dp0"
set "VLCDIR=%APPDATA%\vlc"
set "EXTDIR=%VLCDIR%\lua\extensions"
set "INTFDIR=%VLCDIR%\lua\intf"
set "MODDIR=%VLCDIR%\lua\modules"
set "FAIL=0"

echo.
echo ==========================================
echo   VLC 多来源音乐插件 · 一键安装（含来源管理入口）
echo ==========================================
echo.

if not exist "%EXTDIR%" mkdir "%EXTDIR%"
if not exist "%INTFDIR%" mkdir "%INTFDIR%"
if not exist "%MODDIR%" mkdir "%MODDIR%"

for %%F in (netease_search.lua netease_lyrics.lua netease_playlist.lua netease_sources.lua netease_uninstall.lua) do (
    if not exist "%SRC%%%F" (
        echo [缺失] %%F
        set "FAIL=1"
    ) else (
        copy /y "%SRC%%%F" "%EXTDIR%\%%F" >nul
        if errorlevel 1 (
            echo [失败] 无法复制 %%F（请先关闭 VLC 再试）
            set "FAIL=1"
        ) else (
            echo [已安装] %%F
        )
    )
)
if not exist "%SRC%netease_lib.lua" (
    echo [缺失] netease_lib.lua（共享核心模块）
    set "FAIL=1"
) else (
    copy /y "%SRC%netease_lib.lua" "%MODDIR%\netease_lib.lua" >nul
    if errorlevel 1 (
        echo [失败] 无法复制 netease_lib.lua（请先关闭 VLC 再试）
        set "FAIL=1"
    ) else (
        echo [已安装] netease_lib.lua（共享核心模块：多源搜索/歌词/接口解析）
    )
)
if not exist "%SRC%netease_ticker.lua" (

    echo [缺失] netease_ticker.lua
    set "FAIL=1"
) else (
    copy /y "%SRC%netease_ticker.lua" "%INTFDIR%\netease_ticker.lua" >nul
    if errorlevel 1 (
        echo [失败] 无法复制 netease_ticker.lua（请先关闭 VLC 再试）
        set "FAIL=1"
    ) else (
        echo [已安装] netease_ticker.lua（逐句滚动定时器）
    )
)

if "%FAIL%"=="1" (
    echo.
    echo 安装未完成：请确认已把压缩包完整解压到普通文件夹，并且 VLC 已经关闭，再重新运行本脚本。
    echo.
    pause
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference='Stop'; $rc=Join-Path $env:APPDATA 'vlc\vlcrc'; if(-not (Test-Path -LiteralPath $rc)){ $null=New-Item -ItemType Directory -Force -Path (Split-Path $rc); [System.IO.File]::WriteAllText($rc,'',(New-Object System.Text.UTF8Encoding($false))) }; $bak=$rc + '.bak-before-netease-setup'; if(-not (Test-Path -LiteralPath $bak)){ Copy-Item -LiteralPath $rc -Destination $bak -Force }; $lines=[System.Collections.Generic.List[string]]::new(); foreach($l in [System.IO.File]::ReadAllLines($rc,[System.Text.Encoding]::UTF8)){ $lines.Add($l) }; $hasExtra=$false; $hasIntf=$false; for($i=0;$i -lt $lines.Count;$i++){ $l=$lines[$i]; if($l -match '^\s*extraintf\s*='){ $v=($l -split '=',2)[1]; $tokens=@(); foreach($tok in ($v -split ',')){ $t=$tok.Trim(); if($t -ne '' -and $t -ne 'luaintf'){ $tokens += $t } }; $tokens += 'luaintf'; $lines[$i]='extraintf=' + ($tokens -join ','); $hasExtra=$true } elseif($l -match '^\s*lua-intf\s*='){ $lines[$i]='lua-intf=netease_ticker'; $hasIntf=$true } }; if(-not $hasExtra){ $done=$false; for($i=0;$i -lt $lines.Count;$i++){ if($lines[$i] -match '^#extraintf='){ $lines[$i]='extraintf=luaintf'; $done=$true; break } }; if(-not $done){ $lines.Add('extraintf=luaintf') } }; if(-not $hasIntf){ $done=$false; for($i=0;$i -lt $lines.Count;$i++){ if($lines[$i] -match '^#lua-intf='){ $lines[$i]='lua-intf=netease_ticker'; $done=$true; break } }; if(-not $done){ $lines.Add('lua-intf=netease_ticker') } }; $nl=[string][char]13+[string][char]10; [System.IO.File]::WriteAllText($rc,(($lines -join $nl) + $nl),(New-Object System.Text.UTF8Encoding($false)))"

if errorlevel 1 (
    echo [失败] 无法更新 VLC 配置文件 vlcrc
    echo 请手动在 %APPDATA%\vlc\vlcrc 中加入：extraintf=luaintf 和 lua-intf=netease_ticker
    echo.
    pause
    exit /b 1
)
echo [已配置] VLC 定时器接口（extraintf=luaintf，lua-intf=netease_ticker）

echo.
echo 安装完成！请重新打开 VLC，在顶部菜单「视图」中即可看到 5 个音乐插件菜单项（含“音乐来源管理”）。
echo 原配置已备份为 vlcrc.bak-before-netease-setup。
echo.
pause
endlocal
