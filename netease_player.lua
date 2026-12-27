--[[
    音乐聚合播放器 —— VLC 原生插件扩展窗口（非浏览器、非独立软件）
    打开方式：VLC 顶部菜单「视图」->「音乐聚合播放器」
    特性：
      1) capabilities = {"menu"}：纯菜单型扩展，只在用户点击菜单时打开原生窗口，VLC 启动绝不自动弹窗；
      2) 纯原生 vlc.dialog 窗口，在 VLC 软件内部弹出，不调用任何浏览器、不启动外部 EXE；
      3) 直接 require("netease_lib") 调曲库模块联网搜歌/取流，绝不请求本机 127.0.0.1:18089 HTTP 接口，
         从根本杜绝「扩展与 HTTP 服务争抢同一 Lua VM 锁」导致的死锁与「扩展无响应」弹窗；
      4) 歌词三行面板通过 VLC input 的 time 变量回调实时更新（只读内存文本，微秒级，绝不联网）。
]]

local L = nil
local conf = nil
local dlg = nil
local ui = {}
local state = {
    songs = {},          -- 当前列表中的歌曲数组
    playlists = {},      -- 当前分类歌单数组
    lyric_lines = {},    -- 当前歌曲解析后的歌词 { {t=秒, text="..."}, ... }
    lyric_source = "",
    cur_song = nil,      -- 正在播放的插件曲目信息
    cur_uri = "",
    last_lrc_idx = -999,
    last_sec = -999,
    input_bound = nil,   -- 已绑定 time 回调的 input 对象
}

function descriptor()
    return {
        title = "音乐聚合播放器",
        version = "2.5.0",
        author = "VLC Music Aggregator",
        url = "https://github.com/X0X00WOW/vlc-music-plugin",
        shortdesc = "VLC 内置音乐聚合播放器（原生插件窗口）",
        description = "在 VLC 内直接使用的原生插件扩展窗口：多曲库聚合搜索、36 分类歌单、跨源免费播放、同步滚动歌词。",
        capabilities = {"menu"}
    }
end

local function ensure_lib()
    if L then return L end
    local appdata = os.getenv("APPDATA") or ""
    if appdata ~= "" then
        package.path = appdata .. "\\vlc\\lua\\modules\\?.lua;" .. package.path
    end
    local ok, mod = pcall(require, "netease_lib")
    if ok and type(mod) == "table" then
        L = mod
        conf = L.load_conf()
        return L
    end
    return nil, mod
end

local function fmt_time(sec)
    sec = math.max(0, math.floor(tonumber(sec) or 0))
    return string.format("%02d:%02d", math.floor(sec / 60), sec % 60)
end

local function set_status(msg)
    if ui.lblStatus then
        pcall(function() ui.lblStatus:set_text("提示：" .. tostring(msg)) end)
        pcall(function() dlg:update() end)
    end
end

-- 根据秒数在歌词表中找当前行下标（1 起）
local function find_lyric_index(sec)
    local lines = state.lyric_lines
    if not lines or #lines == 0 then return 0 end
    local t = (tonumber(sec) or 0) + 0.12
    local idx = 0
    for i = 1, #lines do
        if (lines[i].t or 0) <= t then idx = i else break end
    end
    return idx
end

