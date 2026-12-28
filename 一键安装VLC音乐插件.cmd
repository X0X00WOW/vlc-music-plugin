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
    $t = Add-Type -MemberDefinition $sig -Name 'CPOneClickAgg' -Namespace Win32 -PassThru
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
    } else { [Console]::WriteLine($Text) }
}
function Wait-Enter {
    if ($env:MUSIC_TEST_AUTOEXIT -eq '1') { return }
    Say "" 11
    Say "按回车键关闭本窗口..." 11
    try { [void][Console]::In.ReadLine() } catch {}
}
function Show-VlcRunningNotice {
    $vp = Get-Process -Name vlc -ErrorAction SilentlyContinue
    if ($vp) {
        Say "[提示] 检测到 VLC 正在运行：无需强制关闭音乐。" 14
        Say "       若是从旧版覆盖安装，装完后在 VLC 点一次「工具 → 插件和扩展 → 重新加载扩展」即可刷新顶部菜单对号（音乐不中断）。" 14
    }
}
function Write-Utf8NoBom([string]$Path, [string]$Text) {
    $dir = Split-Path $Path -Parent
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Force -Path $dir }
    [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($false)))
}

$script:HTTP_PORT = '18089'
$script:HTTP_PASS = 'vlcMusicAgg2026'

