--[[
    VLC 音乐插件：网易云歌词 (netease_lyrics.lua)
    功能：显示当前播放歌曲的歌词。
          优先读取歌曲同目录下的同名 .lrc 文件；没有则自动从网易云音乐匹配歌词。
          带时间轴的 LRC 会自动逐句滚动高亮（当前句居中放大），并支持“上一句/下一句”跳转；
          没有时间轴的纯文本歌词则按页显示。切歌后自动刷新。
          逐句自动跟随由同套插件里的 netease_ticker.lua（Lua 接口定时器）驱动：
          本插件只写心跳文件，定时器每 0.25 秒触发一次 meta_changed 回调完成刷新。
    安装位置：%APPDATA%\vlc\lua\extensions\netease_lyrics.lua
    使用：播放歌曲后，VLC 菜单「视图」→「显示当前歌曲歌词（逐句滚动/自动匹配网易云）」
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

local PAGE_SIZE  = 20   -- 纯文本歌词每页行数
local WIN_BEFORE = 4    -- 逐句滚动：当前句上方显示的行数
local WIN_AFTER  = 4    -- 逐句滚动：当前句下方显示的行数

-- 与 netease_ticker.lua 约定的心跳文件（写入当前时间戳，关闭歌词窗口后删除）
-- 注意：路径必须用函数延迟计算。VLC 启动扫描扩展时还没加载 os 等标准库，
-- 顶层直接调用 os.getenv 会导致整个插件注册失败。
local function heartbeat_path()
    return (os.getenv("TEMP") or ".") .. "\\netease_lyrics.heartbeat"
end

local function heartbeat()
    local f = io.open(heartbeat_path(), "w")
    if f then
        f:write(tostring(os.time()))
        f:close()
    end
end

local function heartbeat_stop()
    pcall(os.remove, heartbeat_path())
end

--------------------------------------------------------------------
-- 通用小工具
--------------------------------------------------------------------
local function trim(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function norm(s)
    return (tostring(s or ""):lower():gsub("%s+", ""))
end

local function utf8_char(cp)
    if cp < 0x80 then
        return string.char(cp)
    elseif cp < 0x800 then
        return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
    elseif cp < 0x10000 then
        return string.char(0xE0 + math.floor(cp / 0x1000),
            0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
    else
        return string.char(0xF0 + math.floor(cp / 0x40000),
            0x80 + math.floor(cp / 0x1000) % 0x40,
            0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
    end
end

local function html_escape(s)
    s = tostring(s or "")
    s = s:gsub("&", "&amp;")
    s = s:gsub("<", "&lt;")
    s = s:gsub(">", "&gt;")
    return s
end

--------------------------------------------------------------------
-- 极简 JSON 解码器（Lua 5.1）
--------------------------------------------------------------------
local function json_decode(text)
    local pos = 1
    local len = #text

    local function skip_ws()
        while pos <= len do
            local b = text:byte(pos)
            if b == 32 or b == 9 or b == 10 or b == 13 then
                pos = pos + 1
            else
                break
            end
        end
    end

    local parse_value

    local function parse_string()
        pos = pos + 1
        local out = {}
        local start = pos
        while true do
            local q = text:find('["\\]', pos)
            if not q then error("字符串未闭合") end
            if q > start then out[#out + 1] = text:sub(start, q - 1) end
            if text:sub(q, q) == '"' then
                pos = q + 1
                break
            end
            local e = text:sub(q + 1, q + 1)
            if e == '"' or e == '\\' or e == '/' then
                out[#out + 1] = e
                pos = q + 2
            elseif e == 'b' then out[#out + 1] = '\b'; pos = q + 2
            elseif e == 'f' then out[#out + 1] = '\f'; pos = q + 2
            elseif e == 'n' then out[#out + 1] = '\n'; pos = q + 2
            elseif e == 'r' then out[#out + 1] = '\r'; pos = q + 2
            elseif e == 't' then out[#out + 1] = '\t'; pos = q + 2
            elseif e == 'u' then
                local cp = tonumber(text:sub(q + 2, q + 5), 16)
                if not cp then error("无效的 Unicode 转义") end
                pos = q + 6
                if cp >= 0xD800 and cp <= 0xDBFF and text:sub(pos, pos + 1) == "\\u" then
                    local low = tonumber(text:sub(pos + 2, pos + 5), 16)
                    if low and low >= 0xDC00 and low <= 0xDFFF then
                        cp = 0x10000 + (cp - 0xD800) * 0x400 + (low - 0xDC00)
                        pos = pos + 6
                    end
                end
                out[#out + 1] = utf8_char(cp)
            else
                out[#out + 1] = e
                pos = q + 2
            end
            start = pos
        end
        return table.concat(out)
    end

    local function parse_number()
        local start = pos
        while pos <= len do
            local b = text:byte(pos)
            if (b >= 48 and b <= 57) or b == 45 or b == 43 or b == 46 or b == 101 or b == 69 then
                pos = pos + 1
            else
                break
            end
        end
        return tonumber(text:sub(start, pos - 1))
    end

    local function parse_array()
        pos = pos + 1
        local arr = {}
        local n = 0
        skip_ws()
        if text:sub(pos, pos) == "]" then
            pos = pos + 1
            return arr
        end
        while true do
            local v = parse_value()
            n = n + 1
            arr[n] = v
            skip_ws()
            local c = text:sub(pos, pos)
            if c == "," then
                pos = pos + 1
            elseif c == "]" then
                pos = pos + 1
                break
            else
                error("数组格式错误")
            end
        end
        return arr
    end

    local function parse_object()
        pos = pos + 1
        local obj = {}
        skip_ws()
        if text:sub(pos, pos) == "}" then
            pos = pos + 1
            return obj
        end
        while true do
            skip_ws()
            if text:sub(pos, pos) ~= '"' then error("对象的键必须是字符串") end
            local k = parse_string()
            skip_ws()
            if text:sub(pos, pos) ~= ":" then error("缺少冒号") end
            pos = pos + 1
            obj[k] = parse_value()
            skip_ws()
            local c = text:sub(pos, pos)
            if c == "," then
                pos = pos + 1
            elseif c == "}" then
                pos = pos + 1
                break
            else
                error("对象格式错误")
            end
        end
        return obj
    end

    parse_value = function()
        skip_ws()
        local c = text:sub(pos, pos)
        if c == '"' then
            return parse_string()
        elseif c == "{" then
            return parse_object()
        elseif c == "[" then
            return parse_array()
        elseif c == "t" then
            pos = pos + 4
            return true
        elseif c == "f" then
            pos = pos + 5
            return false
        elseif c == "n" then
            pos = pos + 4
            return nil
        elseif c == "-" or (c >= "0" and c <= "9") then
            return parse_number()
        else
            error("无法识别的字符: " .. tostring(c))
        end
    end

    return parse_value()
end

--------------------------------------------------------------------
-- 网络请求
--------------------------------------------------------------------
local function http_get(url)
    local stream, err = vlc.stream(url)
    if not stream then
        return nil, err or "无法建立网络连接"
    end
    local chunks = {}
    local total = 0
    while true do
        local chunk = stream:read(8192)
        if not chunk or chunk == "" or chunk == 0 then break end
        chunks[#chunks + 1] = chunk
        total = total + #chunk
        if total > 2 * 1024 * 1024 then break end
    end
    return table.concat(chunks)
end

local function api_search(keyword, limit)
    local url = string.format(SEARCH_URL,
        vlc.strings.encode_uri_component(keyword), limit or 5)
    local body = http_get(url)
    if not body then return nil end
    local ok, data = pcall(json_decode, body)
    if not ok or type(data) ~= "table" or not data.result then return nil end
    local songs = data.result.songs or {}
    local out = {}
    for _, s in ipairs(songs) do
        local artists = {}
        for _, a in ipairs(s.artists or {}) do
            artists[#artists + 1] = a.name or ""
        end
        out[#out + 1] = {
            id = s.id,
            name = s.name or "",
            artist = table.concat(artists, "/"),
        }
    end
    return out
end

local function api_lyric(song_id)
    local body = http_get(string.format(LYRIC_URL, tostring(song_id)))
    if not body then return nil end
    local ok, data = pcall(json_decode, body)
    if not ok or type(data) ~= "table" then return nil end
    local lyric = data.lrc and data.lrc.lyric or ""
    if lyric == "" then return nil end
    return lyric
end

--------------------------------------------------------------------
-- 歌词获取
--------------------------------------------------------------------
local function get_image_meta(metas, key)
    if type(metas) ~= "table" then return nil end
    local v = metas[key]
    if (v == nil or v == "") and metas[string.upper(key)] then
        v = metas[string.upper(key)]
    end
    if (v == nil or v == "") and metas[key:sub(1, 1):upper() .. key:sub(2)] then
        v = metas[key:sub(1, 1):upper() .. key:sub(2)]
    end
    if v == "" then return nil end
    return v
end

local function current_song()
    local item = vlc.input.item()
    if not item then return nil end
    local metas = {}
    local ok, m = pcall(function() return item:metas() end)
    if ok and type(m) == "table" then metas = m end
    local title = trim(get_image_meta(metas, "title") or item:name() or "")
    if title == "" then return nil end
    local artist = trim(get_image_meta(metas, "artist") or "")
    local album = trim(get_image_meta(metas, "album") or "")
    -- 若元数据里 title 自带 “歌名 - 歌手” 而 artist 为空，拆出歌手方便跨源精准匹配歌词
    if artist == "" then
        local t1, a1 = title:match("^(.-)%s+%-%s+(.+)$")
        if t1 and a1 and trim(t1) ~= "" and trim(a1) ~= "" then
            title = trim(t1)
            artist = trim(a1)
        end
    end
    -- 去掉本地文件标题常见的 .mp3/.flac 等后缀干扰
    if title:lower():match("%.mp3$") or title:lower():match("%.flac$") or title:lower():match("%.m4a$") then
        title = title:gsub("%.[^%.]+$", "")
    end
    local dur_sec = 0
    pcall(function()
        local ok_d, d = pcall(function() return vlc.var.get(vlc.object.input(), "length") end)
        if ok_d and type(d) == "number" and d > 0 then dur_sec = math.floor(d / 1000000) end
    end)
    local uri = ""
    pcall(function() uri = item:uri() or "" end)
    return { title = title, artist = artist, album = album, uri = uri, duration_sec = dur_sec }
end

local function is_valid_utf8(s)
    local i, n = 1, #s
    while i <= n do
        local b = s:byte(i)
        if b < 0x80 then
            i = i + 1
        elseif b >= 0xC2 and b <= 0xDF then
            local b2 = s:byte(i + 1)
            if not b2 or b2 < 0x80 or b2 > 0xBF then return false end
            i = i + 2
        elseif b >= 0xE0 and b <= 0xEF then
            local b2, b3 = s:byte(i + 1), s:byte(i + 2)
            if not b2 or not b3 then return false end
            if b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF then return false end
            i = i + 3
        elseif b >= 0xF0 and b <= 0xF4 then
            local b2, b3, b4 = s:byte(i + 1), s:byte(i + 2), s:byte(i + 3)
            if not b2 or not b3 or not b4 then return false end
            if b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF or b4 < 0x80 or b4 > 0xBF then return false end
            i = i + 4
        else
            return false
        end
    end
    return true
end

local function to_utf8(data)
    if not data or is_valid_utf8(data) then return data end
    local ok, converted = pcall(function()
        return vlc.strings.from_charset("GB18030", data)
    end)
    if ok and converted and converted ~= "" then return converted end
    return data
end

local function read_file(path)
    local f
    if vlc.io and vlc.io.open then
        f = vlc.io.open(path, "rb")
    else
        f = io.open(path, "rb")
    end
    if not f then return nil end
    local data = f:read("*a") or ""
    f:close()
    return data
end

local function read_local_lrc(uri)
    if not uri or uri == "" then return nil end
    local path
    if uri:sub(1, 8) == "file:///" then
        path = vlc.strings.decode_uri(uri:sub(9))
    elseif uri:sub(1, 7) == "file://" then
        path = vlc.strings.decode_uri(uri:sub(8))
    else
        return nil
    end
    local lrc_path = path:gsub("%.[^%./\\]+$", ".lrc")
    if lrc_path == path then lrc_path = path .. ".lrc" end
    local data = read_file(lrc_path)
    if not data or data == "" then return nil end
    data = data:gsub("^\239\187\191", "") -- 去掉 UTF-8 BOM
    data = to_utf8(data)
    return data
end

--------------------------------------------------------------------
-- LRC 解析
--------------------------------------------------------------------
-- 解析带时间轴的 LRC，返回按时间排序的 { t=秒, text=歌词 } 列表
local function parse_lrc_entries(text)
    text = text:gsub("\r\n", "\n"):gsub("\r", "\n")
    local entries = {}
    local seq = 0
    for raw in (text .. "\n"):gmatch("(.-)\n") do
        local line = trim(raw)
        if line ~= "" then
            local times = {}
            local rest = line
            while true do
                local mm, ss, frac, tail = rest:match("^%[(%d+):(%d+)([%:%d]*)%](.*)$") and rest:match("^%[(%d+):(%d+)([%.:%d]*)%](.*)$")
                if not mm then break end
                local t = tonumber(mm) * 60 + tonumber(ss)
                if frac and frac ~= "" then
                    local digits = frac:match("([%d]+)$")
                    if digits then
                        local n = tonumber(digits)
                        local d = #digits
                        if d == 1 then t = t + n / 10
                        elseif d == 2 then t = t + n / 100
                        elseif d == 3 then t = t + n / 1000
                        else t = t + n / (10 ^ d) end
                    end
                end
                times[#times + 1] = t
                rest = tail
            end
            if #times > 0 then
                local lyric = trim(rest)
                if lyric ~= "" then
                    for _, t in ipairs(times) do
                        seq = seq + 1
                        entries[#entries + 1] = { t = t, text = lyric, seq = seq }
                    end
                end
            end
        end
    end
    table.sort(entries, function(a, b)
        if a.t == b.t then return a.seq < b.seq end
        return a.t < b.t
    end)
    return entries
end

-- 解析不带时间轴的纯文本歌词（用于无法逐句滚动的歌词）
local function parse_plain_lines(text)
    text = text:gsub("\r\n", "\n"):gsub("\r", "\n")
    local out = {}
    for raw in (text .. "\n"):gmatch("(.-)\n") do
        local line = trim(raw)
        if line ~= "" then
            while line:match("^%[%d+:%d+[%.:%d]*%]") do
                line = trim(line:gsub("^%[%d+:%d+[%.:%d]*%]", "", 1))
            end
            if line ~= "" and line:sub(1, 1) ~= "[" then
                out[#out + 1] = line
            end
        end
    end
    return out
end

local function pick_best_song(songs, title, artist)
    local nt, na = norm(title), norm(artist)
    for _, s in ipairs(songs) do
        local sn, sa = norm(s.name), norm(s.artist)
        if sn == nt and (na == "" or sa:find(na, 1, true) or na:find(sa, 1, true)) then
            return s
        end
    end
    for _, s in ipairs(songs) do
        local sn = norm(s.name)
        if sn == nt or (nt ~= "" and (sn:find(nt, 1, true) or nt:find(sn, 1, true))) then
            return s
        end
    end
    for _, s in ipairs(songs) do
        if na ~= "" and norm(s.artist):find(na, 1, true) then return s end
    end
    return songs[1]
end

--------------------------------------------------------------------
-- VLC 扩展界面
--------------------------------------------------------------------
local dlg
local header_label
local source_label
local lyric_html
local page_label
local prev_btn
local next_btn

local lines = {}         -- 静态模式：纯文本歌词行
local timed_lines = {}   -- 逐句模式：{ t=秒, text=歌词 }
local sync_mode = false  -- true=逐句滚动，false=分页静态
local page = 1
local page_count = 1
local loaded_key = nil
local current_idx = -1   -- 逐句模式当前句下标（0 表示第一句之前的前奏）

local function render_page()
    if not lyric_html then return end
    local first = (page - 1) * PAGE_SIZE + 1
    local last = math.min(page * PAGE_SIZE, #lines)
    local buf = {}
    for i = first, last do
        buf[#buf + 1] = html_escape(lines[i])
    end
    lyric_html:set_text(table.concat(buf, "<br>"))
    if page_label then
        page_label:set_text(string.format("第 %d / %d 页（共 %d 行）", page, page_count, #lines))
    end
    if dlg then dlg:update() end
end

-- 读取当前播放时间（秒）
local function current_time_seconds()
    local input = vlc.object.input()
    if not input then return nil end
    local ok, t = pcall(function() return vlc.var.get(input, "time") end)
    if not ok or type(t) ~= "number" then return nil end
    if t < 0 then return nil end
    -- VLC 3.x 的 input "time" 变量单位是微秒
    return t / 1000000
end

-- 二分查找：当前时间对应的歌词句下标（0 表示还在第一句之前）
local function find_entry_index(t)
    if #timed_lines == 0 then return 0 end
    if t < timed_lines[1].t then return 0 end
    local lo, hi = 1, #timed_lines
    while lo < hi do
        local mid = math.floor((lo + hi + 1) / 2)
        if timed_lines[mid].t <= t then
            lo = mid
        else
            hi = mid - 1
        end
    end
    return lo
end

-- 渲染逐句滚动窗口：当前句高亮居中，上下各保留几行
local function render_synced(idx)
    if not lyric_html or #timed_lines == 0 then return end
    local anchor = idx
    if anchor < 1 then anchor = 1 end
    local first = anchor - WIN_BEFORE
    local last = anchor + WIN_AFTER
    if first < 1 then
        last = last + (1 - first)
        first = 1
    end
    if last > #timed_lines then
        first = first - (last - #timed_lines)
        last = #timed_lines
    end
    if first < 1 then first = 1 end

    local buf = {}
    buf[#buf + 1] = "<div align=\"center\">"
    for i = first, last do
        local txt = html_escape(timed_lines[i].text)
        if i == idx then
            buf[#buf + 1] = "<span style=\"font-size:14pt; font-weight:bold; color:#e65100;\">" .. txt .. "</span>"
        else
            buf[#buf + 1] = "<span style=\"font-size:10pt; color:#808080;\">" .. txt .. "</span>"
        end
        if i < last then buf[#buf + 1] = "<br>" end
    end
    buf[#buf + 1] = "</div>"
    lyric_html:set_text(table.concat(buf))
    if page_label then
        if idx >= 1 then
            page_label:set_text(string.format("逐句滚动 · 第 %d / %d 句", idx, #timed_lines))
        else
            page_label:set_text(string.format("逐句滚动 · 前奏（共 %d 句）", #timed_lines))
        end
    end
    if dlg then dlg:update() end
end

local function update_sync(force)
    if not dlg or not sync_mode or #timed_lines == 0 then return end
    local t = current_time_seconds()
    if not t then
        if force or current_idx < 1 then
            if current_idx < 1 then current_idx = 1 end
            render_synced(current_idx)
        end
        return
    end
    local idx = find_entry_index(t)
    if force or idx ~= current_idx then
        current_idx = idx
        render_synced(idx)
    end
end

-- VLC 3 的 Lua 扩展没有定时器，也没有 var 回调；
-- 由同套的 netease_ticker.lua（Lua 接口脚本）每 0.25 秒改一次当前媒体元数据，
-- 触发这里的 meta_changed 回调；本函数只负责按当前播放时间刷新逐句高亮。
-- 心跳文件用来告诉定时器“歌词窗口还开着”，避免没开歌词时白白触发。
function meta_changed()
    if not dlg then return end
    if sync_mode and #timed_lines > 0 then
        update_sync(false)
    end
    heartbeat()
end

local function update_mode_labels()
    if not prev_btn or not next_btn then return end
    if sync_mode then
        prev_btn:set_text("上一句")
        next_btn:set_text("下一句")
    else
        prev_btn:set_text("上一页")
        next_btn:set_text("下一页")
    end
end

local function set_lyric_text(text)
    timed_lines = parse_lrc_entries(text)
    if #timed_lines > 0 then
        sync_mode = true
        lines = {}
        return true
    end
    sync_mode = false
    lines = parse_plain_lines(text)
    return #lines > 0
end

local function load_current(force)
    if not dlg then return end
    local song = current_song()
    if not song then
        lines = {}
        timed_lines = {}
        sync_mode = false
        loaded_key = nil
        header_label:set_text("当前没有正在播放的歌曲")
        source_label:set_text("")
        lyric_html:set_text("请先在 VLC 中播放一首歌，再点“刷新”。")
        page_label:set_text("")
        update_mode_labels()
        if dlg then dlg:update() end
        return
    end
    local display = song.title
    if song.artist ~= "" then display = display .. " - " .. song.artist end
    if not force and loaded_key == display then return end
    loaded_key = display

    lines = {}
    timed_lines = {}
    sync_mode = false
    page = 1
    page_count = 1
    current_idx = -1
    header_label:set_text("正在播放：" .. display)
    source_label:set_text("")
    lyric_html:set_text("正在获取歌词…")
    page_label:set_text("")
    if dlg then dlg:update() end

    local ok_lyric = false
    local lrc_text, src_desc = nil, nil
    if lib and lib.get_lyric_multi then
        local conf = lib.load_conf()
        local ok_call, l1, s1 = pcall(lib.get_lyric_multi, {
            title = song.title, artist = song.artist, uri = song.uri, duration_sec = song.duration_sec,
        }, conf)
        if ok_call then
            lrc_text, src_desc = l1, s1
        end
    end
    if lrc_text and #trim(lrc_text) > 0 then
        ok_lyric = set_lyric_text(lrc_text)
        if ok_lyric then
            source_label:set_text("歌词来源：" .. tostring(src_desc or "多源匹配"))
        end
    end

    if not ok_lyric then
        lyric_html:set_text("没有找到这首歌的歌词。\n已尝试本地 LRC、网易云、QQ 音乐、酷狗、酷我（以“来源管理”里启用的顺序为准）。\n可以把同名的 .lrc 文件放到歌曲所在文件夹，再点“刷新”。")
        page_label:set_text("")
        update_mode_labels()
        if dlg then dlg:update() end
        heartbeat()
        return
    end

    update_mode_labels()
    if sync_mode then
        update_sync(true)
    else
        page_count = math.ceil(#lines / PAGE_SIZE)
        render_page()
    end
    heartbeat()
end

local function seek_to_line(i)
    if not sync_mode or #timed_lines == 0 then return end
    if i < 1 then i = 1 end
    if i > #timed_lines then i = #timed_lines end
    local input = vlc.object.input()
    if not input then return end
    local target = math.floor(timed_lines[i].t * 1000000)
    pcall(function() vlc.var.set(input, "time", target) end)
    current_idx = i
    render_synced(i)
end

function descriptor()
    return {
        title = "多源歌词（逐句滚动）",
        version = "2.0",
        author = "Doubao",
        shortdesc = "显示当前歌曲歌词（逐句滚动/多源匹配）",
        description = "显示当前播放歌曲的歌词。自动跨源匹配本地 LRC、网易云音乐、QQ 音乐、酷狗、酷我；带时间轴的歌词自动逐句滚动高亮，支持上一句/下一句跳转。",
        capabilities = { "input-listener", "meta-listener" }
    }
end

function activate()
    lines = {}
    timed_lines = {}
    sync_mode = false
    page = 1
    page_count = 1
    current_idx = -1
    loaded_key = nil
    dlg = vlc.dialog("多源歌词（逐句滚动）")
    header_label = dlg:add_label("正在获取当前播放歌曲…", 1, 1, 6, 1)
    source_label = dlg:add_label("", 1, 2, 6, 1)
    lyric_html = dlg:add_html("", 1, 3, 6, 8)
    page_label = dlg:add_label("", 1, 11, 6, 1)
    prev_btn = dlg:add_button("上一页", wrap_btn("click_prev", click_prev), 1, 12, 1, 1)
    next_btn = dlg:add_button("下一页", wrap_btn("click_next", click_next), 2, 12, 1, 1)
    dlg:add_button("刷新", wrap_btn("click_reload", click_reload), 3, 12, 1, 1)
    dlg:add_button("关闭", wrap_btn("click_close", click_close), 4, 12, 1, 1)
    dlg:show()
    heartbeat()
    load_current(true)
end

function click_prev()
    if sync_mode then
        local i = current_idx
        if i <= 1 then i = 1 else i = i - 1 end
        seek_to_line(i)
    elseif page > 1 then
        page = page - 1
        render_page()
    end
end

function click_next()
    if sync_mode then
        local i = current_idx
        if i < 1 then i = 1 else i = i + 1 end
        seek_to_line(i)
    elseif page < page_count then
        page = page + 1
        render_page()
    end
end

function click_reload()
    loaded_key = nil
    load_current(true)
end

function click_close()
    heartbeat_stop()
    if dlg then
        local d = dlg
        dlg = nil
        pcall(d.delete, d)
    end
    vlc.deactivate()
end

function input_changed()
    if dlg then
        load_current(false)
    end
end

function close()
    heartbeat_stop()
    dlg = nil
    header_label = nil
    source_label = nil
    lyric_html = nil
    page_label = nil
    prev_btn = nil
    next_btn = nil
    vlc.deactivate()
end

function deactivate()
    heartbeat_stop()
    if dlg then
        local d = dlg
        dlg = nil
        pcall(d.delete, d)
    end
    header_label = nil
    source_label = nil
    lyric_html = nil
    page_label = nil
    prev_btn = nil
    next_btn = nil
end