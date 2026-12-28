--[[
    VLC 音乐聚合播放器 - 统一后端 JSON API
    由 %APPDATA%\vlc\lua\http\music\api.json 模板加载调用
]]

local src = (debug.getinfo(1, "S").source or ""):gsub("^@", "")
local mod_dir = src:match("^(.*)[/\\][^/\\]+$") or "."
package.path = mod_dir .. "/?.lua;" .. package.path

local L = require "netease_lib"
local M = {}
M.VERSION = "2.0"

local ok_hr, httprequests = pcall(require, "httprequests")
if not ok_hr then httprequests = nil end

--------------------------------------------------------------------
-- 小工具
--------------------------------------------------------------------
local function sep() return package.config:sub(1, 1) end
local function data_dir()
    local d = L.lua_dir()
    return d
end
local function meta_map_path() return data_dir() .. "/netease_url_meta.json" end
local function ctx_path(key)
    key = tostring(key or ""):gsub("[^%w_]", ""):sub(1, 40)
    if key == "" then key = "default" end
    return data_dir() .. "/netease_ctx_" .. key .. ".json"
end

local function load_json_file(path, def)
    local txt = L.read_file(path)
    if not txt or txt == "" then return def end
    local ok, t = pcall(L.json_decode, txt)
    if ok and type(t) == "table" then return t end
    return def
end
local function save_json_file(path, tbl)
    L.write_file(path, L.json_encode(tbl))
end

-- 记录 URL -> 精确元数据（歌名/歌手/封面/来源），让队列显示漂亮
local function record_url_meta(url, song, played_title)
    if not url or url == "" then return end
    local map = load_json_file(meta_map_path(), {})
    local clean_map = {}
    local n = 0
    for k, v in pairs(map) do
        if n < 500 then clean_map[k] = v; n = n + 1 end
    end
    clean_map[url] = {
        name = song.name or song.title or "",
        artist = song.artist or "",
        pic = L.https_url(song.pic or ""),
        source = song.source or "",
        source_label = song.source_label or "",
        sid = song.id,
        album = song.album or "",
        alt = played_title or "",
    }
    save_json_file(meta_map_path(), clean_map)
end

local function decode_json_param(s)
    if type(s) ~= "string" or s == "" then return nil end
    local ok, t = pcall(L.json_decode, s)
    if ok and type(t) == "table" then return t end
    local ok2, t2 = pcall(L.json_decode, (s:gsub("%+", " ")))
    if ok2 and type(t2) == "table" then return t2 end
    return nil
end

--------------------------------------------------------------------
-- 播放与队列核心
--------------------------------------------------------------------
-- 解析单首歌的播放 URL；VIP 或失败时可跨源找公开免费版（不绕过付费墙）
local function resolve_song_url(song, allow_alt, skip_check)
    local conf = L.load_conf()
    local url, err = L.get_play_url(song, conf, skip_check)
    local used_alt = nil
    if (not url or url == "") and allow_alt then
        local alt_song, alt_url = L.find_alternative(song, conf)
        if alt_song and alt_url then
            url = alt_url
            used_alt = (alt_song.source_label or alt_song.source or "其他来源") .. "免费版本"
        end
    end
    return url, err, used_alt
end

local function make_vlc_item(song, url, allow_cover_fill)
    local name = song.name or "未命名"
    local artist = L.trim(song.artist or "")
    local disp = (artist ~= "") and (name .. " - " .. artist) or name
    local metas = { title = name }
    if artist ~= "" then metas.artist = artist end
    if song.album and song.album ~= "" then metas.album = song.album end
    -- 本地缓存封面写入 item 的 artwork_url meta，VLC 原生播放列表与主窗口即可显示专辑封面图标
    local ok_c, art_uri = pcall(L.local_cover_uri_for_song, song, allow_cover_fill and true or false)
    if ok_c and art_uri and art_uri ~= "" then metas.artwork_url = art_uri end

    local it = { path = url, name = disp, title = name, metas = metas }
    if artist ~= "" then it.artist = artist end
    if song.album and song.album ~= "" then it.album = song.album end
    if tonumber(song.duration) and tonumber(song.duration) > 0 then
        it.duration = math.floor(tonumber(song.duration))
    end
    return it
end

local function get_queue()
    local out = {}
    local ok, root = pcall(vlc.playlist.get)
    if not ok or not root then return out end
    local cur_id = tonumber(vlc.playlist.current()) or -1
    local map = load_json_file(meta_map_path(), {})
    local function walk(nodes)
        for _, item in ipairs(nodes or {}) do
            if item.children and #item.children > 0 then
                walk(item.children)
            elseif not (item.flags and item.flags.disabled) and item.path ~= nil and tostring(item.path) ~= "" then
                local id = tonumber(item.id) or 0
                local path = tostring(item.path or "")
                local title, artist, local_art = "", "", ""
                pcall(function()
                    local real_item = item.item or item
                    local m = real_item:metas() or {}
                    title = m.title or ""
                    artist = m.artist or ""
                    local_art = m.artwork_url or ""
                end)
                local meta = map[path]
                local name, art, pic, src_label
                local m_sid, m_src = nil, ""
                if meta and meta.name and meta.name ~= "" then
                    m_sid = meta.sid
                    m_src = meta.source or ""
                    name = meta.name
                    art = meta.artist or artist
                    pic = (meta.pic and meta.pic ~= "") and meta.pic or local_art
                    src_label = meta.source_label or ""
                else
                    name = title
                    art = artist
                    if (name == "" or name == path) and item.name and item.name ~= "" then
                        local raw = tostring(item.name)
                        local a, b = raw:match("^(.-)%s+%-%s+(.+)$")
                        if a and b then name, art = a, (art ~= "" and art or b) else name = raw end
                    end
                    pic = local_art
                    src_label = ""
                end
                if name == "" or name == "nil" then name = tostring(item.name or "未知曲目") end
                out[#out + 1] = {
                    id = tostring(id), uri = path, name = name, artist = art or "",
                    pic = pic, source_label = src_label, sid = m_sid, source = m_src,
                    has_local_art = (local_art ~= ""),
                    duration = math.floor(tonumber(item.duration) or 0),
                    dur_text = L.fmt_duration(tonumber(item.duration) or 0),
                    current = (id == cur_id),
                }
            end
        end
    end
    if root.children then walk(root.children) end
    return out
end

