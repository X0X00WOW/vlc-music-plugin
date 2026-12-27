--[[
    VLC 音乐插件：一键卸载 (netease_uninstall.lua)
    功能：一键删除本套 VLC 网易云音乐插件（netease_search.lua / netease_lyrics.lua /
          netease_playlist.lua / netease_uninstall.lua / netease_ticker.lua），
          同时清理 vlcrc 中为逐句滚动定时器添加的 extraintf=luaintf / lua-intf=netease_ticker
          和心跳文件。删完重启 VLC，菜单项即消失。
    安装位置：%APPDATA%\vlc\lua\extensions\netease_uninstall.lua
    使用：VLC 菜单「视图」→「一键卸载全部音乐插件（5 个 Lua）」
]]

local EXT_FILES = {
    "netease_search.lua",
    "netease_lyrics.lua",
    "netease_playlist.lua",
    "netease_sources.lua",
    "netease_uninstall.lua",
}
local MOD_FILES = {
    "netease_lib.lua",
}
local INTF_FILES = {
    "netease_ticker.lua",
}

--------------------------------------------------------------------
-- 路径与文件操作
--------------------------------------------------------------------

-- 按钮防连发包装器：部分 VLC Qt 构建会在一次鼠标/键盘点击中连续派发 pressed 与 clicked 两次回调。
-- 以“上次回调结束时刻”为基准做短冷却，既能 100% 拦截紧随的第二次派发，又不受上次函数耗时影响，且不影响真人连点。
local _btn_guard_finish = {}
local function wrap_btn(key, fn, cooldown)
    local iv = cooldown or 0.35
    return function(...)
        local now = os.clock()
        if now - (_btn_guard_finish[key] or -100) < iv then return end
        local ok, err = pcall(fn, ...)
        _btn_guard_finish[key] = os.clock()
        if not ok then error(err, 0) end
    end
end

local function normalize(path)
    path = tostring(path or ""):gsub("\\", "/")
    path = path:gsub("/+$", "")
    return path
end

