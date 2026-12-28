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
    $t = Add-Type -MemberDefinition $sig -Name 'CPOneClickV5' -Namespace Win32 -PassThru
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
function Write-Utf8NoBom([string]$Path, [string]$Text) {
    $dir = Split-Path $Path -Parent
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Force -Path $dir }
    [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($false)))
}

$script:HTTP_PORT = '18089'
$script:HTTP_PASS = 'vlcMusicAgg2026'
$script:IsSandbox = -not [string]::IsNullOrWhiteSpace($env:MUSIC_TEST_APPDATA_VLC)

function Get-VlcConfigRoot {
    if ($script:IsSandbox) { return $env:MUSIC_TEST_APPDATA_VLC.TrimEnd('\') }
    return (Join-Path $env:APPDATA 'vlc')
}
function Get-VlcLuaRoot { return (Join-Path (Get-VlcConfigRoot) 'lua') }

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
        Say ("  [警告] WebView2 自动安装未完成：" + $_.Exception.Message) 12
    }
}

function Set-VlcrcInstall {
    $rcDir = Get-VlcConfigRoot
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
    Say "  [配置] 已写入 VLC 本地播放服务设置（仅监听 127.0.0.1，带密码保护，保留原有其它配置）" 10
}

function Set-VlcrcUninstall {
    $rc = Join-Path (Get-VlcConfigRoot) 'vlcrc'
    if (-not (Test-Path -LiteralPath $rc)) { return }
    $rawLines = [System.IO.File]::ReadAllLines($rc, [System.Text.Encoding]::UTF8)
    $out = New-Object System.Collections.Generic.List[string]
    $changed = $false
    foreach ($l in $rawLines) {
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
    if ($changed) { Write-Utf8NoBom $rc (($out.ToArray() -join "`r`n") + "`r`n"); Say "  [还原] 已还原本插件写入的 VLC 网络接口配置" 10 }
}

function Stop-MusicHost {
    if ($script:IsSandbox) { return }
    Get-Process -Name MusicScreen -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 500
    try {
        $procs = Get-CimInstance Win32_Process -Filter "Name='msedgewebview2.exe'" -ErrorAction SilentlyContinue
        foreach ($p in $procs) {
            if ($p.CommandLine -and $p.CommandLine.Contains('http\music\client\wv2data')) {
                Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
            }
        }
    } catch {}
    Start-Sleep -Milliseconds 300
}

function Remove-HostAutoStartAndShortcuts {
    if ($script:IsSandbox) { return }
    try {
        $lnk = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup\MusicPlayerPlugin.lnk'
        if (Test-Path -LiteralPath $lnk) { Remove-Item -LiteralPath $lnk -Force -ErrorAction SilentlyContinue }
    } catch {}
    try {
        foreach ($desk in @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('CommonDesktopDirectory'))) {
            if (-not $desk) { continue }
            foreach ($n in @('音乐聚合播放器.lnk', 'VLC音乐插件.lnk', 'Music聚合播放器.lnk')) {
                $p = Join-Path $desk $n
                if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue }
            }
        }
    } catch {}
}

function Expand-B64FileIfNeeded([string]$srcDir, [string]$clientDir, [string]$fileName) {
    $dst = Join-Path $clientDir $fileName
    $one = Join-Path $srcDir ($fileName + '.b64')
    $b64 = $null
    if (Test-Path -LiteralPath $one) {
        $b64 = ([System.IO.File]::ReadAllText($one)).Trim()
    } else {
        $chunks = @(Get-ChildItem -LiteralPath $srcDir -ErrorAction SilentlyContinue | Where-Object { $_.Name -like ($fileName + '.b64.*') } | Sort-Object Name)
        if ($chunks.Count -gt 0) {
            $sb = New-Object System.Text.StringBuilder
            foreach ($c in $chunks) { [void]$sb.Append(([System.IO.File]::ReadAllText($c.FullName)).Trim()) }
            $b64 = $sb.ToString()
        }
    }
    if ($b64) {
        $bytes = [Convert]::FromBase64String($b64)
        [System.IO.File]::WriteAllBytes($dst, $bytes)
        Say ("  [还原] 已还原组件 " + $fileName + "（" + $bytes.Length + " 字节）") 10
        return $true
    }
    return $false
}

