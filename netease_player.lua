--[[
    VLC 音乐聚合播放器 - 唯一菜单扩展入口
    位置：VLC 顶部菜单「视图」->「音乐聚合播放器」
    点击后用独立应用窗口（Edge/Chrome --app 模式）打开专属 HTML 播放屏
]]

local PORT_DEFAULT = 18089

function descriptor()
    return {
        title = "音乐聚合播放器",
        version = "2.0.0",
        author = "VLC Music Aggregator",
        url = "https://github.com/X0X00WOW/vlc-music-plugin",
        capabilities = {}
    }
end

--------------------------------------------------------------------
-- 基础编码工具（纯 Lua 5.1，用于 Basic Auth 请求头）
--------------------------------------------------------------------
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function base64_enc(data)
    return ((data:gsub(".", function(x)
        local r, b = "", x:byte()
        for i = 8, 1, -1 do r = r .. (b % 2^i - b % 2^(i - 1) > 0 and "1" or "0") end
        return r
    end) .. "0000"):gsub("%d%d%d?%d?%d?%d?", function(x)
        if #x < 6 then return "" end
        local c = 0
        for i = 1, 6 do c = c + (x:sub(i, i) == "1" and 2^(6 - i) or 0) end
        return B64:sub(c + 1, c + 1)
    end) .. ({ "", "==", "=" })[#data % 3 + 1])
end

local function config_dir()
    local d = nil
    pcall(function() d = vlc.config.configdir() end)
    if not d or d == "" then d = (os.getenv("APPDATA") or ".") .. "\\vlc" end
    return d
end

local function get_http_port()
    local port = tonumber(vlc.config.get("http-port") or 0) or 0
    if port < 1024 or port > 65535 then port = PORT_DEFAULT end
    return port
end

local function get_http_pass()
    local pw = tostring(vlc.config.get("http-password") or "")
    if pw == "" or pw == "false" then
        pw = "vlcMusicAgg2026"
    end
    return pw
end

local function http_auth_header()
    return "Authorization: Basic " .. base64_enc(":" .. get_http_pass()) .. "\r\n"
end

-- 用 vlc.net 函数式 TCP 接口探测本地 HTTP 服务（与 netease_lib 同套接口）
local function probe_local_http(timeout_ms)
    local port = get_http_port()
    if not (vlc.net and vlc.net.connect_tcp and vlc.net.send and vlc.net.recv) then return false end
    local ok_c, fd = pcall(vlc.net.connect_tcp, "127.0.0.1", port)
    if not ok_c or type(fd) ~= "number" or fd < 0 then return false end
    local function close_fd() pcall(vlc.net.close, fd) end
    local req = "GET /music/api.json?action=ping HTTP/1.0\r\nHost: 127.0.0.1:" .. port .. "\r\n" .. http_auth_header() .. "Connection: close\r\n\r\n"
    local ok_s, n = pcall(vlc.net.send, fd, req, #req)
    if not ok_s or type(n) ~= "number" or n <= 0 then close_fd(); return false end
    local buf = ""
    -- 固定最多 4 轮，每轮 poll 最多阻塞 150ms，总耗时硬上限 600ms，绝不死循环
    for _ = 1, 4 do
        local pf = { [fd] = (vlc.net.POLLIN or 1) }
        local okp, pr = true, 1
        if vlc.net.poll then okp, pr = pcall(vlc.net.poll, pf, 120) end
        if (not vlc.net.poll) or (okp and type(pr) == "number" and pr > 0) then
            local ok_r, data = pcall(vlc.net.recv, fd, 2048)
            if ok_r and type(data) == "string" and #data > 0 then
                buf = buf .. data
                if buf:find("\r\n\r\n", 1, true) then break end
            end
        end
    end
    close_fd()
    if buf:find("200 OK", 1, true) then return true end
    return false, "服务未就绪"
end

local function find_browser_app()
    local candidates = {}
    local pf86 = os.getenv("ProgramFiles(x86)") or "C:\\Program Files (x86)"
    local pf = os.getenv("ProgramFiles") or "C:\\Program Files"
    local lad = os.getenv("LOCALAPPDATA") or ""
    candidates[#candidates + 1] = pf86 .. "\\Microsoft\\Edge\\Application\\msedge.exe"
    candidates[#candidates + 1] = pf .. "\\Microsoft\\Edge\\Application\\msedge.exe"
    if lad ~= "" then candidates[#candidates + 1] = lad .. "\\Microsoft\\Edge\\Application\\msedge.exe" end
    candidates[#candidates + 1] = pf86 .. "\\Google\\Chrome\\Application\\chrome.exe"
    candidates[#candidates + 1] = pf .. "\\Google\\Chrome\\Application\\chrome.exe"
    if lad ~= "" then candidates[#candidates + 1] = lad .. "\\Google\\Chrome\\Application\\chrome.exe" end
    for _, p in ipairs(candidates) do
        local f = io.open(p, "rb")
        if f then f:close(); return p end
    end
    return nil
end

local function player_url(with_auth)
    local port = get_http_port()
    if with_auth then
        return "http://:" .. get_http_pass() .. "@127.0.0.1:" .. port .. "/music/"
    end
    return "http://127.0.0.1:" .. port .. "/music/"
end

local function open_player_window()
    local url = player_url(true)
    if package.config:sub(1, 1) == "/" then
        pcall(function() os.execute('(xdg-open "' .. player_url(false) .. '" >/dev/null 2>&1 &)') end)
        return false
    end
    local browser = find_browser_app()
    local cmd
    if browser then
        cmd = 'start "" "' .. browser .. '" --app="' .. url .. '"'
    else
        cmd = 'start "" "' .. url .. '"'
    end
    pcall(function() os.execute(cmd) end)
    return browser ~= nil
end

local dlg = nil

local function show_message_dialog(title, text, extra_btn_text, extra_cb)
    if dlg then pcall(function() dlg:close() end) end
    dlg = vlc.dialog(title)
    local lbl = dlg:add_label(text, 1, 1, 3, 3)
    lbl:set_text(text)
    if extra_btn_text and extra_cb then
        dlg:add_button(extra_btn_text, extra_cb, 1, 5, 1, 1)
    end
    dlg:add_button("关闭窗口", function() if dlg then pcall(function() dlg:close() end); dlg = nil end end, extra_btn_text and 3 or 1, 5, 1, 1)
    pcall(function() dlg:show() end)
    return dlg
end

local function try_open_with_retry()
    local function attempt()
        local ok = probe_local_http(600)
        if ok then
            local is_app = open_player_window()
            local msg = is_app
                and "专属播放屏已在新窗口中打开（无边框独立客户端样式）。\n\n小提示：\n· 直接点击左上角「视图 -> 音乐聚合播放器」可随时再次呼出或聚焦新窗口。\n· 关闭播放屏网页窗口不会停止音乐播放，音乐由 VLC 主程序持续播放。"
                or "已通过默认浏览器打开专属播放屏网页。"
            pcall(show_message_dialog, "音乐聚合播放器", msg, "重新打开窗口", function()
                if dlg then pcall(function() dlg:close() end); dlg = nil end
                open_player_window()
            end)
        else
            local txt = "本地播放屏服务暂未启动（当前检测端口：" .. get_http_port() .. "）。\n\n"
                .. "常见原因与解决方法：\n"
                .. "1. 如果您刚刚安装或更新了插件：需要先完全关闭 VLC 并重新打开，内置播放屏服务才会随 VLC 启动。\n"
                .. "2. 请检查本机 127.0.0.1 的 " .. get_http_port() .. " 端口是否被其他程序占用。\n\n"
                .. "重启 VLC 后，再次点击顶部菜单「视图 -> 音乐聚合播放器」即可。"
            pcall(show_message_dialog, "音乐聚合播放器 - 提示重启", txt, "我已重启，重试连接", function()
                try_open_with_retry(1)
            end)
        end
    end
    attempt()
end

function activate()
    try_open_with_retry(1)
end

function deactivate() end
function close() end