-- 自动给队列条目原地刷上封面（set_meta artwork_url）与干净歌名，让 VLC 原生播放列表显示专辑封面图标而非橙色锥桶
local cover_filling = false
local cover_fail_ts = {} -- [path] = 失败时间戳，失败冷却 120 秒避免卡轮询
local function refresh_queue_covers(max_fill, allow_search)
    if cover_filling then return 0 end
    cover_filling = true
    local done = 0
    local ok_p, perr = pcall(function()
        local ok, root = pcall(vlc.playlist.get)
        if not ok or not root or not root.children then return end
        local map_path = meta_map_path()
        local map = load_json_file(map_path, {})
        local map_dirty = false
        local function walk(nodes)
            for _, it in ipairs(nodes or {}) do
                if done >= max_fill then return end
                if it.children and #it.children > 0 then
                    walk(it.children)
                elseif it.item and done < max_fill then
                    pcall(function()
                        local target = it.item
                        local m = target:metas() or {}
                        local art = m.artwork_url or ""
                        local path = tostring(it.path or "")
                        local meta = map[path]
                        -- 已有本地缓存封面则只确保歌名干净；没有封面则补齐封面并 set_meta 写入
                        local has_local = (art ~= "" and art:sub(1, 7) == "file://")
                        local last_fail = cover_fail_ts[path] or 0
                        local in_cooldown = (last_fail > 0 and (os.time() - last_fail) < 120)
                        if not has_local and not in_cooldown and path ~= "" then
                            local pic = (meta and meta.pic and meta.pic ~= "") and meta.pic or nil
                            local tmp_song = {
                                name = (meta and meta.name) or m.title or "",
                                artist = (meta and meta.artist) or m.artist or "",
                                pic = pic or ""
                            }
                            local local_uri = nil
                            if pic then
                                local_uri = L.local_cover_uri_for_song(tmp_song, false)
                            elseif allow_search and tmp_song.name ~= "" then
                                local new_pic = L.resolve_song_pic(tmp_song, false)
                                if new_pic and new_pic ~= "" then
                                    tmp_song.pic = new_pic
                                    local_uri = L.local_cover_uri_for_song(tmp_song, false)
                                    if meta then meta.pic = new_pic; map_dirty = true end
                                end
                            end
                            if local_uri and local_uri ~= "" then
                                pcall(function() target:set_meta("artwork_url", local_uri) end)
                                done = done + 1
                                cover_fail_ts[path] = nil
                            else
                                cover_fail_ts[path] = os.time()
                            end
                        end
                        -- 把顶层 metas 写入的歌名修正为干净的歌名（部分流自带标签带链接尾巴）
                        if meta and meta.name and meta.name ~= "" and m.title ~= meta.name then
                            pcall(function() target:set_meta("title", meta.name) end)
                        end
                    end)
                end
            end
        end
        walk(root.children)
        if map_dirty then save_json_file(map_path, map) end
    end)
    cover_filling = false
    return done
end