function Compile-MusicScreen([string]$clientDir) {
    $cs = Join-Path $clientDir 'MusicScreen.cs'
    $exe = Join-Path $clientDir 'MusicScreen.exe'
    $cscCands = @(
        (Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'),
        (Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe')
    )
    $csc = $null
    foreach ($c in $cscCands) { if (Test-Path -LiteralPath $c) { $csc = $c; break } }
    if (-not $csc) { throw "未找到 Windows 自带 .NET Framework C# 编译器 csc.exe，无法编译内嵌宿主。" }
    $tmpOut = $exe + '.build'
    if (Test-Path -LiteralPath $tmpOut) { Remove-Item -LiteralPath $tmpOut -Force -ErrorAction SilentlyContinue }
    $refs = @(
        '/reference:System.dll', '/reference:System.Core.dll', '/reference:System.Drawing.dll',
        '/reference:System.Windows.Forms.dll', '/reference:System.Web.Extensions.dll',
        ('/reference:' + (Join-Path $clientDir 'Microsoft.Web.WebView2.Core.dll')),
        ('/reference:' + (Join-Path $clientDir 'Microsoft.Web.WebView2.WinForms.dll'))
    )
    $args = @('/nologo', '/target:winexe', '/platform:x64', '/codepage:65001', ('/out:' + $tmpOut)) + $refs + @($cs)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $csc
    $psi.Arguments = ($args | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $so = $p.StandardOutput.ReadToEnd()
    $se = $p.StandardError.ReadToEnd()
    $p.WaitForExit()
    if ($p.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $tmpOut)) {
        throw ("编译内嵌宿主失败：" + $so + " " + $se)
    }
    Copy-Item -LiteralPath $tmpOut -Destination $exe -Force
    Remove-Item -LiteralPath $tmpOut -Force -ErrorAction SilentlyContinue
    Say ("  [编译] 已使用系统自带编译器生成最新内嵌宿主 MusicScreen.exe（" + (Get-Item -LiteralPath $exe).Length + " 字节）") 10
}

function Set-CustomLuaBoot([string]$pkgCustomLua) {
    $httpDir = Join-Path (Get-VlcLuaRoot) 'http'
    if (-not (Test-Path -LiteralPath $httpDir)) { $null = New-Item -ItemType Directory -Force -Path $httpDir }
    $dst = Join-Path $httpDir 'custom.lua'
    $rawBlock = [System.IO.File]::ReadAllText($pkgCustomLua, [System.Text.Encoding]::UTF8)
    $bm = [regex]::Match($rawBlock, '(?s)-- >>> MusicAgg Boot Block.*?-- <<< MusicAgg Boot Block[^\r\n]*<<<')
    if (-not $bm.Success) { throw "custom.lua 模板缺少 MusicAgg Boot Block 标记" }
    $blockText = $bm.Value

    if (Test-Path -LiteralPath $dst) {
        $bak = $dst + '.bak-before-musicagg'
        if (-not (Test-Path -LiteralPath $bak)) { Copy-Item -LiteralPath $dst -Destination $bak -Force }
        $existing = [System.IO.File]::ReadAllText($dst, [System.Text.Encoding]::UTF8)
        $cleaned = [regex]::Replace($existing, '(?s)\r?\n*-- >>> MusicAgg Boot Block.*?-- <<< MusicAgg Boot Block[^\r\n]*<<<', '')
        Write-Utf8NoBom $dst ($cleaned.TrimEnd() + "`r`n`r`n" + $blockText + "`r`n")
    } else {
        $stock = [System.IO.File]::ReadAllText($pkgCustomLua, [System.Text.Encoding]::UTF8)
        Write-Utf8NoBom $dst $stock
    }
    Say "  [内嵌引导] 已幂等写入 VLC 自动内嵌启动块（双击原版 VLC 即自动内嵌，无需桌面图标或后台常驻）" 10
}

function Remove-CustomLuaBoot {
    $dst = Join-Path (Get-VlcLuaRoot) 'http\custom.lua'
    if (-not (Test-Path -LiteralPath $dst)) { return }
    $existing = [System.IO.File]::ReadAllText($dst, [System.Text.Encoding]::UTF8)
    $cleaned = [regex]::Replace($existing, '(?s)\r?\n*-- >>> MusicAgg Boot Block.*?-- <<< MusicAgg Boot Block[^\r\n]*<<<', '')
    Write-Utf8NoBom $dst ($cleaned.TrimEnd() + "`r`n")
}

function Sync-DirChildren([string]$src, [string]$dst) {
    if (-not (Test-Path -LiteralPath $src)) { return }
    if (-not (Test-Path -LiteralPath $dst)) { $null = New-Item -ItemType Directory -Force -Path $dst }
    foreach ($item in Get-ChildItem -LiteralPath $src -Force) {
        $target = Join-Path $dst $item.Name
        if ($item.PSIsContainer) {
            Sync-DirChildren $item.FullName $target
        } else {
            Copy-Item -LiteralPath $item.FullName -Destination $target -Force
        }
    }
}

function Find-PythonW {
    $cands = @()
    if ($env:VLC_MUSIC_PYTHONW) { $cands += $env:VLC_MUSIC_PYTHONW }
    $cands += @(
        'C:\Python315\pythonw.exe',
        'C:\Python314\pythonw.exe',
        'C:\Python313\pythonw.exe',
        'C:\Python312\pythonw.exe',
        (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python315\pythonw.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python314\pythonw.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python313\pythonw.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python312\pythonw.exe')
    )
    foreach ($c in $cands) { if ($c -and (Test-Path -LiteralPath $c)) { return $c } }
    try {
        $g = Get-Command pythonw.exe -ErrorAction SilentlyContinue
        if ($g -and $g.Source -and -not $g.Source.Contains('\WindowsApps\')) { return $g.Source }
    } catch {}
    return $null
}

function Invoke-PythonExeFromPythonW([string]$pythonw, [string]$argLine) {
    $pyExe = $pythonw -replace 'pythonw\.exe$', 'python.exe'
    $exe = if (Test-Path -LiteralPath $pyExe) { $pyExe } else { $pythonw }
    $tmpOut = Join-Path $env:TEMP ('music_py_check_' + [Guid]::NewGuid().ToString('N') + '.txt')
    try {
        $p = Start-Process -FilePath $exe -ArgumentList $argLine -Wait -PassThru -NoNewWindow -RedirectStandardOutput $tmpOut -RedirectStandardError $tmpOut
        $txt = if (Test-Path -LiteralPath $tmpOut) { [System.IO.File]::ReadAllText($tmpOut) } else { '' }
        return @{ ExitCode = $p.ExitCode; Output = $txt }
    } catch {
        return @{ ExitCode = 1; Output = $_.Exception.Message }
    } finally {
        if (Test-Path -LiteralPath $tmpOut) { Remove-Item -LiteralPath $tmpOut -Force -ErrorAction SilentlyContinue }
    }
}

function Ensure-NeuralTTSServer([string]$clientDst) {
    if ($env:MUSIC_SKIP_TTS -eq '1' -or $script:IsSandbox) { return }
    try {
        $pyw = Find-PythonW
        if (-not $pyw) {
            Say "  [语音服务] 未检测到 Python，正在自动安装微软官方 Python 3.12（供神经音色彩蛋使用，不影响听歌主功能）..." 14
            $inst = Join-Path $env:TEMP 'python-3.12.10-amd64.exe'
            Invoke-WebRequest -Uri 'https://www.python.org/ftp/python/3.12.10/python-3.12.10-amd64.exe' -OutFile $inst -UseBasicParsing -TimeoutSec 180
            Start-Process -FilePath $inst -ArgumentList '/quiet','InstallAllUsers=0','PrependPath=0','Include_test=0','Include_doc=0' -Wait
            Remove-Item -LiteralPath $inst -Force -ErrorAction SilentlyContinue
            $pyw = Join-Path $env:LOCALAPPDATA 'Programs\Python\Python312\pythonw.exe'
        }
        if (-not (Test-Path -LiteralPath $pyw)) { throw "未找到可用的 pythonw.exe" }

        $ttsDeps = Join-Path $clientDst 'tts_deps'
        if (-not (Test-Path -LiteralPath $ttsDeps)) { $null = New-Item -ItemType Directory -Force -Path $ttsDeps }
        $ttsPy = Join-Path $clientDst 'neural_tts_server.py'
        $checkCode = "import sys; sys.path.insert(0, r'$ttsDeps'); import edge_tts, aiohttp; print('EDGE_OK')"
        $chk = Invoke-PythonExeFromPythonW $pyw ("-c `"" + $checkCode + "`"")
        if ($chk.Output -notmatch 'EDGE_OK') {
            Say "  [语音服务] 正在为当前 Python 版本匹配安装 edge-tts 神经语音依赖（一次性，约 20~60 秒）..." 14
            $null = Invoke-PythonExeFromPythonW $pyw ("-m pip install --disable-pip-version-check --upgrade --target `"" + $ttsDeps + "`" edge-tts")
        }

        # 停掉旧的 neural_tts_server.py 进程（不动其它 python 进程）
        try {
            $oldPy = Get-CimInstance Win32_Process -Filter "Name='pythonw.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -and $_.CommandLine.Contains('neural_tts_server.py') }
            foreach ($op in $oldPy) { Stop-Process -Id $op.ProcessId -Force -ErrorAction SilentlyContinue }
        } catch {}
        Start-Sleep -Milliseconds 500

        # 开机自启注册表（只保留语音+拉起守护，不建桌面图标、不建任务栏常驻播放器）
        $rk = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
        Set-ItemProperty -Path $rk -Name 'VLCMusicNeuralTTS' -Value ('"' + $pyw + '" "' + $ttsPy + '"') -Force
        Write-Utf8NoBom (Join-Path $clientDst 'pythonw_path.txt') $pyw

        Start-Process -FilePath $pyw -ArgumentList ('"' + $ttsPy + '"') -WindowStyle Hidden
        $okPing = $false
        for ($i = 0; $i -lt 20; $i++) {
            Start-Sleep -Milliseconds 500
            try {
                $r = Invoke-RestMethod -Uri 'http://127.0.0.1:18090/ping' -TimeoutSec 2
                if ($r -and $r.ok) { $okPing = $true; break }
            } catch {}
        }
        if ($okPing) { Say "  [语音服务] 本地神经语音与一体拉起守护已就绪 (127.0.0.1:18090)" 10 }
        else { Say "  [提示] 语音服务首次预热较慢，彩蛋朗读会自动使用在线语音兜底，不影响播放。" 11 }
    } catch {
        Say ("  [提示] 神经语音服务配置跳过：" + $_.Exception.Message + "（不影响音乐播放，彩蛋会自动走在线语音兜底）") 11
    }
}

function Install-FromDir([string]$pkgDir) {
    foreach ($req in @('modules\netease_lib.lua', 'modules\netease_api.lua', 'extensions\netease_player.lua', 'music\index.html', 'music\api.json', 'client\MusicScreen.cs', 'client\neural_tts_server.py', 'client\launch_hidden.vbs', 'custom.lua')) {
        if (-not (Test-Path -LiteralPath (Join-Path $pkgDir $req))) { throw "安装包缺少必要文件：$req" }
    }

    if (-not $script:IsSandbox -and $env:MUSIC_SKIP_RUNTIME_CHECK -ne '1') { Ensure-WebView2Runtime }

    # 升级前先清掉旧版后台驻留宿主，防止 exe/dll 被占用导致复制失败
    Stop-MusicHost

    $luaRoot = Get-VlcLuaRoot
    $extDir = Join-Path $luaRoot 'extensions'
    $modDir = Join-Path $luaRoot 'modules'
    $intDir = Join-Path $luaRoot 'intf'
    $httpDir = Join-Path $luaRoot 'http'
    $musicDir = Join-Path $httpDir 'music'
    $clientDst = Join-Path $musicDir 'client'
    foreach ($d in @($extDir, $modDir, $intDir, $httpDir, $musicDir, $clientDst)) {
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
    foreach ($f in $legacy) {
        if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
    }

    # 2) 后端模块、扩展、页面、HTTP API 模板（完整部署现行 api.json，绝不退回旧残缺模板）
    Copy-Item -LiteralPath (Join-Path $pkgDir 'modules\netease_lib.lua') -Destination (Join-Path $modDir 'netease_lib.lua') -Force
    Copy-Item -LiteralPath (Join-Path $pkgDir 'modules\netease_api.lua') -Destination (Join-Path $modDir 'netease_api.lua') -Force
    Copy-Item -LiteralPath (Join-Path $pkgDir 'extensions\netease_player.lua') -Destination (Join-Path $extDir 'netease_player.lua') -Force
    Copy-Item -LiteralPath (Join-Path $pkgDir 'music\index.html') -Destination (Join-Path $musicDir 'index.html') -Force
    Copy-Item -LiteralPath (Join-Path $pkgDir 'music\api.json') -Destination (Join-Path $musicDir 'api.json') -Force
    Say "  [核心] 已安装多源核心库、聚合后端 API（含推荐新歌刷新）与「视图 → 音乐聚合播放器」单一菜单扩展" 10

    # 3) 宿主客户端：源码与脚本 + 二进制（包内有直接用；否则还原 .b64 并用 csc.exe 编译）
    foreach ($cf in @('MusicScreen.cs', 'launch_hidden.vbs', 'neural_tts_server.py')) {
        Copy-Item -LiteralPath (Join-Path $pkgDir ('client\' + $cf)) -Destination (Join-Path $clientDst $cf) -Force
    }
    $pkgClient = Join-Path $pkgDir 'client'
    foreach ($bin in @('Microsoft.Web.WebView2.Core.dll', 'Microsoft.Web.WebView2.WinForms.dll', 'WebView2Loader.dll', 'app.ico')) {
        $srcBin = Join-Path $pkgClient $bin
        if (Test-Path -LiteralPath $srcBin) {
            Copy-Item -LiteralPath $srcBin -Destination (Join-Path $clientDst $bin) -Force
        } else {
            $okDec = Expand-B64FileIfNeeded $pkgClient $clientDst $bin
            if (-not $okDec) { throw "安装包缺少组件 $bin（且无 .b64 可还原）" }
        }
    }
    $srcExe = Join-Path $pkgClient 'MusicScreen.exe'
    if (Test-Path -LiteralPath $srcExe) {
        Copy-Item -LiteralPath $srcExe -Destination (Join-Path $clientDst 'MusicScreen.exe') -Force
    } else {
        Compile-MusicScreen $clientDst
    }

    $srcTtsDeps = Join-Path $pkgClient 'tts_deps'
    if (Test-Path -LiteralPath $srcTtsDeps) {
        Sync-DirChildren $srcTtsDeps (Join-Path $clientDst 'tts_deps')
        Say "  [离线组件] 已部署随包预置的 edge-tts 语音依赖库" 10
    }

    # 根 http/index.html 跳转页
    $httpIdxSrc = Join-Path $pkgDir 'http_index.html'
    $httpIdxDst = Join-Path $httpDir 'index.html'
    if (Test-Path -LiteralPath $httpIdxSrc) { Copy-Item -LiteralPath $httpIdxSrc -Destination $httpIdxDst -Force }
    else { Write-Utf8NoBom $httpIdxDst '<!DOCTYPE html><html><head><meta charset="utf-8"><title>音乐聚合播放器</title></head><body style="background:#0d1668"><script>location.href="/music/";</script></body></html>' }

    # 4) custom.lua 幂等合并自动内嵌引导（不覆盖用户其它 custom.lua 内容）
    Set-CustomLuaBoot (Join-Path $pkgDir 'custom.lua')

    # 5) 同步 VLC 原生 HTTP 静态资源（避免嵌套成 css/css、requests/requests，绝不覆盖我们的 index.html/music/custom.lua）
    $vlcDir = Get-VlcInstallDir
    if ($vlcDir) {
        $srcHttp = Join-Path $vlcDir 'lua\http'
        if (Test-Path -LiteralPath $srcHttp) {
            foreach ($item in Get-ChildItem -LiteralPath $srcHttp -Force) {
                if ($item.Name -in @('index.html', 'music', 'custom.lua')) { continue }
                if ($item.PSIsContainer) { Sync-DirChildren $item.FullName (Join-Path $httpDir $item.Name) }
                else { Copy-Item -LiteralPath $item.FullName -Destination (Join-Path $httpDir $item.Name) -Force }
            }
        }
    }

    # 6) vlcrc 配置 + 清理旧版常驻/桌面快捷方式（不新建桌面图标与开机后台播放器）
    Set-VlcrcInstall
    Remove-HostAutoStartAndShortcuts

    # 7) 语音与一体拉起守护 + 热重载/拉起宿主
    Ensure-NeuralTTSServer $clientDst
    if (-not $script:IsSandbox) {
        $basic = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes(':' + $script:HTTP_PASS))
        $vp = Get-Process -Name vlc -ErrorAction SilentlyContinue
        if ($vp) {
            try {
                $null = Invoke-RestMethod -Uri ("http://127.0.0.1:" + $script:HTTP_PORT + "/music/api.json?action=ping&reload=1") -Headers @{ Authorization = "Basic $basic" } -TimeoutSec 8
                Say "  [热更新] 已在运行中的 VLC 内热重载后端模块（音乐不中断）" 10
            } catch {
                Say "  [提示] VLC 正在运行但 HTTP 尚未就绪；重启一次原版 VLC 即可自动启用内嵌播放器。" 11
            }
            try {
                $null = Invoke-RestMethod -Uri 'http://127.0.0.1:18090/launch_host?mode=open' -TimeoutSec 8
            } catch {}
        } else {
            Say "  [一体模式] 下次直接双击原版 VLC 即自动内嵌打开；关闭 VLC 时播放器与内核全部自动退出。" 11
        }
    }
}


function Stop-NeuralTTS {
    if ($script:IsSandbox) { return }
    try {
        $procs = Get-CimInstance Win32_Process -Filter "Name='pythonw.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -and $_.CommandLine.Contains('neural_tts_server.py') }
        foreach ($p in $procs) { Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue }
    } catch {}
}

function Invoke-CoreUninstall {
    Stop-MusicHost
    Stop-NeuralTTS
    if (-not $script:IsSandbox) {
        try { Remove-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'VLCMusicNeuralTTS' -Force -ErrorAction SilentlyContinue } catch {}
    }
    Remove-HostAutoStartAndShortcuts

    $luaRoot = Get-VlcLuaRoot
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
        (Join-Path $luaRoot 'music_hotkeys_status.json'),
        (Join-Path $luaRoot 'music_hotkeys_musicscreenrtold.json'),
        (Join-Path $luaRoot 'music_screen_state.txt'),
        (Join-Path $luaRoot 'music_screen_state_musicscreenrtold.txt'),
        (Join-Path $luaRoot 'music_screen_cmd.txt'),
        (Join-Path $luaRoot 'music_menu_bar.txt'),
        (Join-Path $luaRoot 'music_titlebar_cfg.txt'),
        (Join-Path $luaRoot 'musicagg_boot.log'),
        (Join-Path $luaRoot 'lua_ext_trace.log'),
        (Join-Path $luaRoot 'netease_url_meta.json'),
        (Join-Path $luaRoot 'netease_now_playing.json')
    )
    foreach ($f in $files) {
        if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue; $count++ }
    }
    foreach ($pat in @('netease_ctx_*.json', 'nm_cover_*.jpg')) {
        Remove-Item -Path (Join-Path $luaRoot $pat) -Force -ErrorAction SilentlyContinue
    }
    $musicDir = Join-Path $luaRoot 'http\music'
    if (Test-Path -LiteralPath $musicDir) { Remove-Item -LiteralPath $musicDir -Recurse -Force -ErrorAction SilentlyContinue; $count++ }

    # 还原 custom.lua（去掉我们的 Boot Block，保留用户原有内容）
    Remove-CustomLuaBoot

    # 根 index.html 若是我们的跳转页则还原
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
    Set-VlcrcUninstall
    Say ""
    Say ("卸载完成：已清理插件主体、内嵌宿主、后台进程与自启守护（共 " + $count + " 组），并还原 VLC 配置。") 11
    Say "已保留您的收藏 netease_favs.json、自定义音源 netease_sources.json 与自定义快捷键 music_hotkeys.json。" 11
    Say "若 VLC 当前正在运行，重启一次 VLC 即可让「视图」菜单项与 HTTP 接口彻底恢复。" 11
}


try {
    Say "" 11
    Say "==========================================" 11
    Say "  VLC 音乐聚合播放器 v5.0.0 · 一键卸载" 11
    Say "==========================================" 11
    Invoke-CoreUninstall
    Wait-Enter
    exit 0
} catch {
    Say ""
    Say ("【卸载出现异常】" + $_.Exception.Message) 12
    Wait-Enter
    exit 1
}
