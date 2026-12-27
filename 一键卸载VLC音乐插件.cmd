@echo off
chcp 65001 >nul
setlocal enabledelayedexpansion
title 卸载 VLC 音乐插件

set "EXTDIR=%APPDATA%\vlc\lua\extensions"
set "INTFDIR=%APPDATA%\vlc\lua\intf"
set "MODDIR=%APPDATA%\vlc\lua\modules"
set "COUNT=0"

echo.
echo ==========================================
echo   VLC 音乐插件 · 一键卸载
echo ==========================================
echo.

for %%F in (netease_search.lua netease_lyrics.lua netease_playlist.lua netease_sources.lua netease_uninstall.lua) do (
    if exist "%EXTDIR%\%%F" (
        del /f /q "%EXTDIR%\%%F"
        if exist "%EXTDIR%\%%F" (
            echo [失败] 无法删除 %%F（可能正在被占用，请先关闭 VLC 再试）
        ) else (
            echo [已删除] %%F
            set /a COUNT+=1
        )
    )
)

if exist "%INTFDIR%\netease_ticker.lua" (
    del /f /q "%INTFDIR%\netease_ticker.lua"
    if exist "%INTFDIR%\netease_ticker.lua" (
        echo [失败] 无法删除 netease_ticker.lua（请先关闭 VLC 再试）
    ) else (
        echo [已删除] netease_ticker.lua
        set /a COUNT+=1
    )
)

if exist "%MODDIR%\netease_lib.lua" (
    del /f /q "%MODDIR%\netease_lib.lua"
    if exist "%MODDIR%\netease_lib.lua" (
        echo [失败] 无法删除 netease_lib.lua（请先关闭 VLC 再试）
    ) else (
        echo [已删除] netease_lib.lua（共享核心模块）
        set /a COUNT+=1
    )
)
if exist "%APPDATA%\vlc\lua\netease_now_playing.json" (
    del /f /q "%APPDATA%\vlc\lua\netease_now_playing.json"
    if not exist "%APPDATA%\vlc\lua\netease_now_playing.json" (
        echo [已清理] 播放记录缓存 netease_now_playing.json
        set /a COUNT+=1
    )
)

if exist "%TEMP%\netease_lyrics.heartbeat" (

    del /f /q "%TEMP%\netease_lyrics.heartbeat"
    if not exist "%TEMP%\netease_lyrics.heartbeat" (
        echo [已清理] 歌词心跳文件
        set /a COUNT+=1
    )
)

powershell -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference='Stop'; $rc=Join-Path $env:APPDATA 'vlc\vlcrc'; if(Test-Path -LiteralPath $rc){ $lines=[System.Collections.Generic.List[string]]::new(); foreach($l in [System.IO.File]::ReadAllLines($rc,[System.Text.Encoding]::UTF8)){ $lines.Add($l) }; $changed=$false; for($i=0;$i -lt $lines.Count;$i++){ $l=$lines[$i]; if($l -match '^\s*extraintf\s*='){ $v=($l -split '=',2)[1]; $keep=@(); foreach($tok in ($v -split ',')){ $t=$tok.Trim(); if($t -ne '' -and $t -ne 'luaintf'){ $keep += $t } }; if($keep.Count -gt 0){ $newline='extraintf=' + ($keep -join ',') } else { $newline='#extraintf=' }; if($newline -ne $l){ $lines[$i]=$newline; $changed=$true } } elseif($l -match '^\s*lua-intf\s*=\s*netease_ticker\s*$'){ $lines[$i]='#lua-intf=dummy'; $changed=$true } }; if($changed){ $nl=[string][char]13+[string][char]10; [System.IO.File]::WriteAllText($rc,(($lines -join $nl) + $nl),(New-Object System.Text.UTF8Encoding($false))); Write-Output '[已清理] vlcrc 定时器配置' } }"
if errorlevel 1 echo [警告] vlcrc 配置未能自动清理，请手动检查 %APPDATA%\vlc\vlcrc 中的 extraintf 和 lua-intf

rmdir "%EXTDIR%" 2>nul
if not exist "%EXTDIR%" echo [已清理] 空的 extensions 目录
rmdir "%INTFDIR%" 2>nul
rmdir "%MODDIR%" 2>nul
if not exist "%MODDIR%" echo [已清理] 空的 modules 目录
if not exist "%INTFDIR%" echo [已清理] 空的 intf 目录

echo.
if %COUNT% GTR 0 (
    echo 卸载完成，共清理 %COUNT% 个插件相关文件。
) else (
    echo 没有发现已安装的 VLC 音乐插件文件。
)
if exist "%APPDATA%\vlc\lua\netease_sources.json" ( echo 你的自定义来源配置已保留在 %APPDATA%\vlc\lua\netease_sources.json（如需彻底删除请手动删掉该文件） )
echo 请重新打开 VLC 使更改生效。
echo.
pause
endlocal
