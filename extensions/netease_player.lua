--[[
    音乐聚合播放器 —— VLC 插件扩展入口（v4.3.0 · 对号双向一致与启动防自弹版）
    菜单位置：VLC 顶部菜单「视图」->「音乐聚合播放器」
    核心规则：
      1. 播放器未展开时点菜单：发送 menu_open 展开播放器并保留菜单 ✓。
      2. 播放器已展开时点菜单（无论之前是点菜单进来的还是用快捷键进来的）：收起播放器并立即取消菜单 ✓。
      3. Esc 长按 3 秒离开、快捷键收起、玻璃菜单收起时：宿主请求 ext_wake，本扩展监听到状态为 0 即自动 vlc.deactivate() 清掉 ✓。
      4. 防启动自弹：activate() 统一走 menu_open 由宿主判断 VLC 是否刚启动（刚启动 6 秒内的激活忽略展开），拉伸/启动绝不自动弹出。
]]

function descriptor()
    return {
        title = "音乐聚合播放器",
        version = "4.3.0",
        author = "VLC Music Aggregator",
        url = "https://github.com/X0X00WOW/vlc-music-plugin",
        shortdesc = "音乐聚合播放器",
        description = "在 VLC 内嵌音乐聚合播放屏：菜单对号开关（勾上进入、取消或点一下收起回 VLC 且音乐继续），配合可自定义全局快捷键与长按 Esc 3秒离开/5秒关进程。",
        capabilities = { "playing-listener", "meta-listener", "input-listener" }
    }
end

local function lua_dir()
    local ad = os.getenv("APPDATA") or ""
    if ad == "" then
        local ok, ud = pcall(function() return vlc.config.userdatadir() end)
        if ok and ud then return ud .. "\\lua" end
    end
    return ad .. "\\vlc\\lua"
end

local function state_file() return lua_dir() .. "\\music_screen_state.txt" end
local function cmd_file() return lua_dir() .. "\\music_screen_cmd.txt" end
local function exe_path() return lua_dir() .. "\\http\\music\\client\\MusicScreen.exe" end
local function trace_file() return lua_dir() .. "\\lua_ext_trace.log" end

local function trace(msg)
    pcall(function()
        local tp = trace_file()
        local old = ""
        local fr = io.open(tp, "rb")
        if fr then
            local sz = fr:seek("end") or 0
            if sz < 65536 then fr:seek("set", 0); old = fr:read("*a") or "" end
            fr:close()
        end
        local f = io.open(tp, "wb")
        if f then
            f:write(old .. os.date("%H:%M:%S") .. " " .. tostring(msg) .. "\n")
            f:close()
        end
    end)
end

local function read_state()
    local f = io.open(state_file(), "rb")
    if not f then return nil, 0 end
    local s = f:read("*a") or ""
    f:close()
    local vis, ts = s:match("^(%d)|(%d+)")
    return vis, tonumber(ts or "0") or 0
end

local function host_alive()
    local _, ts = read_state()
    if ts <= 0 then return false end
    local diff = os.time() - ts
    return diff >= -10 and diff <= 12
end

local function write_cmd(c)
    local ok = pcall(function()
        local f = assert(io.open(cmd_file(), "wb"))
        f:write(c)
        f:close()
    end)
    return ok
end

local function launch(arg)
    pcall(function()
        local vbs = lua_dir() .. "\\http\\music\\client\\launch_hidden.vbs"
        local f = io.open(vbs, "rb")
        if f then
            f:close()
            os.execute('wscript.exe //B //NoLogo "' .. vbs .. '" "' .. exe_path() .. '" "' .. tostring(arg) .. '"')
        else
            os.execute('start "" "' .. exe_path() .. '" ' .. tostring(arg))
        end
    end)
end

local _syncing = false

local function sync_checkmark_with_visibility(src)
    if _syncing then return end
    local vis = read_state()
    trace("sync_checkmark src=" .. tostring(src) .. " vis=" .. tostring(vis) .. " alive=" .. tostring(host_alive()))
    if host_alive() and vis == "0" then
        _syncing = true
        pcall(function() vlc.deactivate() end)
        _syncing = false
    end
end

function activate()
    local vis = read_state()
    trace("activate called, current vis=" .. tostring(vis))
    if vis == "1" then
        -- 播放器当前已可见（例如刚用快捷键打开）：点菜单即视为关闭，收起并立即取消刚打上的对号
        write_cmd("hide")
        _syncing = true
        pcall(function() vlc.deactivate() end)
        _syncing = false
    else
        if host_alive() then
            write_cmd("menu_open")
        else
            launch("/open")
        end
    end
end

function deactivate()
    trace("deactivate called")
    if host_alive() then
        write_cmd("hide")
    end
end

function playing_changed(state)
    sync_checkmark_with_visibility("playing_changed")
end

function meta_changed()
    sync_checkmark_with_visibility("meta_changed")
end

function input_changed()
    sync_checkmark_with_visibility("input_changed")
end

trace("script loaded v4.3.0")
function close()
    trace("close called")
end