-- 更新三行歌词面板（纯本地文本操作，可安全用于每秒回调）
local function render_lyric_at(sec)
    if not dlg then return end
    local idx = find_lyric_index(sec)
    local lines = state.lyric_lines or {}
    local prev_txt = "　（上一句）"
    local cur_txt = "♪ 正在播放音乐，歌词准备中…"
    local next_txt = "　（下一句）"
    if #lines > 0 then
        if idx > 0 and idx <= #lines then
            prev_txt = idx > 1 and ("　" .. lines[idx - 1].text) or "　♪ 音乐开始"
            cur_txt = "▶ " .. lines[idx].text
            next_txt = (idx + 1 <= #lines) and ("　" .. lines[idx + 1].text) or "　♪ 即将结束"
        else
            prev_txt = "　前奏中…"
            cur_txt = "♪ " .. (lines[1].text or "")
            next_txt = (#lines >= 2) and ("　" .. lines[2].text) or "　"
        end
    elseif state.lyric_source ~= "" then
        prev_txt = "　"
        cur_txt = "♪ " .. state.lyric_source
        next_txt = "　"
    end
    pcall(function()
        if ui.lblPrev then ui.lblPrev:set_text(prev_txt) end
        if ui.lblCur then ui.lblCur:set_text(cur_txt) end
        if ui.lblNext then ui.lblNext:set_text(next_txt) end
    end)
end

local function get_cur_info()
    local info = { title = "", artist = "", uri = "", time = 0, length = 0, vol = 100, status = "stopped" }
    pcall(function() info.status = vlc.playlist.status() or "stopped" end)
    pcall(function() info.vol = math.floor(((tonumber(vlc.volume.get()) or 256) / 256) * 100 + 0.5) end)
    local input = vlc.object.input()
    if input then
        info.time = tonumber(vlc.var.get(input, "time")) or 0
        info.length = tonumber(vlc.var.get(input, "length")) or 0
        info.uri = tostring(vlc.var.get(input, "uri") or "")
        local m = {}
        pcall(function() m = input:metas() or {} end)
        info.title = tostring(m.title or m.now_playing or "")
        info.artist = tostring(m.artist or "")
        if info.title == "" and state.cur_song then
            info.title = state.cur_song.name or ""
            info.artist = state.cur_song.artist or ""
        end
    end
    return info
end

local function refresh_now_label()
    if not dlg then return end
    local c = get_cur_info()
    local st_map = { playing = "▶ 播放中", paused = "⏸ 已暂停", stopped = "⏹ 已停止" }
    local st_txt = st_map[c.status] or c.status
    local title_line = (c.title ~= "") and (c.title .. (c.artist ~= "" and (" - " .. c.artist) or "")) or "暂无正在播放的歌曲（搜索或选分类点歌吧）"
    pcall(function()
        ui.lblNow:set_text("当前：" .. title_line .. "   |   " .. st_txt .. "  " .. fmt_time(c.time) .. "/" .. fmt_time(c.length) .. "  音量 " .. tostring(c.vol) .. "%")
    end)
    render_lyric_at(c.time)
    pcall(function() dlg:update() end)
end

-- time 变量回调：每秒触发一次，只刷新歌词文本，绝不执行任何网络请求
local function on_time_changed(var, value)
    if not dlg then return end
    local sec = tonumber(value) or 0
    local idx = find_lyric_index(sec)
    if idx ~= state.last_lrc_idx or math.floor(sec) ~= state.last_sec then
        state.last_lrc_idx = idx
        state.last_sec = math.floor(sec)
        refresh_now_label()
    end
end

local function bind_input_time(input)
    if state.input_bound and state.input_bound ~= input then
        pcall(function() vlc.var.del_callback(state.input_bound, "time", on_time_changed) end)
        state.input_bound = nil
    end
    if input and state.input_bound ~= input then
        local ok = pcall(function() vlc.var.add_callback(input, "time", on_time_changed) end)
        if ok then state.input_bound = input end
    end
end

local function load_lyric_for_song(song, uri)
    if not L or not song then return end
    state.lyric_lines = {}
    state.lyric_source = ""
    local info = {
        title = song.name or song.title or "",
        artist = song.artist or "",
        uri = uri or "",
        duration_sec = tonumber(song.duration) or 0,
        sid = song.id,
        source = song.source,
    }
    local ok, lrc, src_desc = pcall(L.get_lyric_multi, info, conf)
    if ok and type(lrc) == "string" and lrc ~= "" then
        state.lyric_lines = L.parse_lrc(lrc) or {}
        state.lyric_source = "歌词来源：" .. tostring(src_desc or "在线")
    else
        state.lyric_source = "该曲目暂无匹配滚动歌词"
    end
    refresh_now_label()
end

-- VLC 切歌回调（input-listener 能力触发）
function input_changed()
    pcall(function()
        bind_input_time(vlc.object.input())
        if dlg and L then
            local c = get_cur_info()
            local cur_s = state.cur_song
            local title_match = cur_s and cur_s.name and (c.title == cur_s.name or c.title:find(cur_s.name, 1, true))
            if not title_match then
                load_lyric_for_song({ name = c.title, artist = c.artist, duration = c.length }, c.uri)
            else
                refresh_now_label()
            end
        end
    end)
end

local function resolve_song_url(song, conf_tbl)
    local url = L.get_play_url(song, conf_tbl, false)
    local label = song.source_label or "网易"
    local real_song = song
    if not url then
        -- VIP、曲库桥接（QQ/酷狗）或主源解析失败时，自动跨源匹配免费完整版（不绕过付费墙）
        local cand, u2, lbl = L.find_alternative(song, conf_tbl)
        if cand and u2 and u2 ~= "" then
            return u2, cand, lbl or "免费替补源"
        end
    end
    return url, real_song, label
end

local function build_item(song, url)
    local item = L.make_playlist_item(song, url)
    local artist = song.artist or ""
    local metas = { title = song.name or song.title or item.name or "", artist = artist }
    if song.album and song.album ~= "" then metas.album = song.album end
    local ok_c, art = pcall(L.local_cover_uri_for_song, song, false)
    if ok_c and art and art ~= "" then metas.artwork_url = art
    elseif song.pic and song.pic ~= "" then metas.artwork_url = song.pic end
    item.metas = metas
    return item
end

local function play_song_at(idx, mode)
    if not dlg or not L then return end
    local s = state.songs[idx]
    if not s then set_status("请先在上面的歌曲列表中选中一首歌") return end
    conf = L.load_conf()
    if mode == "enqueue" then
        set_status("正在解析并加入队列：《" .. tostring(s.name) .. "》…")
        dlg:update()
        local ok_r, url, rs, lbl = pcall(resolve_song_url, s, conf)
        if ok_r and url and url ~= "" then
            local item = build_item(rs or s, url)
            local ok_e = L.enqueue_item(item)
            set_status(ok_e and ("已加入播放队列：《" .. tostring(s.name) .. "》") or "加入队列失败，请重试")
        else
            set_status("《" .. tostring(s.name) .. "》暂时未找到可免费完整播放的音源")
        end
        return
    end

    -- 立即播放：先解析第 1 首让它马上响
    set_status("正在解析播放地址：《" .. tostring(s.name) .. "》…")
    dlg:update()
    local url, rs, lbl = resolve_song_url(s, conf)
    if not url or url == "" then
        set_status("《" .. tostring(s.name) .. "》暂时未找到免费完整播放源（可换其他版本试试）")
        return
    end
    local item = build_item(rs or s, url)
    L.play_now(item)
    state.cur_song = rs or s
    state.cur_uri = url
    set_status("已开始播放：《" .. tostring(s.name) .. "》（" .. tostring(lbl) .. "），正在预载后续歌曲与歌词…")
    pcall(function() dlg:update() end)

    -- 预载后续最多 10 首到队列实现连播（解析失败的自动跳过）
    local queued = 0
    for j = idx + 1, math.min(#state.songs, idx + 10) do
        local sj = state.songs[j]
        if sj then
            local ok_j, uj, rsj = pcall(resolve_song_url, sj, conf)
            if ok_j and uj and uj ~= "" then
                local it = build_item(rsj or sj, uj)
                if L.enqueue_item(it) then queued = queued + 1 end
            end
        end
    end

    -- 拉取歌词并刷新
    load_lyric_for_song(state.cur_song, url)
    refresh_now_label()
    set_status("正在播放《" .. tostring(s.name) .. "》，已预载后续 " .. tostring(queued) .. " 首连播歌曲。")
end

local function fill_song_list(songs, title_hint)
    state.songs = songs or {}
    ui.lstSongs:clear()
    if #state.songs == 0 then
        ui.lstSongs:add_value(title_hint or "没有找到相关歌曲，换个关键词试试", -1)
    else
        for i, s in ipairs(state.songs) do
            local src_lbl = s.source_label or "网易"
            if s.bridge then src_lbl = src_lbl .. "(自动配源)" end
            local dur = (tonumber(s.duration) and tonumber(s.duration) > 0) and (" [" .. fmt_time(s.duration) .. "]") or ""
            local txt = string.format("%d. %s - %s  【%s】%s", i, tostring(s.name or ""), tostring(s.artist or ""), src_lbl, dur)
            ui.lstSongs:add_value(txt, i)
        end
    end
    pcall(function() dlg:update() end)
end

local function get_selected_song_index()
    local vals = ui.lstSongs:get_value()
    if type(vals) == "table" then
        if vals[1] then return tonumber(vals[1]) end
        for k, v in pairs(vals) do
            local n = tonumber(v) or tonumber(k)
            if n then return n end
        end
    elseif vals then
        return tonumber(vals)
    end
    return nil
end

local scope_keys = {}
local function on_search()
    local kw = L.trim(ui.txtKw:get_text() or "")
    if kw == "" then set_status("请先输入歌名或歌手再点搜索") return end
    local scope_val = "all"
    local sv = ui.ddScope:get_value()
    if type(sv) == "table" then
        for k, v in pairs(sv) do local n = tonumber(v) or tonumber(k); if n and scope_keys[n] then scope_val = scope_keys[n] end break end
    elseif sv then
        local n = tonumber(sv)
        if n and scope_keys[n] then scope_val = scope_keys[n] end
    end
    set_status("正在搜索「" .. kw .. "」…")
    dlg:update()
    local ok, results, errs = pcall(L.search_multi, kw, scope_val, conf)
    if ok and results then
        local brief = {}
        for _, s in ipairs(results) do brief[#brief + 1] = L.song_brief(s) end
        fill_song_list(brief, "未搜到相关歌曲")
        set_status("搜索「" .. kw .. "」完成，共找到 " .. tostring(#brief) .. " 首（含多曲库聚合结果），选中后点右侧「▶ 播放选中」。")
    else
        set_status("搜索失败：" .. tostring(results))
    end
end

local function on_hot()
    set_status("正在加载热门新歌榜…")
    dlg:update()
    local ok, list = pcall(L.get_recommend_new_songs, 50)
    if ok and list then
        local brief = {}
        for _, s in ipairs(list) do brief[#brief + 1] = L.song_brief(s) end
        fill_song_list(brief)
        set_status("已加载热门新歌 " .. tostring(#brief) .. " 首，选中即可播放。")
    else
        set_status("加载热门新歌失败，请检查网络")
    end
end

local CATS = {
    { group = "语种曲风", name = "华语流行", cat = "华语", kw = "", prefer = "0" },
    { group = "语种曲风", name = "粤语经典", cat = "粤语", kw = "", prefer = "0" },
    { group = "语种曲风", name = "欧美流行", cat = "欧美", kw = "", prefer = "0" },
    { group = "语种曲风", name = "日语", cat = "日语", kw = "", prefer = "0" },
    { group = "语种曲风", name = "韩语", cat = "韩语", kw = "", prefer = "0" },
    { group = "语种曲风", name = "轻音乐", cat = "轻音乐", kw = "", prefer = "0" },
    { group = "语种曲风", name = "古典", cat = "古典", kw = "", prefer = "0" },
    { group = "语种曲风", name = "电子/电音", cat = "电子", kw = "", prefer = "0" },
    { group = "语种曲风", name = "国风古风", cat = "古风", kw = "", prefer = "0" },
    { group = "语种曲风", name = "说唱", cat = "说唱", kw = "", prefer = "0" },
    { group = "语种曲风", name = "摇滚", cat = "摇滚", kw = "", prefer = "0" },
    { group = "语种曲风", name = "民谣", cat = "民谣", kw = "", prefer = "0" },
    { group = "场景生活", name = "通勤必听", cat = "通勤", kw = "通勤", prefer = "1" },
    { group = "场景生活", name = "学习专注", cat = "学习", kw = "学习专注", prefer = "1" },
    { group = "场景生活", name = "小酒馆微醺", cat = "小酒馆", kw = "小酒馆微醺", prefer = "1" },
    { group = "场景生活", name = "打游戏", cat = "游戏", kw = "打游戏燃向", prefer = "1" },
    { group = "场景生活", name = "运动健身", cat = "运动", kw = "运动健身燃曲", prefer = "1" },
    { group = "场景生活", name = "驾车兜风", cat = "驾车", kw = "驾车兜风", prefer = "1" },
    { group = "场景生活", name = "旅行路上", cat = "旅行", kw = "旅行公路", prefer = "1" },
    { group = "场景生活", name = "KTV必点", cat = "KTV", kw = "KTV必点", prefer = "1" },
    { group = "场景生活", name = "雨天听歌", cat = "雨天", kw = "雨天治愈", prefer = "1" },
    { group = "场景生活", name = "海边度假", cat = "海边", kw = "海边夏日", prefer = "1" },
    { group = "场景生活", name = "助眠安神", cat = "助眠", kw = "助眠轻音", prefer = "1" },
    { group = "场景生活", name = "儿歌宝贝", cat = "儿歌", kw = "儿歌", prefer = "0" },
    { group = "心情情绪", name = "治愈系", cat = "治愈", kw = "治愈系", prefer = "1" },
    { group = "心情情绪", name = "深夜EMO", cat = "深夜EMO", kw = "深夜emo", prefer = "1" },
    { group = "心情情绪", name = "浪漫情歌", cat = "浪漫", kw = "浪漫情歌", prefer = "1" },
    { group = "心情情绪", name = "失恋疗伤", cat = "失恋", kw = "失恋疗伤", prefer = "1" },
    { group = "心情情绪", name = "怀旧老歌", cat = "怀旧", kw = "怀旧经典老歌", prefer = "1" },
    { group = "心情情绪", name = "甜美女声", cat = "甜美女声", kw = "甜美女声", prefer = "1" },
    { group = "心情情绪", name = "快乐时光", cat = "快乐", kw = "快乐元气", prefer = "1" },
    { group = "心情情绪", name = "躺平放空", cat = "躺平", kw = "躺平放松", prefer = "1" },
    { group = "心情情绪", name = "佛系静心", cat = "佛系", kw = "佛系静心纯音", prefer = "1" },
    { group = "心情情绪", name = "夜晚独处", cat = "夜晚", kw = "夜晚独处", prefer = "1" },
    { group = "心情情绪", name = "伤感流行", cat = "伤感", kw = "伤感流行", prefer = "1" },
    { group = "心情情绪", name = "R&B律动", cat = "R&B", kw = "", prefer = "0" },
}

local function on_cat()
    local idx_cat = 1
    local cv = ui.ddCat:get_value()
    if type(cv) == "table" then for k, v in pairs(cv) do idx_cat = tonumber(v) or tonumber(k) or 1 break end
    elseif cv then idx_cat = tonumber(cv) or 1 end
    local c = CATS[idx_cat] or CATS[1]
    set_status("正在加载「" .. c.name .. "」分类歌单…")
    dlg:update()
    local ok, pls = pcall(L.get_playlists_by_cat, c.cat, 0, 20, c.kw, c.prefer == "1")
    state.playlists = (ok and pls) or {}
    ui.ddPlaylist:clear()
    if #state.playlists == 0 then
        ui.ddPlaylist:add_value("未找到该分类歌单", 0)
        fill_song_list({}, "分类暂无歌曲")
        set_status("分类「" .. c.name .. "」暂未找到歌单，可试试其他分类")
        return
    end
    for i, p in ipairs(state.playlists) do
        local wan = math.floor((tonumber(p.playCount) or 0) / 10000)
        ui.ddPlaylist:add_value(string.format("《%s》 (%d万播放)", tostring(p.name), wan), i)
    end
    -- 直接自动加载热度最高第 1 个歌单的歌曲，用户可立即点歌
    local first_id = state.playlists[1].id
    local ok2, pl = pcall(L.get_playlist_detail, first_id)
    if ok2 and pl and pl.tracks then
        fill_song_list(pl.tracks)
        set_status("分类【" .. c.name .. "】已加载热门歌单《" .. tostring(pl.name) .. "》共 " .. tostring(#pl.tracks) .. " 首；上方下拉框可换其他歌单。")
    else
        fill_song_list({}, "歌单加载失败")
        set_status("歌单曲目读取失败，请点击「打开此歌单」重试")
    end
end

local function on_open_playlist()
    local pidx = 1
    local pv = ui.ddPlaylist:get_value()
    if type(pv) == "table" then for k, v in pairs(pv) do pidx = tonumber(v) or tonumber(k) or 1 break end
    elseif pv then pidx = tonumber(pv) or 1 end
    local p = state.playlists[pidx]
    if not p then set_status("请先点「加载分类」获取歌单列表") return end
    set_status("正在打开歌单《" .. tostring(p.name) .. "》…")
    dlg:update()
    local ok, pl = pcall(L.get_playlist_detail, p.id)
    if ok and pl and pl.tracks then
        fill_song_list(pl.tracks)
        set_status("已打开歌单《" .. tostring(pl.name) .. "》，共 " .. tostring(#pl.tracks) .. " 首。")
    else
        set_status("歌单读取失败，请重试")
    end
end

local function on_favs()
    local list = L.load_favs() or {}
    local brief = {}
    for _, s in ipairs(list) do brief[#brief + 1] = L.song_brief(s) end
    fill_song_list(brief, "收藏夹还是空的，搜歌后点右侧「❤ 收藏选中」添加吧")
    set_status("已打开我的收藏（共 " .. tostring(#brief) .. " 首）")
end

local function on_toggle_fav_selected()
    local idx = get_selected_song_index()
    local s = idx and state.songs[idx]
    if not s then set_status("请先选中一首歌曲再点收藏") return end
    local ok, added = pcall(L.toggle_fav, s)
    if ok then
        set_status(added and ("❤ 已收藏《" .. tostring(s.name) .. "》") or ("已从收藏移除《" .. tostring(s.name) .. "》"))
    else
        set_status("收藏操作失败")
    end
end

local function on_show_lyric_text()
    if #state.lyric_lines == 0 then
        set_status("当前暂无歌词文本，播放一首歌后会自动加载歌词")
        return
    end
    local ldlg = vlc.dialog("当前歌曲歌词全文 - 音乐聚合播放器")
    if not ldlg then return end
    local llist = ldlg:add_list("", 1, 1, 10, 20)
    for _, line in ipairs(state.lyric_lines) do
        llist:add_value("[" .. fmt_time(line.t) .. "]  " .. tostring(line.text), math.floor((line.t or 0) * 10))
    end
    ldlg:add_button("关闭", function() pcall(function() ldlg:close() end) end, 1, 22, 3, 1)
    ldlg:show()
    ldlg:update()
end

local function on_load_queue()
    local q = {}
    pcall(function()
        local root = vlc.playlist.get()
        local function walk(nodes)
            for _, it in ipairs(nodes or {}) do
                if it.children and #it.children > 0 then walk(it.children)
                elseif it.item then
                    local m = it.item:metas() or {}
                    local title = tostring(m.title or "")
                    local artist = tostring(m.artist or "")
                    local uri = tostring(it.path or it.item:uri() or "")
                    q[#q + 1] = { name = title ~= "" and title or uri, artist = artist, duration = tonumber(it.item:duration() or 0), source_label = "队列", _uri = uri }
                end
            end
        end
        if root and root.children then walk(root.children) end
    end)
    state.songs = q
    ui.lstSongs:clear()
    for i, s in ipairs(q) do
        ui.lstSongs:add_value(string.format("%d. %s - %s", i, s.name, s.artist), i)
    end
    set_status("已载入当前播放队列（共 " .. tostring(#q) .. " 首），点「▶ 播放选中」可切换播放。")
end

local function on_ctrl(cmd)
    pcall(function()
        if cmd == "prev" then vlc.playlist.prev()
        elseif cmd == "next" then vlc.playlist.next()
        elseif cmd == "toggle" then
            local st = vlc.playlist.status()
            if st == "playing" then vlc.playlist.pause() else vlc.playlist.play() end
        elseif cmd == "vol_down" then
            local v = (tonumber(vlc.volume.get()) or 256) - 8
            vlc.volume.set(math.max(0, math.min(512, v)))
        elseif cmd == "vol_up" then
            local v = (tonumber(vlc.volume.get()) or 256) + 8
            vlc.volume.set(math.max(0, math.min(512, v)))
        elseif cmd == "refresh" then
            load_lyric_for_song(state.cur_song or (function()
                local c = get_cur_info(); return { name = c.title, artist = c.artist, duration = c.length }
            end)(), "")
            return
        end
    end)
    -- 切歌类操作稍候刷新（本回调末尾立即刷新一次，下一次 time 回调或切歌回调再精刷）
    refresh_now_label()
end

local function build_dialog()
    dlg = vlc.dialog("音乐聚合播放器（VLC 原生插件扩展）")
    if not dlg then return false end

    ui.lblTitle = dlg:add_label("🎵 音乐聚合播放器  ·  多曲库聚合搜索 + 图标分类 + 同步歌词", 1, 1, 12, 1)
    ui.lblNow = dlg:add_label("当前：正在读取播放状态…", 1, 2, 12, 1)

    -- 控制栏（6 个按钮，每个 2 列）
    dlg:add_button("⏮ 上一首", function() on_ctrl("prev") end, 1, 3, 2, 1)
    dlg:add_button("⏯ 播放/暂停", function() on_ctrl("toggle") end, 3, 3, 2, 1)
    dlg:add_button("⏭ 下一首", function() on_ctrl("next") end, 5, 3, 2, 1)
    dlg:add_button("🔉 音量-", function() on_ctrl("vol_down") end, 7, 3, 2, 1)
    dlg:add_button("🔊 音量+", function() on_ctrl("vol_up") end, 9, 3, 2, 1)
    dlg:add_button("🔄 刷新歌词", function() on_ctrl("refresh") end, 11, 3, 2, 1)

    ui.lblLrcHead = dlg:add_label("♪ 实时同步歌词（当前句带 ▶ 标记，随播放自动滚动）", 1, 4, 12, 1)
    ui.lblPrev = dlg:add_label("　", 1, 5, 12, 1)
    ui.lblCur = dlg:add_label("▶ 播放音乐后这里实时显示歌词", 1, 6, 12, 1)
    ui.lblNext = dlg:add_label("　", 1, 7, 12, 1)

    -- 搜索行
    ui.txtKw = dlg:add_text_input("", 1, 8, 5, 1)
    ui.ddScope = dlg:add_dropdown(6, 8, 3, 1)
    local scopes = {}
    if L then scopes = L.list_search_scopes(conf) end
    if #scopes == 0 then scopes = { { key = "all", label = "全部曲库" } } end
    scope_keys = {}
    for i, sc in ipairs(scopes) do
        scope_keys[i] = sc.key
        ui.ddScope:add_value(sc.label, i)
    end
    dlg:add_button("🔍 搜索", on_search, 9, 8, 2, 1)
    dlg:add_button("🔥 热门新歌", on_hot, 11, 8, 2, 1)

    -- 分类行
    ui.ddCat = dlg:add_dropdown(1, 9, 8, 1)
    for i, c in ipairs(CATS) do ui.ddCat:add_value("【" .. c.group .. "】 " .. c.name, i) end
    dlg:add_button("📂 加载分类", on_cat, 9, 9, 2, 1)
    dlg:add_button("❤ 我的收藏", on_favs, 11, 9, 2, 1)

    -- 歌单行
    ui.ddPlaylist = dlg:add_dropdown(1, 10, 9, 1)
    ui.ddPlaylist:add_value("提示：点击上方「📂 加载分类」自动带出热门歌单列表", 0)
    dlg:add_button("📂 打开此歌单", on_open_playlist, 10, 10, 3, 1)

    -- 歌曲列表 + 右侧操作列
    ui.lstSongs = dlg:add_list("", 1, 11, 9, 13)
    dlg:add_button("▶ 播放选中", function() local i = get_selected_song_index(); if i then play_song_at(i, "play") else set_status("请先在列表里点选一首歌") end end, 10, 11, 3, 1)
    dlg:add_button("+ 加入队列", function() local i = get_selected_song_index(); if i then play_song_at(i, "enqueue") else set_status("请先选中歌曲") end end, 10, 12, 3, 1)
    dlg:add_button("📃 播放队列", on_load_queue, 10, 13, 3, 1)
    dlg:add_button("❤ 收藏选中", on_toggle_fav_selected, 10, 14, 3, 1)
    dlg:add_button("📜 歌词全文", on_show_lyric_text, 10, 15, 3, 1)
    dlg:add_button("⏹ 停止播放", function() pcall(function() vlc.playlist.stop() end); refresh_now_label() end, 10, 16, 3, 1)

    ui.lblStatus = dlg:add_label("提示：输入歌名点搜索，或选分类点「加载分类」，选中歌曲后点「▶ 播放选中」。所有操作都在 VLC 内部完成。", 1, 24, 12, 2)

    dlg:show()
    dlg:update()
    return true
end

function activate()
    local ok, err = pcall(function()
        local lib, lerr = ensure_lib()
        if not lib then
            set_status("加载曲库核心模块失败：" .. tostring(lerr))
            return
        end
        if not dlg then build_dialog() end
        dlg:show()
        bind_input_time(vlc.object.input())
        -- 初次打开加载一批热门新歌，打开即有歌单可听
        on_hot()
        refresh_now_label()
    end)
    if not ok then
        pcall(function() vlc.msg.err("音乐聚合播放器初始化提示: " .. tostring(err)) end)
    end
end

function deactivate()
    pcall(function()
        if state.input_bound then
            vlc.var.del_callback(state.input_bound, "time", on_time_changed)
            state.input_bound = nil
        end
    end)
end

function close()
    state.input_bound = nil
    dlg = nil
end
