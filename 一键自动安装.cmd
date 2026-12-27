@echo off
set "PKG_SELF=%~f0"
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
function Check-VlcRunning {
    if ($env:MUSIC_TEST_AUTOEXIT -eq '1') { return }
    $vp = Get-Process -Name vlc -ErrorAction SilentlyContinue
    if ($vp) {
        Say "[提示] 检测到 VLC 正在运行，安装/卸载后需要重启 VLC 才能生效。" 14
        Say "       建议先关闭 VLC（含右下角托盘图标）后再继续。如已准备好请按回车..." 14
        try { [void][Console]::In.ReadLine() } catch {}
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
        'D:\VLC', 'D:\VLC\', 'C:\Program Files\VideoLAN\VLC', 'C:\Program Files (x86)\VideoLAN\VLC',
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

function Write-ApiTemplate([string]$musicDir) {
    $apiCode = @'
<?vlc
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
    $luaRoot = Join-Path $env:APPDATA 'vlc\lua'
    $extDir = Join-Path $luaRoot 'extensions'
    $modDir = Join-Path $luaRoot 'modules'
    $intDir = Join-Path $luaRoot 'intf'
    $httpDir = Join-Path $luaRoot 'http'
    $musicDir = Join-Path $httpDir 'music'
    foreach ($d in @($extDir, $modDir, $intDir, $musicDir)) {
        if (-not (Test-Path -LiteralPath $d)) { $null = New-Item -ItemType Directory -Force -Path $d }
    }

    # 1) 清理旧版 5 个分散扩展与滚动定时器（合并为一个聚合入口）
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

    # 2) 安装新版模块与唯一扩展入口
    Copy-Item -LiteralPath (Join-Path $pkgDir 'netease_lib.lua') -Destination (Join-Path $modDir 'netease_lib.lua') -Force
    Copy-Item -LiteralPath (Join-Path $pkgDir 'netease_api.lua') -Destination (Join-Path $modDir 'netease_api.lua') -Force
    Copy-Item -LiteralPath (Join-Path $pkgDir 'netease_player.lua') -Destination (Join-Path $extDir 'netease_player.lua') -Force
    Say "  [核心] 已安装共享核心库、后端接口与「音乐聚合播放器」入口" 10

    # 3) 部署专属播放屏与后端 API 模板
    Copy-Item -LiteralPath (Join-Path $pkgDir 'music_player.html') -Destination (Join-Path $musicDir 'index.html') -Force
    # 部署插件专属播放屏宿主组件（MusicScreen，归属 VLC 主窗口、非浏览器外壳）
    $clientSrc = Join-Path $pkgDir 'client'
    if (Test-Path -LiteralPath (Join-Path $clientSrc 'MusicScreen.exe')) {
        $clientDst = Join-Path $musicDir 'client'
        if (-not (Test-Path -LiteralPath $clientDst)) { New-Item -ItemType Directory -Path $clientDst -Force | Out-Null }
        foreach ($cf in @('MusicScreen.exe','Microsoft.Web.WebView2.Core.dll','Microsoft.Web.WebView2.WinForms.dll','WebView2Loader.dll','app.ico')) {
            $cfp = Join-Path $clientSrc $cf
            if (Test-Path -LiteralPath $cfp) { Copy-Item -LiteralPath $cfp -Destination (Join-Path $clientDst $cf) -Force }
        }
        Say "  [专属窗口] 插件播放屏宿主组件已安装（菜单打开，任务栏归属 VLC）" 10
    }
    Write-ApiTemplate $musicDir
    $rootIdx = '<!DOCTYPE html><html><head><meta charset="utf-8"><title>音乐聚合播放器</title></head><body style="background:#0d1668"><script>location.href="/music/";</script></body></html>'
    Write-Utf8NoBom (Join-Path $httpDir 'index.html') $rootIdx
    Say "  [播放屏] 专属 YesPlayMusic 风格播放屏已部署" 10

    # 4) 把 VLC 原生 HTTP 资源（含 requests 目录）复制到用户 http 目录，避免用户目录接管后原生接口丢失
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
            Say ("  [兼容] 已从 VLC 安装目录同步原生 requests 接口：" + $vlcDir) 10
        } else { Say "  [提示] 找到 VLC 目录但未发现 lua\http 资源，已保留现有目录" 14 }
    } else { Say "  [提示] 未自动找到 VLC 安装目录（不影响聚合播放屏使用；原生网页遥控请求接口若缺失可忽略）" 14 }

    # 5) 写入 vlcrc 配置（保留自定义来源与收藏）
    Set-VlcrcInstall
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
        Say ("  正在下载最新聚合插件包：" + $u.Substring(0, [Math]::Min(42, $u.Length)) + "...") 11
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
    if (-not $ForceOnline -and $localDir -and (Test-Path -LiteralPath (Join-Path $localDir 'music_player.html'))) {
        Install-FromDir $localDir
        return
    }
    if (-not $ForceOnline -and $localDir -and (Test-Path -LiteralPath (Join-Path $localDir 'netease_lib.lua')) -and -not (Test-Path -LiteralPath (Join-Path $localDir 'music_player.html'))) {
        Say "  [提示] 当前目录缺少播放屏文件，自动切换为联网下载完整包安装..." 14
    }
    $pkg = Get-OnlinePackageDir
    try { Install-FromDir $pkg.PkgDir } finally {
        Remove-Item -LiteralPath $pkg.WorkDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-CoreUninstall {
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
        (Join-Path $luaRoot 'intf\netease_ticker.lua')
    )
    foreach ($f in $files) {
        if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue; $count++ }
    }
    # 删除专属播放屏目录并还原根 index.html（如 VLC 原生目录还在则恢复原版首页）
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
    # 清理本次会话缓存文件（保留自定义来源 netease_sources.json 与收藏夹 netease_favs.json）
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
    Say ("卸载完成，共清理 " + $count + " 项插件文件，并已还原 VLC 配置。") 11
    Say "请重新打开 VLC 使卸载完全生效。" 11
}

try {
    Say "" 11
    Say "==========================================" 11
    Say "  VLC 音乐聚合播放器 · 一键自动安装" 11
    Say "  聚合搜索 / 推荐歌单 / 逐句歌词 / 来源管理" 11
    Say "==========================================" 11
    Say ""
    Check-VlcRunning
    Say "[1/3] 开始从 GitHub 获取最新聚合插件包..." 11
    Invoke-CoreInstall "" -ForceOnline
    Say "[2/3] 核心与专属播放屏文件安装完成。" 11
    Say "[3/3] 本地服务配置完成。" 11
    Say ""
    Say "【安装成功】旧版分散插件已自动合并清理为 1 个入口！" 10
    Say "下一步：完全关闭并重新打开 VLC，点击顶部菜单「视图」→「音乐聚合播放器」，" 10
    Say "即可弹出专属 YesPlayMusic 风格播放屏幕（推荐新歌、发现分类、大封面+逐句滚动歌词）。" 11
    Say "若从旧版升级且仍看到旧 5 个菜单，重启 VLC 后即只保留唯一聚合入口。" 11
    Wait-Enter
    exit 0
} catch {
    Say ""
    Say ("【安装未完成】" + $_.Exception.Message) 12
    Say "你也可以使用 ZIP 完整包安装方式，或稍后网络畅通时重试。" 14
    Wait-Enter
    exit 1
}
