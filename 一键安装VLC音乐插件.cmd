@echo off
set "PKG_SELF=%~f0"
set "PKG_SRC=%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -EncodedCommand JABQAHIAbwBnAHIAZQBzAHMAUAByAGUAZgBlAHIAZQBuAGMAZQA9ACIAUwBpAGwAZQBuAHQAbAB5AEMAbwBuAHQAaQBuAHUAZQAiADsAJAB0AD0AWwBJAE8ALgBGAGkAbABlAF0AOgA6AFIAZQBhAGQAQQBsAGwAVABlAHgAdAAoACQAZQBuAHYAOgBQAEsARwBfAFMARQBMAEYALABbAFQAZQB4AHQALgBFAG4AYwBvAGQAaQBuAGcAXQA6ADoAVQBUAEYAOAApADsAJABrAD0AIgA6ADoAUABPAFcARQBSAFMASABFAEwATABfAFMATwBVAFIAQwBFAF8AQgBFAEwATwBXADoAOgBgAHIAYABuACIAOwAkAHAAPQAkAHQALgBJAG4AZABlAHgATwBmACgAJABrACkAOwBpAGYAKAAkAHAAIAAtAGwAdAAgADAAKQB7ACQAawA9ACIAOgA6AFAATwBXAEUAUgBTAEgARQBMAEwAXwBTAE8AVQBSAEMARQBfAEIARQBMAE8AVwA6ADoAYABuACIAOwAkAHAAPQAkAHQALgBJAG4AZABlAHgATwBmACgAJABrACkAfQA7ACQAYwBvAGQAZQA9ACQAdAAuAFMAdQBiAHMAdAByAGkAbgBnACgAJABwACsAJABrAC4ATABlAG4AZwB0AGgAKQA7AEkAbgB2AG8AawBlAC0ARQB4AHAAcgBlAHMAcwBpAG8AbgAgACQAYwBvAGQAZQA=
exit /b %ERRORLEVEL%
::POWERSHELL_SOURCE_BELOW::
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try {
    $sig = '[DllImport("kernel32.dll")] public static extern bool SetConsoleOutputCP(uint c); [DllImport("kernel32.dll")] public static extern bool SetConsoleCP(uint c);'
    $t = Add-Type -MemberDefinition $sig -Name 'CPOneClick' -Namespace Win32 -PassThru
    $t::SetConsoleOutputCP(65001) | Out-Null
    $t::SetConsoleCP(65001) | Out-Null
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
} catch {}
function Say([string]$Text, [int]$Color = -1) {
    if ($Color -ge 0) {
        $old = [Console]::ForegroundColor
        try { [Console]::ForegroundColor = [ConsoleColor]$Color } catch {}
        [Console]::WriteLine($Text)
        try { [Console]::ForegroundColor = $old } catch {}
    } else {
        [Console]::WriteLine($Text)
    }
}
function Wait-Enter {
    Say "" 11
    Say "按回车键关闭本窗口..." 11
    try { [void][Console]::In.ReadLine() } catch {}
}
function Check-VlcRunning {
    $vp = Get-Process -Name vlc -ErrorAction SilentlyContinue
    if ($vp) {
        Say "[提示] 检测到 VLC 正在运行。为避免文件被占用，建议先关闭 VLC（含右下角托盘图标）。" 14
        Say "       如果你已关闭，或希望继续尝试，请按回车继续..." 14
        try { [void][Console]::In.ReadLine() } catch {}
    }
}
function Get-Sha256Text([string]$Path) {
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return ([System.BitConverter]::ToString($sha.ComputeHash($bytes))) } finally { $sha.Dispose() }
}
function Write-Utf8NoBom([string]$Path, [string]$Text) {
    [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($false)))
}
function Apply-InstallVlcrc {
    $rc = Join-Path $env:APPDATA 'vlc\vlcrc'
    $rcDir = Split-Path $rc -Parent
    if (-not (Test-Path -LiteralPath $rcDir)) { $null = New-Item -ItemType Directory -Force -Path $rcDir }
    if (-not (Test-Path -LiteralPath $rc)) { Write-Utf8NoBom $rc "" }
    $bak = $rc + '.bak-before-netease-setup'
    if (-not (Test-Path -LiteralPath $bak)) { Copy-Item -LiteralPath $rc -Destination $bak -Force }
    $lines = [System.Collections.Generic.List[string]]::new()
    foreach ($l in [System.IO.File]::ReadAllLines($rc, [System.Text.Encoding]::UTF8)) { $lines.Add($l) }
    $hasExtra = $false; $hasIntf = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $l = $lines[$i]
        if ($l -match '^\s*extraintf\s*=') {
            $v = ($l -split '=', 2)[1]
            $tokens = @()
            foreach ($tok in ($v -split ',')) { $t2 = $tok.Trim(); if ($t2 -ne '' -and $t2 -ne 'luaintf') { $tokens += $t2 } }
            $tokens += 'luaintf'
            $lines[$i] = 'extraintf=' + ($tokens -join ',')
            $hasExtra = $true
        } elseif ($l -match '^\s*lua-intf\s*=') {
            $lines[$i] = 'lua-intf=netease_ticker'
            $hasIntf = $true
        }
    }
    if (-not $hasExtra) {
        $done = $false
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match '^#extraintf=') { $lines[$i] = 'extraintf=luaintf'; $done = $true; break }
        }
        if (-not $done) { $lines.Add('extraintf=luaintf') }
    }
    if (-not $hasIntf) {
        $done = $false
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match '^#lua-intf=') { $lines[$i] = 'lua-intf=netease_ticker'; $done = $true; break }
        }
        if (-not $done) { $lines.Add('lua-intf=netease_ticker') }
    }
    $nl = "`r`n"
    Write-Utf8NoBom $rc (($lines -join $nl) + $nl)
}
function Invoke-CoreInstall([string]$FromDir) {
    $luaRoot = Join-Path $env:APPDATA 'vlc\lua'
    $extDir = Join-Path $luaRoot 'extensions'
    $modDir = Join-Path $luaRoot 'modules'
    $intDir = Join-Path $luaRoot 'intf'
    foreach ($d in @($extDir, $modDir, $intDir)) {
        if (-not (Test-Path -LiteralPath $d)) { $null = New-Item -ItemType Directory -Force -Path $d }
    }
    $map = @(
        @{ N='netease_search.lua';   D=$extDir },
        @{ N='netease_lyrics.lua';   D=$extDir },
        @{ N='netease_playlist.lua'; D=$extDir },
        @{ N='netease_sources.lua';  D=$extDir },
        @{ N='netease_uninstall.lua';D=$extDir },
        @{ N='netease_lib.lua';      D=$modDir },
        @{ N='netease_ticker.lua';   D=$intDir }
    )
    foreach ($m in $map) {
        $s = Join-Path $FromDir $m.N
        if (-not (Test-Path -LiteralPath $s)) { throw ("插件包缺少文件：" + $m.N) }
        $dst = Join-Path $m.D $m.N
        try {
            Copy-Item -LiteralPath $s -Destination $dst -Force
        } catch {
            throw ("无法写入 " + $m.N + "（文件可能正被 VLC 占用，请完全关闭 VLC 后重试）：" + $_.Exception.Message)
        }
        if ((Get-Sha256Text $s) -ne (Get-Sha256Text $dst)) { throw ("文件写入校验未通过：" + $m.N) }
        Say ("  [已安装] " + $m.N) 10
    }
    Apply-InstallVlcrc
    Say "  [已配置] VLC 定时器接口（extraintf=luaintf，lua-intf=netease_ticker），主界面保持 Qt 不变" 10
}
function Invoke-CoreUninstall {
    $luaRoot = Join-Path $env:APPDATA 'vlc\lua'
    $extDir = Join-Path $luaRoot 'extensions'
    $modDir = Join-Path $luaRoot 'modules'
    $intDir = Join-Path $luaRoot 'intf'
    $count = 0
    $targets = @(
        (Join-Path $extDir 'netease_search.lua'),
        (Join-Path $extDir 'netease_lyrics.lua'),
        (Join-Path $extDir 'netease_playlist.lua'),
        (Join-Path $extDir 'netease_sources.lua'),
        (Join-Path $extDir 'netease_uninstall.lua'),
        (Join-Path $modDir 'netease_lib.lua'),
        (Join-Path $intDir 'netease_ticker.lua')
    )
    foreach ($f in $targets) {
        if (Test-Path -LiteralPath $f) {
            Remove-Item -LiteralPath $f -Force -ErrorAction Stop
            if (-not (Test-Path -LiteralPath $f)) {
                Say ("  [已删除] " + (Split-Path $f -Leaf)) 10
                $count++
            } else {
                throw ("未能删除 " + $f + "，请先关闭 VLC 后重试。")
            }
        }
    }
    $extraFiles = @(
        (Join-Path $luaRoot 'netease_now_playing.json'),
        (Join-Path $env:TEMP 'netease_lyrics.heartbeat')
    )
    foreach ($f in $extraFiles) {
        if (Test-Path -LiteralPath $f) {
            Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue
            if (-not (Test-Path -LiteralPath $f)) {
                Say ("  [已清理] " + (Split-Path $f -Leaf))
                $count++
            }
        }
    }
    $rc = Join-Path $env:APPDATA 'vlc\vlcrc'
    if (Test-Path -LiteralPath $rc) {
        $lines = [System.Collections.Generic.List[string]]::new()
        foreach ($l in [System.IO.File]::ReadAllLines($rc, [System.Text.Encoding]::UTF8)) { $lines.Add($l) }
        $changed = $false
        for ($i = 0; $i -lt $lines.Count; $i++) {
            $l = $lines[$i]
            if ($l -match '^\s*extraintf\s*=') {
                $v = ($l -split '=', 2)[1]
                $keep = @()
                foreach ($tok in ($v -split ',')) { $t2 = $tok.Trim(); if ($t2 -ne '' -and $t2 -ne 'luaintf') { $keep += $t2 } }
                $newline = if ($keep.Count -gt 0) { 'extraintf=' + ($keep -join ',') } else { '#extraintf=' }
                if ($newline -ne $l) { $lines[$i] = $newline; $changed = $true }
            } elseif ($l -match '^\s*lua-intf\s*=\s*netease_ticker\s*$') {
                $lines[$i] = '#lua-intf=dummy'; $changed = $true
            }
        }
        if ($changed) {
            $nl = "`r`n"
            Write-Utf8NoBom $rc (($lines -join $nl) + $nl)
            Say "  [已还原] vlcrc 定时器配置（保留原界面设置）" 10
        }
    }
    foreach ($d in @($extDir, $modDir, $intDir)) {
        if (Test-Path -LiteralPath $d) {
            if (@(Get-ChildItem -LiteralPath $d -Force).Count -eq 0) {
                Remove-Item -LiteralPath $d -Force -ErrorAction SilentlyContinue
            }
        }
    }
    Say ""
    Say ("卸载完成，共清理 " + $count + " 个插件相关文件。") 11
    $cfg = Join-Path $luaRoot 'netease_sources.json'
    if (Test-Path -LiteralPath $cfg) {
        Say ("你的自定义来源配置已保留在 " + $cfg + "（如需彻底删除请手动删除该文件）")
    }
    Say "请重新打开 VLC 使更改生效。" 11
}
try {
    Say "" 11
    Say "==========================================" 11
    Say "  VLC 多来源音乐插件 · 一键安装" 11
    Say "==========================================" 11
    Say ""
    Check-VlcRunning
    $from = $env:PKG_SRC
    if ([string]::IsNullOrWhiteSpace($from) -or -not (Test-Path -LiteralPath $from)) { $from = (Get-Location).Path }
    Say ("安装包目录：" + $from)
    Say "开始安装 7 个插件文件..."
    Invoke-CoreInstall $from
    Say ""
    Say "【安装成功】全部 7 个插件文件已安装到位！" 10
    Say "请重新打开 VLC，在顶部菜单「视图」中即可看到 5 个音乐插件菜单项（含音乐来源管理）。" 10
    Say "原配置已备份为 vlcrc.bak-before-netease-setup。"
    Wait-Enter
    exit 0
} catch {
    Say ""
    Say ("【安装未完成】" + $_.Exception.Message) 12
    Say "请确认已完整解压压缩包、并完全退出 VLC 后，重新双击本脚本。" 14
    Wait-Enter
    exit 1
}