function Get-VlcInstallDir {
    if ($env:VLC_INSTALL_DIR -and (Test-Path -LiteralPath $env:VLC_INSTALL_DIR)) { return $env:VLC_INSTALL_DIR }
    $cands = @()
    foreach ($k in @('HKLM:\SOFTWARE\VideoLAN\VLC', 'HKLM:\SOFTWARE\WOW6432Node\VideoLAN\VLC', 'HKCU:\SOFTWARE\VideoLAN\VLC')) {
        try {
            $p = Get-ItemProperty -Path $k -ErrorAction SilentlyContinue
            if ($p -and $p.InstallDir) { $cands += [string]$p.InstallDir }
        } catch {}
    }
    $cands += @(
        'D:\VLC', 'C:\Program Files\VideoLAN\VLC', 'C:\Program Files (x86)\VideoLAN\VLC',
        'E:\VLC', 'D:\Program Files\VideoLAN\VLC', 'D:\Program Files (x86)\VideoLAN\VLC'
    )
    try {
        $proc = Get-Process -Name vlc -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($proc -and $proc.Path) { $cands += (Split-Path $proc.Path -Parent) }
    } catch {}
    foreach ($c in $cands) {
        if ([string]::IsNullOrWhiteSpace($c)) { continue }
        if (Test-Path -LiteralPath (Join-Path $c 'lua\http\requests')) { return $c.TrimEnd('\') }
    }
    return $null
}

function Ensure-WebView2Runtime {
    $guid = '{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
    $paths = @(
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\$guid",
        "HKLM:\SOFTWARE\Microsoft\EdgeUpdate\Clients\$guid",
        "HKCU:\SOFTWARE\Microsoft\EdgeUpdate\Clients\$guid"
    )
    foreach ($p in $paths) {
        try {
            $pv = (Get-ItemProperty -Path $p -Name pv -ErrorAction Stop).pv
            if ($pv -and $pv -ne '0.0.0.0') { Say "  [运行库] WebView2 Runtime 已就绪 ($pv)" 10; return }
        } catch {}
    }
    Say "  [运行库] 未检测到 WebView2 Runtime，正在自动下载安装微软官方运行库..." 14
    try {
        $setup = Join-Path $env:TEMP 'MicrosoftEdgeWebview2Setup.exe'
        Invoke-WebRequest -Uri 'https://go.microsoft.com/fwlink/p/?LinkId=2124703' -OutFile $setup -UseBasicParsing -TimeoutSec 120
        Start-Process -FilePath $setup -ArgumentList '/silent','/install' -Wait
        Remove-Item -LiteralPath $setup -Force -ErrorAction SilentlyContinue
        Say "  [运行库] WebView2 Runtime 安装完成" 10
    } catch {
        Say ("  [警告] WebView2 自动安装未完成：" + $_.Exception.Message + "；如打不开播放屏请手动安装微软 WebView2 Runtime。") 12
    }
}

function Set-VlcrcInstall {
    $rcDir = Join-Path $env:APPDATA 'vlc'
    if (-not (Test-Path -LiteralPath $rcDir)) { $null = New-Item -ItemType Directory -Force -Path $rcDir }
    $rc = Join-Path $rcDir 'vlcrc'
    if (-not (Test-Path -LiteralPath $rc)) { Write-Utf8NoBom $rc "" }
    $bak = Join-Path $rcDir 'vlcrc.bak-before-netease-setup'
    if (-not (Test-Path -LiteralPath $bak)) { Copy-Item -LiteralPath $rc -Destination $bak -Force }

    $rawLines = [System.IO.File]::ReadAllLines($rc, [System.Text.Encoding]::UTF8)
    $extraList = @()
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($l0 in $rawLines) {
        $l = $l0
        if ($l -match '^\s*#?\s*extraintf\s*=') {
            $v = ($l -replace '^\s*#?\s*extraintf\s*=\s*', '')
            foreach ($tok in ($v -split ',')) {
                $t2 = $tok.Trim()
                if ($t2 -ne '' -and $t2 -ne 'luaintf' -and $t2 -ne 'http' -and -not ($extraList -contains $t2)) { $extraList += $t2 }
            }
            continue
        }
        if ($l -match '^\s*#?\s*lua-intf\s*=\s*netease_ticker') { $out.Add('#lua-intf=dummy'); continue }
        if ($l -match '^\s*#?\s*(http-password|http-port|http-host)\s*=') { continue }
        $out.Add($l)
    }
    $extraList += 'http'
    $out.Add('extraintf=' + ($extraList -join ','))
    $out.Add('http-password=' + $script:HTTP_PASS)
    $out.Add('http-port=' + $script:HTTP_PORT)
    $out.Add('http-host=127.0.0.1')
    Write-Utf8NoBom $rc (($out.ToArray() -join "`r`n") + "`r`n")
    Say "  [配置] 已写入本地播放屏服务设置（仅监听 127.0.0.1，带密码保护）" 10
}

function Set-VlcrcUninstall {
    $rc = Join-Path $env:APPDATA 'vlc\vlcrc'
    if (-not (Test-Path -LiteralPath $rc)) { return }
    $rawLines = [System.IO.File]::ReadAllLines($rc, [System.Text.Encoding]::UTF8)
    $out = New-Object System.Collections.Generic.List[string]
    $changed = $false
    foreach ($l in $rawLines) {
        if ($l -match '^\s*#?\s*(http-password|http-port|http-host)\s*=\s*' + [regex]::Escape($script:HTTP_PASS)) { $changed = $true; continue }
        if ($l -match ('^\s*http-(password|port|host)\s*=\s*(' + $script:HTTP_PASS + '|' + $script:HTTP_PORT + '|127\.0\.0\.1)\s*$')) { $changed = $true; continue }
        if ($l -match '^\s*#?\s*extraintf\s*=') {
            $v = ($l -replace '^\s*#?\s*extraintf\s*=\s*', '')
            $keep = @()
            foreach ($tok in ($v -split ',')) {
                $t2 = $tok.Trim()
                if ($t2 -ne '' -and $t2 -ne 'http' -and $t2 -ne 'luaintf') { $keep += $t2 }
            }
            $nl = if ($keep.Count -gt 0) { 'extraintf=' + ($keep -join ',') } else { '#extraintf=' }
            $out.Add($nl); $changed = $true; continue
        }
        $out.Add($l)
    }
    if ($changed) { Write-Utf8NoBom $rc (($out.ToArray() -join "`r`n") + "`r`n"); Say "  [还原] 已还原 VLC 网络接口配置" 10 }
}

function Stop-MusicHost {
    Get-Process -Name MusicScreen -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 800
}

function Set-HostAutoStart([string]$exePath) {
    try {
        $startup = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup'
        if (-not (Test-Path -LiteralPath $startup)) { New-Item -ItemType Directory -Force -Path $startup | Out-Null }
        $lnk = Join-Path $startup 'MusicPlayerPlugin.lnk'
        $ws = New-Object -ComObject WScript.Shell
        $sc = $ws.CreateShortcut($lnk)
        $sc.TargetPath = $exePath
        $sc.Arguments = '/hidden'
        $sc.WindowStyle = 7
        $sc.Description = '音乐聚合播放器后台热键驻留'
        $sc.Save()
        Say "  [驻留] 已设置开机后台驻留（任务栏无多余图标，全局热键始终在线）" 10
    } catch {
        Say ("  [提示] 开机驻留快捷方式创建跳过：" + $_.Exception.Message) 14
    }
}

function Remove-HostAutoStart {
    try {
        $lnk = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup\MusicPlayerPlugin.lnk'
        if (Test-Path -LiteralPath $lnk) { Remove-Item -LiteralPath $lnk -Force -ErrorAction SilentlyContinue }
    } catch {}
}

function Write-ApiTemplate([string]$musicDir) {
    $apiCode = @'
<?vlc
if _GET.action == "ext_wake" then
    local ok1, ret1 = pcall(function()
        if vlc.object and vlc.object.playlist and vlc.var and vlc.var.trigger_callback then
            local pl = vlc.object.playlist()
            if pl then return vlc.var.trigger_callback(pl, "item-change") end
            return "no_playlist_obj"
        end
        return "no_api"
    end)
    if ok1 and ret1 ~= "no_playlist_obj" and ret1 ~= "no_api" then
        print('{"ok":true}')
    else
        print('{"ok":false,"detail":"' .. tostring(ret1):gsub('"', '') .. '"}')
    end
    return
end
if _GET.action == "cover_img" then
    local fname = tostring(_GET.name or "")
    if fname:match("^cov_[%d]+_[%d]+%.jpg$") or fname:match("^cov_[%d]+_[%d]+%.png$") then
        local fp = vlc.config.configdir() .. "/lua/http/music/cover_cache/" .. fname
        local f = nil
        if vlc.io and vlc.io.open then local okf, rf = pcall(vlc.io.open, fp, "rb"); if okf then f = rf end end
        if not f then local okf2, rf2 = pcall(io.open, fp, "rb"); if okf2 then f = rf2 end end
        if f then
            local data = f:read(16777216)
            f:close()
            if data and #data > 0 then
                print(data)
                return
            end
        end
    end
    print('{"ok":false,"msg":"cover not found"}')
    return
end
local paths = {
    vlc.config.configdir() .. "/lua/modules/netease_api.lua",
}
pcall(function()
    for _, d in ipairs(vlc.config.datadir_list("modules") or {}) do
        paths[#paths + 1] = d .. "/netease_api.lua"
    end
end)
local found = nil
for _, p in ipairs(paths) do
    local f = io.open(p, "rb")
    if f then f:close(); found = p; break end
end
if not found then
    print('{"ok":false,"msg":"netease_api.lua not found"}')
else
    if _GET.reload == "1" or not _G.__netease_api_mod then
        if _GET.reload == "1" then
            package.loaded["netease_lib"] = nil
            package.loaded["netease_api"] = nil
        end
        local chunk, err = loadfile(found)
        if not chunk then
            print('{"ok":false,"msg":"loadfile error"}')
        else
            local ok_m, m = pcall(chunk)
            if not ok_m then
                print('{"ok":false,"msg":"module init error"}')
            else
                _G.__netease_api_mod = m
            end
        end
    end
    local mod = _G.__netease_api_mod
    if mod then
        local lib_dir = found:match("^(.*)[/\\][^/\\]+$")
        if not package.path:find(lib_dir, 1, true) then
            package.path = lib_dir .. "/?.lua;" .. package.path
        end
        local lib = require "netease_lib"
        local ok, res = pcall(mod.handle, _GET)
        if not ok then res = { ok = false, msg = "handler error: " .. tostring(res) } end
        local ok_e, enc = pcall(lib.json_encode, res)
        if ok_e and type(enc) == "string" then print(enc)
        else print('{"ok":false,"msg":"json encode failed"}') end
    end
end
?>
'@
    Write-Utf8NoBom (Join-Path $musicDir 'api.json') ($apiCode -replace "`r?`n", "`r`n")
}

function Install-FromDir([string]$pkgDir) {
    foreach ($req in @('netease_lib.lua', 'netease_api.lua', 'netease_player.lua', 'music_player.html')) {
        if (-not (Test-Path -LiteralPath (Join-Path $pkgDir $req))) { throw "安装包缺少必要文件：$req" }
    }
    if (-not (Test-Path -LiteralPath (Join-Path $pkgDir 'client\MusicScreen.exe'))) { throw "安装包缺少宿主组件 client\MusicScreen.exe" }

    Ensure-WebView2Runtime

    # 覆盖安装前必须先停掉正在后台驻留的宿主，否则 exe 被占用会导致复制失败
    Stop-MusicHost

    $luaRoot = Join-Path $env:APPDATA 'vlc\lua'
    $extDir = Join-Path $luaRoot 'extensions'
    $modDir = Join-Path $luaRoot 'modules'
    $intDir = Join-Path $luaRoot 'intf'
    $httpDir = Join-Path $luaRoot 'http'
    $musicDir = Join-Path $httpDir 'music'
    foreach ($d in @($extDir, $modDir, $intDir, $musicDir)) {
        if (-not (Test-Path -LiteralPath $d)) { $null = New-Item -ItemType Directory -Force -Path $d }
    }

    # 1) 清理旧版分散扩展与定时器
    $legacy = @(
        (Join-Path $extDir 'netease_search.lua'),
        (Join-Path $extDir 'netease_lyrics.lua'),
        (Join-Path $extDir 'netease_playlist.lua'),
        (Join-Path $extDir 'netease_sources.lua'),
        (Join-Path $extDir 'netease_uninstall.lua'),
        (Join-Path $intDir 'netease_ticker.lua')
    )
    $removedOld = 0
    foreach ($f in $legacy) {
        if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue; $removedOld++ }
    }
    if ($removedOld -gt 0) { Say ("  [升级合并] 已清理旧版 " + $removedOld + " 个分散插件文件，合并为单一聚合入口") 11 }

    # 2) 安装模块与唯一扩展入口
    Copy-Item -LiteralPath (Join-Path $pkgDir 'netease_lib.lua') -Destination (Join-Path $modDir 'netease_lib.lua') -Force
    Copy-Item -LiteralPath (Join-Path $pkgDir 'netease_api.lua') -Destination (Join-Path $modDir 'netease_api.lua') -Force
    Copy-Item -LiteralPath (Join-Path $pkgDir 'netease_player.lua') -Destination (Join-Path $extDir 'netease_player.lua') -Force
    Say "  [核心] 已安装共享核心库、后端接口与「音乐聚合播放器」对号菜单扩展" 10

    # 3) 部署播放屏页面与专属内嵌宿主
    Copy-Item -LiteralPath (Join-Path $pkgDir 'music_player.html') -Destination (Join-Path $musicDir 'index.html') -Force
    $clientSrc = Join-Path $pkgDir 'client'
    $clientDst = Join-Path $musicDir 'client'
    if (-not (Test-Path -LiteralPath $clientDst)) { New-Item -ItemType Directory -Path $clientDst -Force | Out-Null }
    foreach ($cf in @('MusicScreen.exe','MusicScreen.cs','launch_hidden.vbs','Microsoft.Web.WebView2.Core.dll','Microsoft.Web.WebView2.WinForms.dll','WebView2Loader.dll','app.ico')) {
        $cfp = Join-Path $clientSrc $cf
        if (Test-Path -LiteralPath $cfp) { Copy-Item -LiteralPath $cfp -Destination (Join-Path $clientDst $cf) -Force }
    }
    Write-ApiTemplate $musicDir
    $rootIdx = '<!DOCTYPE html><html><head><meta charset="utf-8"><title>音乐聚合播放器</title></head><body style="background:#0d1668"><script>location.href="/music/";</script></body></html>'
    Write-Utf8NoBom (Join-Path $httpDir 'index.html') $rootIdx
    Say "  [播放屏] YesPlayMusic 深蓝播放屏与内嵌宿主（自适应铺满/留菜单栏）已部署" 10

    # 4) 同步 VLC 原生 HTTP 资源（保留原生 requests 接口可用）
    $vlcDir = Get-VlcInstallDir
    if ($vlcDir) {
        $srcHttp = Join-Path $vlcDir 'lua\http'
        if (Test-Path -LiteralPath $srcHttp) {
            foreach ($item in Get-ChildItem -LiteralPath $srcHttp -Force) {
                if ($item.Name -eq 'index.html' -or $item.Name -eq 'music') { continue }
                $destItem = Join-Path $httpDir $item.Name
                if ($item.PSIsContainer) {
                    Copy-Item -LiteralPath $item.FullName -Destination $destItem -Recurse -Force -ErrorAction SilentlyContinue
                } else {
                    Copy-Item -LiteralPath $item.FullName -Destination $destItem -Force -ErrorAction SilentlyContinue
                }
            }
        }
    }

    # 5) 写入 vlcrc 配置、开机驻留快捷方式
    Set-VlcrcInstall
    $exeDst = Join-Path $clientDst 'MusicScreen.exe'
    Set-HostAutoStart $exeDst

    # 6) 立即启动后台 /hidden 驻留（不弹界面），若 VLC 正在运行则顺手热重载后端模块
    try {
        Start-Process -FilePath $exeDst -ArgumentList '/hidden'
        Start-Sleep -Seconds 2
    } catch {}
    $pair = ':vlcMusicAgg2026'
    $basic = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes($pair))
    try {
        $null = Invoke-RestMethod -Uri ("http://127.0.0.1:" + $script:HTTP_PORT + "/music/api.json?action=ping&reload=1") -Headers @{ Authorization = "Basic $basic" } -TimeoutSec 5
        Say "  [热更新] 已热重载 VLC 后端模块，无需重启音乐" 10
    } catch {
        Say "  [提示] VLC 当前未在运行（或未开启 HTTP），下次启动 VLC 时自动加载最新模块。" 11
    }
}

function Get-OnlinePackageDir {
    $workDir = Join-Path $env:TEMP ('vlc_music_agg_' + [Guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Force -Path $workDir
    $zip = Join-Path $workDir 'pkg.zip'
    $urls = @(
        'https://github.com/X0X00WOW/vlc-music-plugin/archive/refs/heads/main.zip',
        'https://ghfast.top/https://github.com/X0X00WOW/vlc-music-plugin/archive/refs/heads/main.zip',
        'https://gh-proxy.com/https://github.com/X0X00WOW/vlc-music-plugin/archive/refs/heads/main.zip'
    )
    $downloaded = $false
    foreach ($u in $urls) {
        Say ("  正在下载最新聚合插件包：" + $u.Substring(0, [Math]::Min(46, $u.Length)) + "...") 11
        for ($i = 1; $i -le 2; $i++) {
            try {
                Invoke-WebRequest -Uri $u -OutFile $zip -UseBasicParsing -Headers @{ 'User-Agent' = 'Mozilla/5.0' } -TimeoutSec 90
                if ((Test-Path -LiteralPath $zip) -and (Get-Item -LiteralPath $zip).Length -gt 10240) { $downloaded = $true; break }
            } catch { Start-Sleep -Seconds 1 }
        }
        if ($downloaded) { break }
    }
    if (-not $downloaded) { Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue; throw "下载插件包失败，请检查网络是否能访问 GitHub 后重试。" }
    $dest = Join-Path $workDir 'src'
    Expand-Archive -LiteralPath $zip -DestinationPath $dest -Force
    $pkgDir = Join-Path $dest 'vlc-music-plugin-main'
    if (-not (Test-Path -LiteralPath (Join-Path $pkgDir 'netease_lib.lua'))) { throw "下载解压后的包文件不完整。" }
    return @{ WorkDir = $workDir; PkgDir = $pkgDir }
}

function Invoke-CoreInstall([string]$localDir, [switch]$ForceOnline) {
    if (-not $ForceOnline -and $localDir -and (Test-Path -LiteralPath (Join-Path $localDir 'client\MusicScreen.exe')) -and (Test-Path -LiteralPath (Join-Path $localDir 'music_player.html'))) {
        Install-FromDir $localDir
        return
    }
    if (-not $ForceOnline -and $localDir -and (Test-Path -LiteralPath (Join-Path $localDir 'netease_lib.lua'))) {
        Say "  [提示] 当前目录不是完整离线包，自动切换为联网下载完整包安装..." 14
    }
    $pkg = Get-OnlinePackageDir
    try { Install-FromDir $pkg.PkgDir } finally {
        Remove-Item -LiteralPath $pkg.WorkDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-CoreUninstall {
    Stop-MusicHost
    Remove-HostAutoStart
    $luaRoot = Join-Path $env:APPDATA 'vlc\lua'
    $count = 0
    $files = @(
        (Join-Path $luaRoot 'extensions\netease_player.lua'),
        (Join-Path $luaRoot 'extensions\netease_search.lua'),
        (Join-Path $luaRoot 'extensions\netease_lyrics.lua'),
        (Join-Path $luaRoot 'extensions\netease_playlist.lua'),
        (Join-Path $luaRoot 'extensions\netease_sources.lua'),
        (Join-Path $luaRoot 'extensions\netease_uninstall.lua'),
        (Join-Path $luaRoot 'modules\netease_lib.lua'),
        (Join-Path $luaRoot 'modules\netease_api.lua'),
        (Join-Path $luaRoot 'intf\netease_ticker.lua'),
        (Join-Path $luaRoot 'music_hotkeys.json'),
        (Join-Path $luaRoot 'music_hotkeys_status.json'),
        (Join-Path $luaRoot 'music_screen_state.txt'),
        (Join-Path $luaRoot 'music_screen_cmd.txt')
    )
    foreach ($f in $files) {
        if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue; $count++ }
    }
    $musicDir = Join-Path $luaRoot 'http\music'
    if (Test-Path -LiteralPath $musicDir) { Remove-Item -LiteralPath $musicDir -Recurse -Force -ErrorAction SilentlyContinue; $count++ }
    $httpDir = Join-Path $luaRoot 'http'
    $rootIdx = Join-Path $httpDir 'index.html'
    $vlcDir = Get-VlcInstallDir
    if ($rootIdx -and (Test-Path -LiteralPath $rootIdx)) {
        $txt = [System.IO.File]::ReadAllText($rootIdx)
        if ($txt.Contains('location.href="/music/"') -or $txt.Contains('url=/music/')) {
            $origIdx = if ($vlcDir) { Join-Path $vlcDir 'lua\http\index.html' } else { $null }
            if ($origIdx -and (Test-Path -LiteralPath $origIdx)) { Copy-Item -LiteralPath $origIdx -Destination $rootIdx -Force }
            else { Remove-Item -LiteralPath $rootIdx -Force -ErrorAction SilentlyContinue }
        }
    }
    foreach ($pat in @('netease_ctx_*.json', 'netease_url_meta.json', 'netease_now_playing.json')) {
        Remove-Item -Path (Join-Path $luaRoot $pat) -Force -ErrorAction SilentlyContinue
    }
    Set-VlcrcUninstall
    foreach ($d in @((Join-Path $luaRoot 'extensions'), (Join-Path $luaRoot 'modules'), (Join-Path $luaRoot 'intf'))) {
        if ((Test-Path -LiteralPath $d) -and @(Get-ChildItem -LiteralPath $d -Force).Count -eq 0) {
            Remove-Item -LiteralPath $d -Force -ErrorAction SilentlyContinue
        }
    }
    Say ""
    Say ("卸载完成，共清理 " + $count + " 项插件文件与后台驻留项，并已还原 VLC 配置。") 11
    Say "若在运行中的 VLC 里已加载过扩展菜单，可在「工具 → 插件和扩展」里禁用/移除或重启 VLC 即可彻底消失。" 11
}

try {
    Say "" 11
    Say "==========================================" 11
    Say "  VLC 音乐聚合播放器 v4.1 · 一键安装" 11
    Say "==========================================" 11
    Say ""
    Show-VlcRunningNotice
    $from = $env:PKG_SRC
    if ([string]::IsNullOrWhiteSpace($from) -or -not (Test-Path -LiteralPath $from)) { $from = (Get-Location).Path }
    Say ("安装包目录：" + $from)
    Invoke-CoreInstall $from
    Say ""
    Say "【安装成功】音乐聚合播放器已安装并在后台驻留！" 10
    Say "用法速览：" 11
    Say "  · 展开 / 收起同一个键：Ctrl + Alt + M（一下展开铺满 VLC，再一下收起且音乐照放）" 11
    Say "  · 进入键：Ctrl + Alt + O    仅收起键：Ctrl + Alt + H    彻底退出键：Ctrl + Alt + X" 11
    Say "  · 彻底退出也可长按 Esc（默认 5 秒，设置里 3~8 秒可调）" 11
    Say "  · 菜单开关：VLC 顶部「视图」→「音乐聚合播放器」（打 ✓ 进入，再点去 ✓ 退出）" 11
    Say "  · 若旧版 VLC 菜单尚未变成单一对号项：点一次「工具 → 插件和扩展 → 重新加载扩展」即可（音乐不断）" 14
    Say "  · 全部快捷键可在播放屏「设置」里点击直接录制修改！" 10
    Wait-Enter
    exit 0
} catch {
    Say ""
    Say ("【安装未完成】" + $_.Exception.Message) 12
    Say "请确认完整解压 ZIP 后再双击；或改用单文件联网「一键自动安装.cmd」。" 14
    Wait-Enter
    exit 1
}

