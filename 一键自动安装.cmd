@echo off
set "PKG_SELF=%~f0"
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
$workDir = Join-Path $env:TEMP 'vlc_music_oneclick_setup'
try {
    Say "" 11
    Say "==================================================" 11
    Say "   VLC 多来源音乐插件 - 一键自动安装" 11
    Say "   自动下载、自动解压、自动安装，全程无需手动摆放文件" 11
    Say "==================================================" 11
    Say ""
    Check-VlcRunning

    if (Test-Path -LiteralPath $workDir) { Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue }
    $null = New-Item -ItemType Directory -Force -Path $workDir

    Say "[1/4] 正在从 GitHub 公开仓库下载最新插件包，请稍候..." 11
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls13
    $zip = Join-Path $workDir 'pkg.zip'
    $urls = @(
        'https://github.com/X0X00WOW/vlc-music-plugin/archive/refs/heads/main.zip',
        'https://codeload.github.com/X0X00WOW/vlc-music-plugin/zip/refs/heads/main'
    )
    $downloaded = $false
    foreach ($u in $urls) {
        for ($tryN = 1; $tryN -le 2; $tryN++) {
            try {
                Invoke-WebRequest -Uri $u -OutFile $zip -UseBasicParsing -Headers @{ 'User-Agent' = 'Mozilla/5.0' } -TimeoutSec 90
                if ((Test-Path -LiteralPath $zip) -and (Get-Item -LiteralPath $zip).Length -gt 10240) { $downloaded = $true; break }
            } catch {
                Start-Sleep -Seconds 2
            }
        }
        if ($downloaded) { break }
    }
    if (-not $downloaded) { throw "从 GitHub 下载插件压缩包失败，请检查网络是否能访问 github.com 后重试。" }
    Say ("  插件包已下载（" + (Get-Item -LiteralPath $zip).Length + " 字节）") 10

    Say "[2/4] 正在自动解压..." 11
    $dest = Join-Path $workDir 'src'
    Expand-Archive -LiteralPath $zip -DestinationPath $dest -Force
    $pkgDir = Join-Path $dest 'vlc-music-plugin-main'
    if (-not (Test-Path -LiteralPath (Join-Path $pkgDir 'netease_lib.lua'))) { throw "解压后的插件包文件不完整。" }
    Say "  解压完成，文件完整。" 10

    Say "[3/4] 正在安装插件到 VLC 目录..." 11
    Invoke-CoreInstall $pkgDir

    Say "[4/4] 正在清理下载的临时文件..." 11
    Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
    Say "  临时文件已清理。" 10

    Say ""
    Say "【安装成功】全部搞定！插件已自动安装完成！" 10
    Say "现在重新打开 VLC，点击顶部菜单「视图」即可看到全部 5 个音乐插件（含音乐来源管理）。" 10
    Say "提示：如原 VLC 有配置，已自动备份为 vlcrc.bak-before-netease-setup。"
    Wait-Enter
    exit 0
} catch {
    Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
    Say ""
    Say ("【安装未完成】" + $_.Exception.Message) 12
    Say "你也可以在 README 里改用「一键下载完整压缩包 ZIP」手动下载后解压安装。" 14
    Wait-Enter
    exit 1
}