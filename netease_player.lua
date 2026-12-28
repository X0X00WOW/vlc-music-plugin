--[[
    音乐聚合播放器 —— VLC 插件扩展入口（v4.0.1 · 对号开关与快捷键全兼容版）
    菜单位置：VLC 顶部菜单「视图」->「音乐聚合播放器」
    行为规则（无 menu / trigger 能力 → 顶层单个带对号可勾选项，无「空/禁用」子菜单）：
      1. 无对号 → 点击：激活扩展并展开播放屏（播放暂停中则续播），菜单自动打对号 ✓。
      2. 有对号 → 点击：隐藏播放屏回到 VLC 原版界面（音乐继续播放，不打断听歌），菜单对号消失 ☐。
      3. 长按 Esc（默认 5 秒，设置内 3~8 秒可调）或自定义彻底退出键：收起播放屏 + 暂停音乐 + 自动取消对号，回 VLC 主界面。
      4. 快捷键收起播放屏时：宿主异步请求 ext_wake 唤醒本扩展，自动取消菜单对号，保证「对号与展开状态一致」。
      5. 宿主后台 /hidden 驻留 + 开机自启快捷方式：全局热键随时可用，拉伸窗口绝不自动弹出。
]]

function descriptor()
    return {
        title = "音乐聚合播放器",
        version = "4.0.1",
        author = "VLC Music Aggregator",
        url = "https://github.com/X0X00WOW/vlc-music-plugin",
        shortdesc = "音乐聚合播放器",
        description = "在 VLC 内嵌音乐聚合播放屏：菜单对号开关（勾上进入、取消勾选收起回 VLC 且音乐继续），配合可自定义全局快捷键与长按 Esc 彻底退出。",
        capabilities = { "playing-listener", "meta-listener" }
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
    return diff >= -10 and diff <= 8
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

-- 菜单从未勾选变为勾选：进入播放屏（展开 + 若暂停则续播），Qt 自动打对号 ✓
function activate()
    if host_alive() then
        write_cmd("open")
    else
        launch("/open")
    end
end

-- 菜单取消勾选（或被扩展内部自我取消）：只收起播放屏回 VLC 原界面，音乐继续播放不受影响
function deactivate()
    if host_alive() then
        write_cmd("hide")
    end
end

local function sync_checkmark_with_visibility()
    if not host_alive() then return end
    local vis = read_state()
    if vis == "0" then
        pcall(function() vlc.deactivate() end)
    end
end

function playing_changed(state)
    sync_checkmark_with_visibility()
end

function meta_changed()
    sync_checkmark_with_visibility()
end

function input_changed()
    sync_checkmark_with_visibility()
end

function close()
    -- 仅 VLC 卸载/重载扩展时调用，不动用户当前播放器窗口状态
end
