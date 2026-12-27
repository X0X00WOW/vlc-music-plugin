--[[
    VLC 多来源音乐搜索插件 (netease_search.lua)
    功能：聚合搜索网易云音乐、酷我音乐、本地音乐文件夹、我的补充单曲、自定义接口源；
          支持按来源范围筛选、一键播放/加入播放列表、跨源查找免费完整版本。
          搜索配置与“音乐来源管理”插件共享，改完配置点“刷新配置”立即生效。
    安装位置：%APPDATA%\vlc\lua\extensions\netease_search.lua
    依赖模块：%APPDATA%\vlc\lua\modules\netease_lib.lua
]]

local lib = require("netease_lib")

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


local dlg
local keyword_box
local scope_dd
local status_label
local result_list
local results = {}
local scopes = {}
local last_keyword = ""

local function trim(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function utf8_sub(s, max_chars)
    s = tostring(s or "")
    local i, n, count = 1, #s, 0
    while i <= n and count < max_chars do
        local b = s:byte(i)
        local step = 1
        if b >= 0xF0 then step = 4 elseif b >= 0xE0 then step = 3 elseif b >= 0xC2 then step = 2 end
        i = i + step
        count = count + 1
    end
    if i <= n then return s:sub(1, i - 1) .. "…" end
    return s
end

local function set_status(msg)
    if status_label then status_label:set_text(tostring(msg or "")) end
    if dlg then pcall(function() dlg:update() end) end
end

local function current_scope_key()
    if not scope_dd then return "all" end
    local ok, v = pcall(function() return scope_dd:get_value() end)
    if ok then
        if type(v) == "table" then v = v[1] end
        local idx = tonumber(v)
        if idx and scopes[idx] then return scopes[idx].key end
        if type(v) == "string" and v ~= "" and not idx then return v end
    end
    return "all"
end

local function rebuild_scope_options(conf)
    if not scope_dd then return end
    scope_dd:clear()
    scopes = lib.list_search_scopes(conf)
    local sel_idx = 1
    local cur = conf.search_scope or "all"
    for i, sc in ipairs(scopes) do
        scope_dd:add_value(sc.label, i)
        if sc.key == cur then sel_idx = i end
    end
    pcall(function() scope_dd:set_value(sel_idx) end)
    return sel_idx
end

local function get_selected_song()
    if not result_list then return nil end
    local ok, selection = pcall(function() return result_list:get_selection() end)
    if not ok or type(selection) ~= "table" then return nil end
    for id, _ in pairs(selection) do
        local idx = tonumber(id)
        if idx and results[idx] then return results[idx] end
    end
    return nil
end

local function fmt_row(i, s)
    local label = s.source_label or s.source_name or "来源"
    if label == "网易云音乐" then label = "网易"
    elseif label == "酷我音乐" then label = "酷我"
    elseif label == "本地音乐" then label = "本地"
    elseif label == "补充音乐" then label = "补充" end
    local dur = ""
    if lib and lib.fmt_duration then
        dur = lib.fmt_duration(s.duration or 0)
    else
        dur = tostring(s.duration or 0) .. "s"
    end
    local tag = ""
    if s.is_vip then tag = "  [VIP/受限]" end
    local name = utf8_sub(s.name or "未知歌曲", 26)
    local artist = utf8_sub((s.artist and s.artist ~= "") and s.artist or "未知歌手", 18)
    return string.format("%d. [%s] %s - %s (%s)%s", i, label, name, artist, dur, tag)
end

local function do_search()
    if not dlg or not lib then return end
    local keyword = trim(keyword_box:get_text())
    if keyword == "" then
        set_status("请先输入歌名或歌手（也可以只输入关键词搜本地音乐与补充音乐）")
        return
    end
    last_keyword = keyword
    local conf = lib.load_conf()
    local scope_key = current_scope_key()
    conf.search_scope = scope_key

    set_status("正在从多个来源搜索“" .. keyword .. "”，请稍候…")
    result_list:clear()
    results = {}

    local ok_call, songs, errs = pcall(lib.search_multi, keyword, conf.search_scope, conf)
    if not ok_call or type(songs) ~= "table" then
        set_status("搜索出现异常：" .. tostring(songs or "未知错误"))
        return
    end
    results = songs
    if #songs == 0 then
        local extra = ""
        if type(errs) == "table" and #errs > 0 then extra = "（" .. table.concat(errs, "；") .. "）" end
        set_status("没有找到相关歌曲，换个关键词或来源范围试试" .. extra)
        return
    end
    local stat = {}
    for _, s in ipairs(songs) do
        local k = s.source_label or s.source or "其他"
        stat[k] = (stat[k] or 0) + 1
    end
    for i, s in ipairs(songs) do
        result_list:add_value(fmt_row(i, s), i)
    end
    local parts = {}
    for k, c in pairs(stat) do parts[#parts + 1] = k .. " " .. c .. "首" end
    local msg = string.format("共 %d 条（%s）。点选后点下方按钮；遇 VIP/受限可试“跨源找免费版”", #songs, table.concat(parts, " / "))
    if type(errs) == "table" and #errs > 0 then
        msg = msg .. " | 部分源失败：" .. table.concat(errs, "；")
    end
    set_status(msg)
end

local function play_song(song, is_enqueue)
    if not lib then return end
    local conf = lib.load_conf()
    local url, err = lib.get_play_url(song, conf)
    if not url or url == "" then
        local emsg = tostring(err or "未获取到播放地址")
        if not emsg:find("跨源找免费版", 1, true) then
            emsg = emsg .. "（可尝试点“跨源找免费版”）"
        end
        set_status("无法播放：" .. emsg)
        return false
    end
    lib.save_now_playing({
        url = url, name = song.name, title = song.clean_name or song.name,
        artist = song.artist, source = song.source, id = song.id,
    })
    local item = lib.make_playlist_item(song, url)
    -- 保留展示名称带歌手，同时 title/artist 已写入标准元数据供歌词插件读取
    if is_enqueue then
        if lib.enqueue_item(item) then
            set_status("已加入播放列表（未打断当前播放）：" .. item.name)
        else
            set_status("加入播放列表失败，请稍后重试")
            return false
        end
    else
        if lib.play_now(item) then
            set_status("已开始播放：" .. item.name)
        else
            set_status("未能加入播放列表，播放未启动")
            return false
        end
    end
    return true
end

function descriptor()
    return {
        title = "多来源音乐搜索",
        version = "2.0",
        author = "Doubao",
        shortdesc = "多来源音乐搜索（网易云/酷我/自定义）",
        description = "聚合搜索网易云音乐、酷我音乐、本地文件夹、补充单曲及自定义接口源；支持跨源查找免费版本。",
        capabilities = {}
    }
end

function activate()
    results = {}
    scopes = {}
    local conf = (lib and lib.load_conf) and lib.load_conf() or {}
    dlg = vlc.dialog("多来源音乐搜索")
    dlg:add_label("多来源音乐搜索（网易云 / 酷我 / 自定义接口 / 本地与补充）", 1, 1, 9, 1)
    keyword_box = dlg:add_text_input("", 1, 2, 6, 1)
    dlg:add_button("搜索", wrap_btn("click_search", click_search), 7, 2, 2, 1)
    dlg:add_button("刷新配置", wrap_btn("click_refresh_conf", click_refresh_conf), 9, 2, 1, 1)

    scope_dd = dlg:add_dropdown(1, 3, 5, 1)
    rebuild_scope_options(conf)
    dlg:add_label("← 选来源范围（自定义源在来源管理里添加）", 6, 3, 4, 1)

    status_label = dlg:add_label("输入歌名或歌手点“搜索”；遇到 VIP/试听歌曲可点“跨源找免费版”", 1, 4, 9, 1)
    result_list = dlg:add_list(1, 5, 9, 7)
    dlg:add_button("▶ 播放选中", wrap_btn("click_play", click_play), 1, 12, 2, 1)
    dlg:add_button("＋ 加入播放列表", wrap_btn("click_enqueue", click_enqueue), 3, 12, 3, 1)
    dlg:add_button("🔁 跨源找免费版", wrap_btn("click_alt", click_alt), 6, 12, 3, 1)
    dlg:add_button("关闭", wrap_btn("click_close", click_close), 9, 12, 1, 1)
    dlg:show()
end

function click_search()
    do_search()
end

function click_refresh_conf()
    if not lib then return end
    local conf = lib.load_conf()
    rebuild_scope_options(conf)
    set_status("已重新读取来源管理里的最新配置（自定义接口、补充单曲、本地文件夹已同步）")
end

function click_play()
    local song = get_selected_song()
    if not song then
        set_status("请先在列表里点选一首歌")
        return
    end
    set_status("正在解析《 " .. tostring(song.name) .. " 》的播放地址…")
    play_song(song, false)
end

function click_enqueue()
    local song = get_selected_song()
    if not song then
        set_status("请先在列表里点选一首歌")
        return
    end
    set_status("正在解析《 " .. tostring(song.name) .. " 》并加入列表…")
    play_song(song, true)
end

function click_alt()
    local song = get_selected_song()
    if not song or not lib then
        set_status("请先在列表里点选一首要找免费版的歌（VIP/试听版也可以选）")
        return
    end
    local conf = lib.load_conf()
    set_status("正在为《 " .. tostring(song.name) .. " 》跨来源查找免费完整版本…")
    local ok_call, cand, url, src_label = pcall(lib.find_alternative, song, conf, function(msg)
        set_status(msg)
    end)
    if ok_call and cand and url and url ~= "" then
        lib.save_now_playing({
            url = url, name = cand.name, title = cand.clean_name or cand.name,
            artist = cand.artist, source = cand.source, id = cand.id,
        })
        if lib.play_now(lib.make_playlist_item(cand, url)) then
            set_status("已找到免费版并开始播放：[" .. tostring(src_label or cand.source_label or "") .. "] " .. tostring(cand.name) .. " - " .. tostring(cand.artist or ""))
        else
            set_status("找到了免费版地址但加入播放列表失败，请重试")
        end
    else
        local err_msg = ok_call and tostring(url or "所有启用源均无匹配免费音源") or tostring(cand or "查询失败")
        set_status("暂时没找到可用的免费完整版：" .. err_msg)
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
    keyword_box = nil
    scope_dd = nil
    status_label = nil
    result_list = nil
    vlc.deactivate()
end

function deactivate()
    if dlg then
        local d = dlg
        dlg = nil
        pcall(d.delete, d)
    end
    keyword_box = nil
    scope_dd = nil
    status_label = nil
    result_list = nil
end