-- 批量播放：点击第 index 首（1-based），立即播放它，并把其余歌曲按「点击这首之后、再到之前」的顺序加入队列
local function play_batch(songs, index, opts)
    opts = opts or {}
    if type(songs) ~= "table" or #songs == 0 then return { ok = false, msg = "歌曲列表为空" } end
    index = tonumber(index) or 1
    if index < 1 or index > #songs then index = 1 end

    local first_song = songs[index]
    local url, err, used_alt = resolve_song_url(first_song, opts.allow_alt ~= false)
    if not url or url == "" then
        return { ok = false, msg = "《" .. tostring(first_song.name) .. "》无法播放：" .. tostring(err or "未找到可用音源") }
    end

    pcall(vlc.playlist.clear)
    if not first_song.pic or first_song.pic == "" then pcall(L.resolve_song_pic, first_song, false) end
    local it0 = make_vlc_item(first_song, url, true)
    local ok0, n0 = pcall(vlc.playlist.enqueue, { it0 })
    record_url_meta(url, first_song)
    L.save_now_playing({ url = url, name = first_song.name, title = first_song.name, artist = first_song.artist, source = first_song.source, id = first_song.id })
    pcall(vlc.playlist.play)
    pcall(function()
        local item = vlc.input.item()
        if item and opts.start_pos and tonumber(opts.start_pos) and tonumber(opts.start_pos) > 0 then
            -- 不常用，预留
        end
    end)

    -- 按顺序构建后续队列：index+1 .. #songs，然后 1 .. index-1
    local order = {}
    for i = index + 1, #songs do order[#order + 1] = i end
    for i = 1, index - 1 do order[#order + 1] = i end

    local added, failed = 1, 0
    local bridge_skipped = 0
    local max_extra = tonumber(opts.max_extra) or 30
    local kw_done = 0
    local batch = {}
    local resolved_unresolved = 0
    for _, idx in ipairs(order) do
        if added >= max_extra then break end
        local s = songs[idx]
        local u = nil
        local is_kw = (s.source == "kuwo")
        local is_bridge = (s.source == "qq" or s.source == "kugou" or s.source == "migu" or s.bridge == true)
        if is_bridge then
            -- 桥接曲库曲目（咪咕/QQ/酷狗）：前 12 首做严格同歌手+版本红线的快速免费流预匹配，硬预算保证几秒内建完队列
            if bridge_skipped < 12 then
                bridge_skipped = bridge_skipped + 1
                local ok_fp, fu = pcall(L.fast_pre_resolve, s, L.load_conf(), 1.6)
                if ok_fp and fu then u = fu end
            end
            if not u then resolved_unresolved = resolved_unresolved + 1 end
        elseif is_kw and kw_done >= 8 then
            failed = failed + 1
        else
            u = select(1, resolve_song_url(s, false, true)) -- 预入队跳过慢速流探测与替补，秒级入队
            if is_kw then kw_done = kw_done + 1 end
            if not u then failed = failed + 1 end
        end
        if u and u ~= "" then
            local ok_b, nb = pcall(vlc.playlist.enqueue, { make_vlc_item(s, u, false) })
            if ok_b and tonumber(nb) then
                record_url_meta(u, s)
                added = added + 1
            else
                failed = failed + 1
            end
        end
        batch[#batch + 1] = 1
    end

    local msg = "已开始播放《" .. tostring(first_song.name) .. "》，队列共 " .. tostring(added) .. " 首"
    if used_alt then msg = msg .. "（已自动切换至" .. used_alt .. "）" end
    if added <= 2 and failed > 0 then msg = msg .. "（部分曲目因版权/接口限制未能入队）"
    elseif failed + resolved_unresolved > 0 then msg = msg .. "（曲库扩充曲目已按优先级匹配免费版入队）" end
    -- 入队完成后先给前 3 首刷上封面，其余随前端轮询自动陆续刷封面，保证点歌秒级响应
    pcall(refresh_queue_covers, 3, true)
    return { ok = true, added = added, failed = failed, msg = msg, used_alt = used_alt }
end

-- 把歌曲加入队列末尾（不打断当前播放）
local function enqueue_songs(songs, play_now)
    local added, failed = 0, 0
    local first_err = nil
    for idx_s, s in ipairs(songs or {}) do
        local is_b = (s.source == "qq" or s.source == "kugou" or s.source == "migu" or s.bridge == true)
        local url, err = nil, nil
        if is_b and (idx_s > 1 or not play_now) then
            local ok_fp, fu = pcall(L.fast_pre_resolve, s, L.load_conf(), 2.0)
            if ok_fp and fu then url = fu end
        else
            url, err = resolve_song_url(s, is_b and true or false, not play_now or idx_s > 1)
            if not url and not is_b and s.is_vip then
                url = select(1, resolve_song_url(s, true, not play_now or idx_s > 1))
            end
        end
        if url and url ~= "" then
            local ok, n = pcall(vlc.playlist.enqueue, { make_vlc_item(s, url, idx_s <= 6) })
            if ok and tonumber(n) then
                record_url_meta(url, s)
                added = added + 1
            else
                failed = failed + 1
            end
        else
            failed = failed + 1
            first_err = first_err or err
        end
    end
    if play_now and added > 0 then
        pcall(vlc.playlist.play)
    end
    return {
        ok = added > 0, added = added, failed = failed,
        msg = string.format("已加入 %d 首到播放队列", added) .. (failed > 0 and ("（" .. failed .. " 首失败：" .. tostring(first_err or "版权/接口限制") .. "）") or ""),
    }
end

--------------------------------------------------------------------
-- 状态查询
--------------------------------------------------------------------
local function get_state()
    local st = { ok = true, state = "stopped", time = 0, length = 0, position = 0, volume = 100, rate = 1, currentplid = -1, random = false, loop = false, repeat_one = false, title = "", artist = "", album = "", pic = "" }
    if httprequests and httprequests.getstatus then
        local ok, raw = pcall(httprequests.getstatus, false)
        if ok and type(raw) == "table" then
            st.state = raw.state or "stopped"
            st.time = tonumber(raw.time) or 0
            st.length = tonumber(raw.length) or 0
            st.position = tonumber(raw.position) or 0
            st.volume = math.floor(((tonumber(raw.volume) or 256) / 256) * 100 + 0.5)
            st.vol256 = tonumber(raw.volume) or 256
            st.rate = tonumber(raw.rate) or 1
            st.currentplid = tonumber(raw.currentplid) or -1
            st.random = raw.random == true
            st.loop = raw.loop == true
            st.repeat_one = raw["repeat"] == true
            if raw.information and raw.information.category and raw.information.category.meta then
                local m = raw.information.category.meta
                st.title = m.title or ""
                st.artist = m.artist or ""
                st.album = m.album or ""
            end
        end
    else
        pcall(function() st.state = vlc.playlist.status() end)
        pcall(function()
            local input = vlc.object.input()
            if input then st.time = math.floor(vlc.var.get(input, "time") / 1000000) end
            st.length = math.floor(tonumber(vlc.input.item():duration()) or 0)
        end)
        st.volume = math.floor((tonumber(vlc.volume.get()) or 256) / 256 * 100 + 0.5)
        pcall(function() st.currentplid = vlc.playlist.current() end)
        pcall(function() st.random = vlc.var.get(vlc.object.playlist(), "random") == true end)
        pcall(function() st.loop = vlc.var.get(vlc.object.playlist(), "loop") == true end)
        pcall(function() st.repeat_one = vlc.var.get(vlc.object.playlist(), "repeat") == true end)
    end

    -- 优先用精确队列元数据补充当前歌曲名/歌手/封面（比网络流实时解析的标签干净）
    local q = get_queue()
    local cur
    for _, it in ipairs(q) do
        if it.current or (tonumber(it.id) == st.currentplid and st.currentplid >= 0) then cur = it; break end
    end
    if cur then
        if cur.name and cur.name ~= "" then st.title = cur.name end
        if cur.artist and cur.artist ~= "" then st.artist = cur.artist end
        if cur.pic and cur.pic ~= "" then st.pic = cur.pic end
        st.origin_source_label = cur.source_label
        st.source_label = cur.source_label
        local u_uri = tostring(cur.uri or "")
        if u_uri ~= "" then
            if u_uri:find("163%.com") or u_uri:find("126%.net") then st.source_label = "网易"
            elseif u_uri:find("kuwo%.cn") then st.source_label = "酷我"
            elseif u_uri:find("migu%.cn") then st.source_label = "咪咕"
            elseif u_uri:find("qq%.com") or u_uri:find("gtimg%.cn") then st.source_label = "QQ"
            elseif u_uri:sub(1, 7) == "file://" then st.source_label = "本地" end
        end
        if st.source_label == st.origin_source_label then st.origin_source_label = nil end
        st.sid = cur.sid
        st.source = cur.source
        if cur.has_local_art then st.has_art = true end
        if st.length <= 0 and cur.duration > 0 then st.length = cur.duration end
    end
    -- VLC 原生「上一首/下一首」或播放列表切歌时，同步刷新插件当前曲目记录，避免歌词/收藏等取到旧歌
    if cur and (cur.name or "") ~= "" then
        local npkey = tostring(cur.sid or "") .. "|" .. tostring(cur.name or "") .. "|" .. tostring(cur.uri or "")
        if npkey ~= _G.__np_sync_key then
            _G.__np_sync_key = npkey
            pcall(L.save_now_playing, { url = cur.uri, name = cur.name, title = cur.name, artist = cur.artist, source = cur.source or "", id = cur.sid })
        end
    end
    st.has_art = false
    pcall(function()
        local item = vlc.input.item()
        if item then
            local metas = item:metas()
            local art = metas and metas.artwork_url
            if art and art ~= "" and art ~= "nil" then st.has_art = true end
        end
    end)
    -- 停止/缓冲间隙 status 未带出元数据时，用 now_playing 记录兜底，避免卡片闪「暂无正在播放」
    if (st.title == "" or st.title == nil) and (st.state == "playing" or st.state == "buffering" or st.state == "stopped") then
        local np = L.load_now_playing() or {}
        if np.title and np.title ~= "" then st.title = np.title end
        if (st.artist == "" or st.artist == nil) and np.artist and np.artist ~= "" then st.artist = np.artist end
        if (st.pic == "" or st.pic == nil) and np.pic and np.pic ~= "" then st.pic = np.pic end
    end
    st.time_text = L.fmt_duration(st.time)
    st.length_text = L.fmt_duration(st.length)
    st.queue_count = #q
    st.queue = q
    return st
end

--------------------------------------------------------------------
-- 上下文缓存（搜索结果/歌单等列表缓存在后端，点播只传 ctx+index 避免长 URL）
--------------------------------------------------------------------
local function ctx_save(key, list)
    save_json_file(ctx_path(key), { items = list or {} })
end
local function ctx_load(key)
    local t = load_json_file(ctx_path(key), {})
    return t.items or {}
end

--------------------------------------------------------------------
-- 来源管理辅助
--------------------------------------------------------------------
local function normalize_api(a)
    return {
        id = a.id,
        name = L.trim(a.name or "自定义源"),
        search_url = L.trim(a.search_url or ""),
        play_url = L.trim(a.play_url or ""),
        list_path = L.trim(a.list_path or ""),
        play_json_path = L.trim(a.play_json_path or ""),
        name_field = L.trim(a.name_field or ""),
        artist_field = L.trim(a.artist_field or ""),
        id_field = L.trim(a.id_field or ""),
        duration_field = L.trim(a.duration_field or ""),
        url_field = L.trim(a.url_field or ""),
        enabled = a.enabled ~= false,
    }
end

local function sources_payload()
    local conf = L.load_conf()
    return {
        ok = true, conf = conf,
        scopes = L.list_search_scopes(conf),
        builtin_sources = {
            { key = "netease", name = "网易云音乐", kind = "direct", desc = "非 VIP 曲目直接播放，VIP 曲目可跨源找免费版" },
            { key = "kuwo", name = "酷我音乐", kind = "direct", desc = "直连免费播放通道（自动过滤试听片段）" },
            { key = "migu", name = "咪咕音乐曲库", kind = "bridge", desc = "扩充咪咕曲库搜索（覆盖大量华语流行曲库，自动匹配免费流）" },
            { key = "qq", name = "QQ音乐曲库", kind = "bridge", desc = "扩充 QQ 曲库搜索，点击播放自动按优先级匹配免费音源" },
            { key = "kugou", name = "酷狗音乐曲库", kind = "bridge", desc = "扩充酷狗曲库与热搜版本，点击播放自动匹配免费音源" },
            { key = "local", name = "本地音乐与我的补充", kind = "direct", desc = "本地文件夹音乐与手动添加的直链/补充歌曲，可优先播放本地" },
        },
    }
end

--------------------------------------------------------------------
-- 卸载清理（由设置页二次确认后触发；独立 .cmd 卸载脚本同样保留）
--------------------------------------------------------------------
local function do_uninstall(keep_conf)
    local removed, failed = {}, {}
    local cdir = L.config_dir()
    local files = {
        cdir .. "\\lua\\extensions\\netease_player.lua",
        cdir .. "\\lua\\extensions\\netease_search.lua",
        cdir .. "\\lua\\extensions\\netease_lyrics.lua",
        cdir .. "\\lua\\extensions\\netease_playlist.lua",
        cdir .. "\\lua\\extensions\\netease_sources.lua",
        cdir .. "\\lua\\extensions\\netease_uninstall.lua",
        cdir .. "\\lua\\modules\\netease_lib.lua",
        cdir .. "\\lua\\modules\\netease_api.lua",
        cdir .. "\\lua\\intf\\netease_ticker.lua",
        cdir .. "\\lua\\http\\music\\index.html",
        cdir .. "\\lua\\http\\music\\api.json",
        cdir .. "\\lua\\now_playing_cache.txt",
        data_dir() .. "/netease_now_playing.json",
        data_dir() .. "/netease_url_meta.json",
    }
    for _, f in ipairs(files) do
        if L.read_file(f) then
            local ok = os.remove(f)
            if ok then removed[#removed + 1] = f else failed[#failed + 1] = f end
        end
    end
    if not keep_conf then
        os.remove(cdir .. "\\lua\\netease_sources.json")
    end
    -- 还原 vlcrc 中由本插件添加的配置项
    local rc = cdir .. "\\vlcrc"
    local txt = L.read_file(rc)
    if txt then
        local lines = {}
        for l in (txt .. "\n"):gmatch("(.-)\r?\n") do
            if not l:match("^http%-password=") and not l:match("^http%-port=") and not l:match("^http%-host=") then
                if l:match("^extraintf=") then
                    local toks = {}
                    for t in l:sub(11):gmatch("[^,]+") do
                        local tt = L.trim(t)
                        if tt ~= "" and tt ~= "http" and tt ~= "luaintf" then toks[#toks + 1] = tt end
                    end
                    lines[#lines + 1] = (#toks > 0) and ("extraintf=" .. table.concat(toks, ",")) or "#extraintf="
                else
                    lines[#lines + 1] = l
                end
            end
        end
        L.write_file(rc, table.concat(lines, "\r\n"))
    end
    return { ok = true, removed = #removed, failed = #failed, msg = "插件文件与配置已清理（保留自定义来源与收藏配置）。请关闭并重新打开 VLC 使更改完全生效。", need_restart = true }
end

--------------------------------------------------------------------
-- 主路由入口
--------------------------------------------------------------------
function M.handle(req)
    req = req or {}
    local act = tostring(req.action or "state")

    if act == "cover_fill" then
        local song = decode_json_param(req.song)
        if not song then
            song = { name = req.title or "", artist = req.artist or "", pic = req.pic or "" }
        end
        local pic = L.resolve_song_pic(song, false)
        if pic and pic ~= "" then return { ok = true, pic = pic } end
        return { ok = false, pic = "" }

    elseif act == "ping" then
        return { ok = true, version = M.VERSION, vlc = vlc.misc.version(), now = os.time() }

    elseif act == "state" then
        local st = get_state()
        -- 注意：state 为高频轮询接口，绝不在这里执行任何外网搜索或封面图片下载，避免阻塞 Lua HTTP 队列
        return st

    elseif act == "control" then
        local c0 = tostring(req.command or "")
        if c0 == "volume" or c0 == "vol" then
            local val = tonumber(req.val)
            if not val then return { ok = false, msg = "缺少 val 参数" } end
            val = math.max(0, math.min(512, math.floor(val + 0.5)))
            local ok_v = pcall(function() vlc.volume.set(val) end)
            if not ok_v then
                -- 兜底：直接设置播放器音量变量（0.0~1.0 对应 0~256）
                pcall(function() vlc.var.set(vlc.object.playlist(), "volume", val / 256.0) end)
            end
            return { ok = true, volume = val, vol256 = val, vol_pct = math.floor(val / 256 * 1000 + 0.5) / 10 }
        end
        if c0 == "pl_seek" or c0 == "seek" then
            local target = tonumber(req.val) or 0
            if target < 0 then target = 0 end
            local ok_s = pcall(function()
                local input = vlc.object.input()
                if input then vlc.var.set(input, "time", math.floor(target * 1000000)) end
            end)
            if not ok_s and httprequests then
                pcall(httprequests.processcommands)
            end
            return { ok = true }
        end
        -- 直接复用 VLC 官方 processcommands 处理 command / id / val / input 参数
        if httprequests then
            local ok, err = pcall(httprequests.processcommands)
            if not ok then return { ok = false, msg = tostring(err) } end
        else
            local c = req.command
            if c == "pl_pause" then vlc.playlist.pause()
            elseif c == "pl_forceresume" or c == "pl_play" then vlc.playlist.play()
            elseif c == "pl_stop" then vlc.playlist.stop()
            elseif c == "pl_next" then vlc.playlist.next()
            elseif c == "pl_previous" then vlc.playlist.prev()
            elseif c == "pl_empty" then vlc.playlist.clear()
            end
        end
        return { ok = true }

    elseif act == "play_id" or act == "play_item" then
        local id = tonumber(req.id or -1) or -1
        if id < 0 then return { ok = false, msg = "缺少队列项 ID" } end
        pcall(vlc.playlist.gotoitem, id)
        pcall(vlc.playlist.play)
        return { ok = true }

    elseif act == "play_item_legacy" then
        -- 播放队列中指定 id 的项
        local id = tonumber(req.id or -1) or -1
        if id < 0 then return { ok = false, msg = "缺少队列项 ID" } end
        if httprequests then
            req.command = "pl_play"
            pcall(httprequests.processcommands)
        else
            vlc.playlist.gotoitem(id)
        end
        return { ok = true }

    elseif act == "restore_queue" then
        local items = decode_json_param(req.items)
        if type(items) ~= "table" then return { ok = false, msg = "无可恢复数据" } end
        local n = 0
        for _, it in ipairs(items) do
            local u = it.path or it.uri or ""
            u = tostring(u or "")
            if u ~= "" and u ~= "nil" then
                local name = tostring(it.name or it.title or "曲目")
                local artist = tostring(it.artist or "")
                if artist == "nil" then artist = "" end
                local disp = (artist ~= "") and (name .. " - " .. artist) or name
                local item = { path = u, name = disp, title = name, metas = { title = name } }
                if artist ~= "" then item.metas.artist = artist; item.artist = artist end
                local ok = pcall(vlc.playlist.enqueue, { item })
                if ok then n = n + 1 end
            end
        end
        return { ok = n > 0, restored = n, msg = "已恢复 " .. n .. " 首到队列" }

    elseif act == "del_item" then
        local id = tonumber(req.id or -1) or -1
        if id >= 0 then
            pcall(vlc.playlist.delete, id)
        end
        return { ok = true }

    elseif act == "search" then
        local q = L.trim(req.q or "")
        if q == "" then return { ok = false, msg = "请输入搜索关键词" } end
        local scope = req.scope or "all"
        local conf = L.load_conf()
        local list, errors = L.search_multi(q, scope, conf)
        pcall(L.fill_songs_pics_batch, list, 20)
        -- 相关性智能重排：原版同名+原唱歌手优先，伴奏/KTV/串烧/纯音乐等非原唱版本降权
        do
            local words = {}
            for w in q:gmatch("%S+") do words[#words + 1] = w:lower() end
            local title_q = #words > 1 and table.concat(words, " ", 2) or (words[1] or "")
            local artist_q = #words > 1 and words[1] or nil
            local qlow = q:lower()
            local function has_kw(text, kws)
                for _, k in ipairs(kws) do
                    if text:find(k, 1, true) then return true end
                end
                return false
            end
            local bad_heavy = { "伴奏", "ktv", "karaoke", "纯音乐", "instrumental", "钢琴", "器乐", "八音盒", "古筝", "萨克斯" }
            local bad_mid = { "串烧", "合集", "合辑", "medley", "铃声", "片段", "试听版", "剪辑" }
            local bad_light = { "dj", "remix", "降调", "升调", "变速", "慢速", "加速" }
            local scored = {}
            for i, s in ipairs(list or {}) do
                local sc = 0
                local nm = (s.name or ""):lower()
                local cl = (s.clean_name or s.name or ""):lower()
                local ar = (s.artist or ""):lower()
                local dur = tonumber(s.duration) or 0
                local base = nm:gsub("%s*%(.*%)", ""):gsub("%s*（.*）", ""):gsub("%s*【.*】", ""):gsub("%s*%[.*%]", "")
                base = base:gsub("^%s+", ""):gsub("%s+$", "")
                if base == title_q then sc = sc + 85 end
                if nm == title_q or cl == title_q then sc = sc + 65 end
                if cl ~= title_q and nm ~= title_q and cl:sub(1, #title_q) == title_q then sc = sc + 10 end
                if artist_q and artist_q ~= "" and ar:find(artist_q, 1, true) then sc = sc + 95 end
                if artist_q then
                    for w in title_q:gmatch("%S+") do
                        if ar:find(w, 1, true) and #w >= 2 then sc = sc + 12 end
                    end
                end
                if not has_kw(qlow, { "伴奏", "ktv", "纯音乐", "instrumental", "钢琴", "器乐", "八音盒", "古筝", "萨克斯" }) and has_kw(nm, bad_heavy) then
                    sc = sc - 260
                end
                if not has_kw(qlow, { "串烧", "合集", "铃声", "片段" }) and has_kw(nm, bad_mid) then
                    sc = sc - 180
                end
                if has_kw(nm, bad_light) and not has_kw(qlow, bad_light) then
                    sc = sc - 40
                end
                if has_kw(nm, { "翻唱", "cover" }) and not has_kw(qlow, { "翻唱", "cover" }) then
                    sc = sc - 8
                end
                if nm == title_q and not has_kw(nm, bad_heavy) and not has_kw(nm, bad_mid) then
                    sc = sc + 25
                end
                if not s.is_vip and tonumber(s.fee) ~= 1 and tonumber(s.fee) ~= 4 then sc = sc + 12 end
                if s.source == "local" or s.source == "extra" or tostring(s.source or ""):sub(1,4) == "api:" then sc = sc + 40 end
                if dur > 0 and dur < 120 and not has_kw(qlow, { "片段", "铃声", "剪辑" }) then sc = sc - 50 end
                if dur > 480 and not has_kw(qlow, { "串烧", "合集", "完整" }) then sc = sc - 45 end
                scored[i] = { s = s, sc = sc, i = i }
            end
            table.sort(scored, function(x, y)
                if x.sc ~= y.sc then return x.sc > y.sc end
                return x.i < y.i
            end)
            local re = {}
            for i, it in ipairs(scored) do re[i] = it.s end
            list = re
            if #list > 60 then
                local trimmed = {}
                for i = 1, 60 do trimmed[i] = list[i] end
                list = trimmed
            end
        end
        local brief = {}
        for i, s in ipairs(list or {}) do brief[i] = L.song_brief(s) end
        ctx_save("search", brief)
        return { ok = true, results = brief, count = #brief, errors = errors or {}, scope = scope, q = q }

    elseif act == "play" then
        local song = decode_json_param(req.song)
        if song then
            -- 单曲点播应当立即播放：先清当前队列放入该曲并触发 play，再尽力补充少量同上下文后续曲目
            local u_s, lbl_s = resolve_song_url(song, (song.source == "qq" or song.source == "kugou" or song.source == "migu" or song.bridge == true), false)
            if u_s then
                pcall(vlc.playlist.clear)
                pcall(vlc.playlist.enqueue, { make_vlc_item(song, u_s, false) })
                record_url_meta(u_s, song)
                L.save_now_playing({ url = u_s, name = song.name, artist = song.artist, source = song.source, id = song.id })
                pcall(vlc.playlist.play)
                return { ok = true, msg = "已开始播放《" .. tostring(song.name) .. "》" .. (lbl_s and ("（" .. tostring(lbl_s) .. "）") or "") }
            end
            local r = enqueue_songs({ song }, true)
            if not r.ok and r.failed > 0 and req.alt ~= "0" then
                -- 单曲点播失败时自动尝试跨源免费替补
                local u, _, ua = resolve_song_url(song, true)
                if u then
                    pcall(vlc.playlist.clear)
                    pcall(vlc.playlist.enqueue, { make_vlc_item(song, u) })
                    record_url_meta(u, song)
                    L.save_now_playing({ url = u, name = song.name, artist = song.artist, source = song.source, id = song.id })
                    pcall(vlc.playlist.play)
                    return { ok = true, msg = "已播放免费替补版本（" .. tostring(ua) .. "）" }
                end
            end
            return r
        end
        local ctx = req.ctx
        local index = tonumber(req.index or 1) or 1
        local list = (ctx and ctx ~= "") and ctx_load(ctx) or {}
        if #list == 0 then return { ok = false, msg = "列表已过期，请刷新后重试" } end
        local mode = req.mode or "play"
        if mode == "enqueue" then
            return enqueue_songs(list, false)
        elseif mode == "play_all" then
            return play_batch(list, 1, {})
        end
        return play_batch(list, index, {})

    elseif act == "enqueue" then
        local song = decode_json_param(req.song)
        if song then return enqueue_songs({ song }, false) end
        local ctx = req.ctx
        local list = (ctx and ctx ~= "") and ctx_load(ctx) or {}
        if #list == 0 then return { ok = false, msg = "列表为空" } end
        return enqueue_songs(list, false)

    elseif act == "lyric" then
        local info = decode_json_param(req.info) or {}
        info.title = info.title or ""
        info.artist = info.artist or ""
        -- 始终以后端当前真实播放队列项为准补全 uri / sid / source / duration_sec，切下一首或同名歌也不串歌词
        local st = get_state()
        if st.title and st.title ~= "" then info.title = st.title end
        if st.artist and st.artist ~= "" then info.artist = st.artist end
        if st.length and tonumber(st.length) and tonumber(st.length) > 0 then info.duration_sec = st.length end
        info.sid = st.sid
        info.source = (st.source and st.source ~= "") and st.source or ""
        local ok_i, item = pcall(vlc.input.item)
        if ok_i and item then pcall(function() info.uri = vlc.strings.make_path(item.uri or "") end) end
        local function build_lyric_payload(info)
            local lrc, src_desc, src_key, ne_id, matched_title = L.get_lyric_multi(info)
            if lrc and #L.trim(lrc) > 0 then
                local cur_t = L.norm(L.strip_parens(info.title))
                local mt_t = L.norm(L.strip_parens(matched_title or ""))
                local full_cur = L.norm(info.title or "")
                local full_mt = L.norm(matched_title or "")
                if matched_title and cur_t ~= "" and mt_t ~= "" and cur_t ~= mt_t and full_cur ~= full_mt then
                    return { ok = false, msg = "已拦截不匹配歌词（源返回了《" .. tostring(matched_title) .. "》），请点「换源」重试", lines = {}, rejected = true }
                end
                local lines = L.parse_lrc(lrc)
                local isWordByWord = false
                if ne_id and tostring(ne_id) ~= "" then
                    local ok_y, yrc = pcall(L.ne_yrc_lines, tostring(ne_id))
                    if ok_y and yrc and #yrc > 0 then
                        lines = yrc
                        isWordByWord = true
                        src_desc = (src_desc or "网易云音乐") .. " · 逐字歌词"
                    end
                end
                return { ok = true, lines = lines, source = src_desc or "在线歌词", raw = lrc, word_by_word = isWordByWord, matched_title = matched_title }
            end
            return { ok = false, msg = src_desc or "未找到歌词", lines = {} }
        end
        return build_lyric_payload(info)

    elseif act == "alt" then
        local song = decode_json_param(req.song)
        if not song then return { ok = false, msg = "缺少歌曲信息" } end
        local alt_song, alt_url, label = L.find_alternative(song)
        if alt_song and alt_url then
            pcall(vlc.playlist.clear)
            pcall(vlc.playlist.enqueue, { make_vlc_item(alt_song, alt_url, false) })
            record_url_meta(alt_url, alt_song)
            L.save_now_playing({ url = alt_url, name = alt_song.name, artist = alt_song.artist, source = alt_song.source, id = alt_song.id })
            pcall(vlc.playlist.play)
            local msg = "已切换到「" .. tostring(label or "免费音源") .. "」播放《" .. tostring(alt_song.name) .. "》免费版本"
            return { ok = true, msg = msg, alt_info = { name = alt_song.name, artist = alt_song.artist, source = label, msg = msg } }
        end
        return { ok = false, msg = tostring(alt_url or "未找到免费替代版本") }

    elseif act == "home" then
        local new_songs = L.get_recommend_new_songs(12) or {}
        local pls = L.get_recommend_playlists(12) or {}
        local charts = L.get_chart_cards(4) or {}
        ctx_save("home_new", new_songs)
        return { ok = true, new_songs = new_songs, playlists = pls, charts = charts }

    elseif act == "home_new_refresh" then
        -- 换一批推荐新歌：推荐接口 + 官方新歌榜候选池，排除当前已显示的歌曲，保证每次点击都有新鲜感
        local limit = 12
        local pool, poolSeen = {}, {}
        local ex = {}
        for tok in tostring(req.exclude or ""):gmatch("[^,]+") do ex[tok] = true end
        local function item_key(s)
            local id = tostring(s.id or "")
            if id ~= "" then return id end
            return tostring(s.name or "") .. "|" .. tostring(s.artist or "")
        end
        local function push_item(s)
            if type(s) ~= "table" then return end
            local k = item_key(s)
            if not poolSeen[k] then
                poolSeen[k] = true
                pool[#pool + 1] = s
            end
        end
        local ok_r, rec = pcall(L.get_recommend_new_songs, 30)
        if ok_r and type(rec) == "table" then
            for _, s in ipairs(rec) do push_item(s) end
        end
        local ok_p, pl = pcall(L.get_playlist_detail, "3779629")
        if ok_p and type(pl) == "table" and type(pl.tracks) == "table" then
            for _, s in ipairs(pl.tracks) do
                if #pool >= 60 then break end
                push_item(s)
            end
        end
        math.randomseed((os.time() % 1000000) + math.floor((os.clock() or 0) * 10000))
        math.random(); math.random()
        local fresh, rest = {}, {}
        for _, s in ipairs(pool) do
            if ex[item_key(s)] then rest[#rest + 1] = s else fresh[#fresh + 1] = s end
        end
        local function shuffle_list(list)
            for i = #list, 2, -1 do
                local j = math.random(i)
                list[i], list[j] = list[j], list[i]
            end
        end
        shuffle_list(fresh)
        shuffle_list(rest)
        local picked = {}
        for i = 1, #fresh do
            if #picked >= limit then break end
            picked[#picked + 1] = fresh[i]
        end
        for i = 1, #rest do
            if #picked >= limit then break end
            picked[#picked + 1] = rest[i]
        end
        ctx_save("home_new", picked)
        return { ok = true, new_songs = picked }

    elseif act == "discover" then
        local kind = req.kind or "hot"
        local cat = req.cat or "全部"
        local offset = tonumber(req.offset or 0) or 0
        local pls_limit = math.max(24, math.min(60, tonumber(req.limit) or 24))
        local prefer_kw = (tostring(req.prefer or "") == "1")
        if kind == "charts" then
            local cards = L.get_chart_cards(8)
            return { ok = true, kind = kind, cards = cards, playlists = {} }
        elseif kind == "new" then
            local ns = L.get_recommend_new_songs(12) or {}
            ctx_save("discover_new", ns)
            return { ok = true, kind = kind, new_songs = ns, playlists = L.get_playlists_by_cat(cat, offset, pls_limit, req.kw, prefer_kw) or {}, offset = offset, limit = pls_limit }
        end
        local pls = L.get_playlists_by_cat(cat, offset, pls_limit, req.kw, prefer_kw) or {}
        return { ok = true, kind = kind, cat = cat, playlists = pls, offset = offset, limit = pls_limit }

    elseif act == "playlist" then
        local pl, err = L.get_playlist_detail(req.id or "")
        if not pl then return { ok = false, msg = err } end
        ctx_save("playlist", pl.tracks)
        return { ok = true, playlist = pl }

    elseif act == "import_playlist" then
        local raw = L.trim(req.id or "")
        local id = raw:match("id=(%d+)") or raw:match("playlist/(%d+)") or raw:match("(%d%d%d%d+)")
        if not id then return { ok = false, msg = "未能识别歌单 ID 或链接，请粘贴完整歌单链接或纯数字 ID" } end
        local pl, err = L.get_playlist_detail(id)
        if not pl then return { ok = false, msg = tostring(err) } end
        local mode = req.mode or "enqueue"
        local max_n = 100
        local free_tracks, skipped = {}, 0
        for _, t in ipairs(pl.tracks or {}) do
            if t.is_vip or tonumber(t.fee) == 1 or tonumber(t.fee) == 4 then
                skipped = skipped + 1
            elseif #free_tracks < max_n then
                free_tracks[#free_tracks + 1] = t
            end
        end
        ctx_save("playlist", pl.tracks)
        local r
        if mode == "play" then
            if #free_tracks == 0 then return { ok = false, msg = "该歌单内没有可直接播放的免费歌曲（可在搜索后使用跨源免费替补）" } end
            r = play_batch(free_tracks, 1, { max_extra = 99 })
        else
            r = enqueue_songs(free_tracks, false)
        end
        r.playlist = { id = pl.id, name = pl.name, cover = pl.cover }
        r.skipped_vip = skipped
        r.skipped_limit = math.max(0, #pl.tracks - #free_tracks - skipped)
        return r

    elseif act == "sources_get" then
        return sources_payload()

    elseif act == "sources_save" then
        local data = decode_json_param(req.data)
        if not data then return { ok = false, msg = "配置参数无效" } end
        local conf = L.load_conf()
        if type(data.play_sources) == "table" then
            local valid_ps = { netease = true, kuwo = true, migu = true, qq = true, kugou = true, ["local"] = true }
            local seq, dup = {}, {}
            for _, k in ipairs(data.play_sources) do
                k = tostring(k)
                if valid_ps[k] and not dup[k] then dup[k] = true; seq[#seq + 1] = k end
            end
            if #seq > 0 then conf.play_sources = seq end
            conf.src_v6_migrated = true
        end
        if type(data.lyric_sources) == "table" then conf.lyric_sources = data.lyric_sources end
        if type(data.search_scope) == "string" then conf.search_scope = data.search_scope end
        local ok, err = L.save_conf(conf)
        return { ok = ok, msg = ok and "已保存音源设置" or (err or "保存失败") }

    elseif act == "api_save" then
        local a = decode_json_param(req.api)
        if not a or type(a) ~= "table" then return { ok = false, msg = "接口数据无效" } end
        local api = normalize_api(a)
        local conf = L.load_conf()
        if not api.id or tostring(api.id) == "" then
            api.id = tostring(os.time()) .. tostring(math.random(100, 999))
            conf.custom_apis[#conf.custom_apis + 1] = api
        else
            api.id = tostring(api.id):gsub("^api:", "")
            local found = false
            for i, old in ipairs(conf.custom_apis) do
                if tostring(old.id) == api.id then conf.custom_apis[i] = api; found = true; break end
            end
            if not found then conf.custom_apis[#conf.custom_apis + 1] = api end
        end
        local ok, err = L.save_conf(conf)
        local out = sources_payload()
        out.ok = ok
        out.msg = ok and ("已保存来源「" .. api.name .. "」") or (err or "保存失败")
        return out

    elseif act == "api_del" or act == "api_toggle" then
        local id = tostring(req.id or ""):gsub("^api:", "")
        local conf = L.load_conf()
        local found = false
        for i = #conf.custom_apis, 1, -1 do
            local a = conf.custom_apis[i]
            if tostring(a.id) == id then
                if act == "api_del" then
                    table.remove(conf.custom_apis, i)
                else
                    a.enabled = not (a.enabled ~= false)
                end
                found = true
                break
            end
        end
        if not found then return { ok = false, msg = "未找到该自定义来源" } end
        L.save_conf(conf)
        local out = sources_payload()
        out.msg = act == "api_del" and "已删除该来源" or "已切换启用状态"
        return out

    elseif act == "api_test" then
        local a = decode_json_param(req.api)
        if not a then return { ok = false, msg = "接口参数无效" } end
        a = normalize_api(a)
        a.id = a.id or "test_preview"
        local log, ok = L.test_custom_api(a, req.keyword)
        return { ok = ok, log = log, msg = ok and "测试流程完成（详见日志）" or "测试未通过（详见日志）" }

    elseif act == "extra_add" then
        local title = L.trim(req.title or "")
        local url = L.trim(req.url or "")
        local api_id = L.trim(req.api_id or "")
        if title == "" or (url == "" and api_id == "") then
            return { ok = false, msg = "请填写歌曲名，以及播放直链 URL 或选择解析接口" }
        end
        local conf = L.load_conf()
        conf.extra_songs = conf.extra_songs or {}
        table.insert(conf.extra_songs, 1, { title = title, name = title, artist = L.trim(req.artist or ""), url = url, api_id = api_id })
        L.save_conf(conf)
        return { ok = true, msg = "已添加补充音乐「" .. title .. "」" }

    elseif act == "extra_del" then
        local idx = tonumber(req.index or 0) or 0
        local conf = L.load_conf()
        if idx >= 1 and idx <= #(conf.extra_songs or {}) then
            table.remove(conf.extra_songs, idx)
            L.save_conf(conf)
            return { ok = true, msg = "已删除该补充音乐" }
        end
        return { ok = false, msg = "索引无效" }

    elseif act == "dir_add" then
        local path = L.trim(req.path or "")
        if path == "" or not L.dir_readable(path) then return { ok = false, msg = "目录不存在或无法读取：" .. tostring(path) } end
        local conf = L.load_conf()
        conf.local_dirs = conf.local_dirs or {}
        for _, d in ipairs(conf.local_dirs) do
            if d == path then return { ok = false, msg = "该目录已在列表中" } end
        end
        table.insert(conf.local_dirs, path)
        L.save_conf(conf)
        return { ok = true, msg = "已添加本地音乐目录" }

    elseif act == "dir_del" then
        local idx = tonumber(req.index or 0) or 0
        local conf = L.load_conf()
        if idx >= 1 and idx <= #(conf.local_dirs or {}) then
            table.remove(conf.local_dirs, idx)
            L.save_conf(conf)
            return { ok = true, msg = "已移除该目录" }
        end
        return { ok = false, msg = "索引无效" }

    elseif act == "conf_import" then
        local j = decode_json_param(req.json)
        if not j or type(j) ~= "table" then return { ok = false, msg = "导入内容不是有效的 JSON 配置对象" } end
        local cur = L.load_conf()
        local keys = { "play_sources", "lyric_sources", "search_scope", "local_dirs", "custom_apis", "extra_songs" }
        for _, k in ipairs(keys) do if j[k] ~= nil then cur[k] = j[k] end end
        local ok, err = L.save_conf(cur)
        local out = sources_payload()
        out.ok = ok
        out.msg = ok and "已成功导入来源配置" or (err or "导入失败")
        return out

    elseif act == "favs_get" then
        local favs = L.load_favs()
        local brief = {}
        for i, s in ipairs(favs) do brief[i] = L.song_brief(s) end
        ctx_save("favs", brief)
        return { ok = true, favs = brief }

    elseif act == "fav_toggle" then
        local song = decode_json_param(req.song)
        if not song then return { ok = false, msg = "缺少歌曲信息" } end
        local is_fav, list = L.toggle_fav(song)
        local brief = {}
        for i, s in ipairs(list) do brief[i] = L.song_brief(s) end
        ctx_save("favs", brief)
        return { ok = true, fav = is_fav, favs = brief, msg = is_fav and "已加入「我的收藏」" or "已取消收藏" }

    elseif act == "clear_cache" then
        L.clear_local_cache()
        pcall(os.remove, meta_map_path())
        return { ok = true, msg = "已清理本地缓存" }

    elseif act == "uninstall" then
        if req.confirm ~= "YES_UNINSTALL" then return { ok = false, msg = "未确认卸载操作" } end
        return do_uninstall(req.keep_conf ~= "0")

    elseif act == "local_list" then
        local conf = L.load_conf()
        local kw = req.q or ""
        local list, errors = L.search_multi(kw, "local", conf)
        local brief = {}
        for i, s in ipairs(list or {}) do brief[i] = L.song_brief(s) end
        ctx_save("local", brief)
        local albums = {}
        if type(L.list_local_albums) == "function" then
            local ok_a, als = pcall(L.list_local_albums, kw, conf.local_dirs or {})
            if ok_a and type(als) == "table" then
                for i, a in ipairs(als) do
                    if i > 60 then break end
                    local tbrief = {}
                    for j, ts in ipairs(a.tracks or {}) do tbrief[j] = L.song_brief(ts) end
                    local ckey = "local_album_" .. tostring(i)
                    ctx_save(ckey, tbrief)
                    albums[#albums + 1] = { key = ckey, name = a.name, artist = a.artist, count = #tbrief, pic = a.pic or "", tracks = tbrief }
                end
            end
        end
        return { ok = true, results = brief, count = #brief, albums = albums, album_count = #albums, local_dirs = conf.local_dirs or {}, extra_songs = conf.extra_songs or {} }
    end

    return { ok = false, msg = "未知的操作：" .. tostring(act) }
end

return M