local function add_dir(dirs, seen, path, sub)
    if not path or path == "" then return end
    path = normalize(path) .. "/" .. sub
    local key = path:lower()
    if not seen[key] then
        seen[key] = true
        dirs[#dirs + 1] = path
    end
end

local function candidate_dirs(sub)
    local dirs = {}
    local seen = {}
    local function make_root(base)
        base = normalize(base)
        if sub and sub ~= "" then return base .. "/" .. sub end
        return base
    end
    local function add_root(dirs, seen, base)
        local full = make_root(base)
        local key = full:lower()
        if not seen[key] then
            seen[key] = true
            dirs[#dirs + 1] = full
        end
    end
    local appdata = os.getenv("APPDATA")
    if appdata then
        add_root(dirs, seen, appdata .. "/vlc/lua")
    end
    pcall(function()
        local cfg = vlc.config.configdir()
        if cfg and cfg ~= "" then
            add_root(dirs, seen, cfg .. "/lua")
        end
    end)
    pcall(function()
        local data = vlc.config.userdatadir()
        if data and data ~= "" then add_root(dirs, seen, data .. "/lua") end
    end)
    return dirs
end

local function vlcrc_candidates()
    local dirs = {}
    local seen = {}
    local function add(path)
        if not path or path == "" then return end
        local key = path:lower()
        if not seen[key] then
            seen[key] = true
            dirs[#dirs + 1] = path
        end
    end
    local appdata = os.getenv("APPDATA")
    if appdata then add(appdata .. "/vlc/vlcrc") end
    pcall(function() add(vlc.config.configdir() .. "/vlcrc") end)
    pcall(function() add(vlc.config.userdatadir() .. "/vlcrc") end)
    return dirs
end

local function heartbeat_path()
    return (os.getenv("TEMP") or ".") .. "/netease_lyrics.heartbeat"
end

local function file_exists(path)
    local f
    if vlc.io and vlc.io.open then
        local ok, handle = pcall(function() return vlc.io.open(path, "rb") end)
        if ok then f = handle end
    end
    if not f then
        local ok, handle = pcall(io.open, path, "rb")
        if ok then f = handle end
    end
    if f then
        pcall(function() f:close() end)
        return true
    end
    return false
end

local function delete_file(path)
    if vlc.io and vlc.io.unlink then
        local ok, res = pcall(function() return vlc.io.unlink(path) end)
        if ok and res == 0 then return true end
    end
    local ok, res = pcall(os.remove, path)
    if ok and res then return true end
    return false
end

local function scan_existing(dirs, names)
    local existing = {}
    for _, name in ipairs(names) do
        for _, dir in ipairs(dirs) do
            local path = dir .. "/" .. name
            if file_exists(path) then
                existing[#existing + 1] = { name = name, path = path, dir = dir }
            end
        end
    end
    return existing
end

--------------------------------------------------------------------
-- 清理 vlcrc 里为本套插件添加的定时器配置
--   extraintf=luaintf,rc  →  extraintf=rc（若只剩 luaintf 则恢复为注释）
--   lua-intf=netease_ticker  →  #lua-intf=dummy
--------------------------------------------------------------------
local function clean_one_vlcrc(path)
    local f = io.open(path, "r")
    if not f then return false end
    local ok, data = pcall(function() return f:read("*a") end)
    f:close()
    if not ok or type(data) ~= "string" or data == "" then return false end

    data = data:gsub("\r\n", "\n"):gsub("\r", "\n")
    if data:sub(-1) ~= "\n" then data = data .. "\n" end

    local out = {}
    local changed = false
    for line in data:gmatch("([^\n]*)\n") do
        local key, val = line:match("^%s*([%w%-_]+)%s*=%s*(.-)%s*$")
        local newline = nil
        if key == "extraintf" then
            local keep = {}
            for tok in val:gmatch("[^,]+") do
                local t = tok:gsub("^%s+", ""):gsub("%s+$", "")
                if t ~= "" and t:lower() ~= "luaintf" then
                    keep[#keep + 1] = t
                end
            end
            newline = (#keep > 0) and ("extraintf=" .. table.concat(keep, ",")) or "#extraintf="
            if newline ~= line then changed = true end
        elseif key == "lua-intf" and val == "netease_ticker" then
            newline = "#lua-intf=dummy"
            changed = true
        end
        out[#out + 1] = newline or line
    end

    if not changed then return false end
    local wf = io.open(path, "w")
    if not wf then return false end
    local wok = pcall(function()
        wf:write(table.concat(out, "\n") .. "\n")
    end)
    wf:close()
    return wok and true or false
end

--------------------------------------------------------------------
-- VLC 扩展界面
--------------------------------------------------------------------
local dlg
local status_label
local uninstall_btn
local cb_del_conf

local function set_status(msg)
    if status_label then status_label:set_text(msg) end
    if dlg then dlg:update() end
end

local function html_escape(s)
    s = tostring(s or "")
    s = s:gsub("&", "&amp;")
    s = s:gsub("<", "&lt;")
    s = s:gsub(">", "&gt;")
    return s
end

function descriptor()
    return {
        title = "一键卸载 VLC 音乐插件",
        version = "3.0",
        author = "Doubao",
        shortdesc = "一键卸载全部音乐插件（7 个 Lua）",
        description = "一键删除本套多来源 VLC 音乐插件（5 个扩展 + 共享模块 netease_lib.lua + 定时器 netease_ticker.lua 共 7 个 Lua 文件），清理 vlcrc 中的定时器配置、心跳与播放记录文件。默认保留你的自定义来源配置，也可勾选彻底删除。",
        capabilities = {}
    }
end

function activate()
    dlg = vlc.dialog("一键卸载 VLC 音乐插件")
    dlg:add_label("将删除本套多来源音乐插件的全部脚本（共 7 个 Lua 文件）：", 1, 1, 6, 1)
    local list = {}
    for _, name in ipairs(EXT_FILES) do
        list[#list + 1] = "• " .. html_escape(name)
    end
    list[#list + 1] = "• lua/modules/netease_lib.lua（共享核心模块）"
    list[#list + 1] = "• lua/intf/netease_ticker.lua（逐句滚动定时器）"
    list[#list + 1] = "• 清理 vlcrc 定时器配置、歌词心跳文件、播放记录缓存"
    dlg:add_html(table.concat(list, "<br>"), 1, 2, 6, 3)
    cb_del_conf = dlg:add_check_box("同时删除我的自定义来源配置（netease_sources.json）", false, 1, 5, 6, 1)
    status_label = dlg:add_label("", 1, 6, 6, 1)
    uninstall_btn = dlg:add_button("一键卸载", wrap_btn("click_uninstall", click_uninstall), 1, 7, 3, 1)
    dlg:add_button("关闭", wrap_btn("click_close", click_close), 4, 7, 3, 1)
    dlg:show()

    local ext = scan_existing(candidate_dirs("extensions"), EXT_FILES)
    local mods = scan_existing(candidate_dirs("modules"), MOD_FILES)
    local intf = scan_existing(candidate_dirs("intf"), INTF_FILES)
    local total = #ext + #mods + #intf
    if file_exists(heartbeat_path()) then total = total + 1 end
    if total == 0 then
        set_status("没有找到已安装的插件文件（可能已经卸载过了）")
    else
        set_status(string.format("已找到 %d 个插件相关文件，点击“一键卸载”即可删除", total))
    end
end

function click_uninstall()
    if not dlg then return end
    local removed, failed, absent = 0, {}, 0

    local function handle_group(dirs, names)
        for _, name in ipairs(names) do
            local found_any = false
            local deleted_any = false
            for _, dir in ipairs(dirs) do
                local path = dir .. "/" .. name
                if file_exists(path) then
                    found_any = true
                    if delete_file(path) then deleted_any = true end
                end
            end
            if deleted_any then
                removed = removed + 1
            elseif found_any then
                failed[#failed + 1] = name
            else
                absent = absent + 1
            end
        end
    end

    handle_group(candidate_dirs("extensions"), EXT_FILES)
    handle_group(candidate_dirs("modules"), MOD_FILES)
    handle_group(candidate_dirs("intf"), INTF_FILES)

    -- 心跳文件与播放记录缓存
    local hb = heartbeat_path()
    if file_exists(hb) then
        if delete_file(hb) then removed = removed + 1 else failed[#failed + 1] = "netease_lyrics.heartbeat" end
    end
    handle_group(candidate_dirs(""), { "netease_now_playing.json" })

    -- 可选：彻底删除用户来源配置
    local conf_kept_path = nil
    if cb_del_conf and cb_del_conf:get_checked() then
        handle_group(candidate_dirs(""), { "netease_sources.json" })
    else
        pcall(function()
            local cfg = vlc.config.configdir()
            if cfg and cfg ~= "" and file_exists(cfg .. "/lua/netease_sources.json") then
                conf_kept_path = cfg .. "/lua/netease_sources.json"
            end
        end)
    end

    -- vlcrc 配置清理
    local cfg_changed = false
    for _, path in ipairs(vlcrc_candidates()) do
        if file_exists(path) then
            if clean_one_vlcrc(path) then cfg_changed = true end
        end
    end

    if #failed == 0 then
        local msg = string.format("已卸载：删除 %d 个插件文件", removed)
        if cfg_changed then msg = msg .. "，并已清理 vlcrc 定时器配置" end
        if absent > 0 then msg = msg .. string.format("（%d 个文件本来就不存在）", absent) end
        msg = msg .. "。请关闭并重启 VLC，菜单项就会消失。"
        if conf_kept_path then
            msg = msg .. " 你的自定义来源配置已保留在 " .. conf_kept_path .. "（如需彻底清除请手动删除）。"
        end
        set_status(msg)
        if uninstall_btn then uninstall_btn:set_text("已卸载") end
    else
        set_status("有 " .. #failed .. " 个文件删除失败：" .. table.concat(failed, "、") ..
            "。请先完全退出 VLC，再双击“一键卸载VLC音乐插件.cmd”清理。")
    end
end

function click_close()
    if dlg then
        local d = dlg
        dlg = nil
        pcall(d.delete, d)
    end
    vlc.deactivate()
end

function close()
    dlg = nil
    status_label = nil
    uninstall_btn = nil
    cb_del_conf = nil
    vlc.deactivate()
end

function deactivate()
    if dlg then
        local d = dlg
        dlg = nil
        pcall(d.delete, d)
    end
    status_label = nil
    uninstall_btn = nil
    cb_del_conf = nil
end