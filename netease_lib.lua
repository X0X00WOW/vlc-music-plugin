--[[
    VLC 音乐插件公共核心库 (netease_lib.lua)
    安装位置：%APPDATA%\vlc\lua\modules\netease_lib.lua
    作用：为多来源搜索插件、多源歌词插件、音乐来源管理插件提供统一的
          JSON 编解码、网络请求、多平台接口、本地目录扫描、自定义接口解析与配置读写。
    说明：本文件放在 lua/modules 目录，不会被 VLC 当作独立扩展扫描显示；
          由扩展在运行阶段通过 require("netease_lib") 加载。
]]

local M = {}

local OUTER_URL  = "https://music.163.com/song/media/outer/url?id=%s.mp3"
local NE_SEARCH  = "https://music.163.com/api/search/get/web?csrf_token=&s=%s&type=1&offset=0&total=true&limit=%d"
local NE_LYRIC   = "https://music.163.com/api/song/lyric?id=%s&lv=1&kv=1&tv=-1"
local KW_SEARCH  = "https://search.kuwo.cn/r.s?all=%s&ft=music&itemset=web_2013&client=kt&pn=0&rn=30&rformat=json&encoding=utf8"
local KW_PLAY    = "https://antiserver.kuwo.cn/anti.s?useless=/resource/&format=mp3&rid=MUSIC_%s&response=url&type=convert_url&br=128kmp3"
local KW_LYRIC   = "https://m.kuwo.cn/newh5/singles/songinfoandlrc?musicId=%s"
local QQ_SEARCH  = "https://c.y.qq.com/soso/fcgi-bin/client_search_cp?w=%s&p=1&n=%d&format=json"
local KG_LRC_SCH = "https://lyrics.kugou.com/search?ver=1&man=yes&client=pc&keyword=%s"
local KG_LRC_DL  = "https://lyrics.kugou.com/download?ver=1&client=pc&id=%s&accesskey=%s&fmt=lrc&charset=utf8"

local AUDIO_EXTS = { mp3=true, flac=true, m4a=true, wav=true, ogg=true, wma=true, ape=true, aac=true, opus=true }

--------------------------------------------------------------------
-- 基础工具
--------------------------------------------------------------------
function M.trim(s)
    local t = tostring(s or ""):gsub("\239\187\191", ""):gsub("\226\128\139", "")
    return (t:gsub("^%s+", ""):gsub("%s+$", ""))
end

function M.norm(s)
    return (M.trim(s):lower():gsub("%s+", ""))
end

function M.utf8_char(cp)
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

function M.html_escape(s)
    s = tostring(s or "")
    s = s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")
    return s
end

function M.encode_uri(s)
    return vlc.strings.encode_uri_component(tostring(s or ""))
end

-- 将播放项立即加入并切换播放（playlist.add 在停止态会立即播，但在播放中只会追加到队列后；故播放中先 stop 再 add）
function M.play_now(item)
    if type(item) ~= "table" or not item.path or item.path == "" then return false end
    local st = nil
    pcall(function() st = vlc.playlist.status() end)
    if st == "playing" or st == "paused" then
        pcall(function() vlc.playlist.stop() end)
    end
    local ok, n = pcall(function() return vlc.playlist.add({ item }) end)
    pcall(function() st = vlc.playlist.status() end)
    if st == "stopped" or st == "stopping" or st == nil then
        pcall(function() vlc.playlist.play() end)
    end
    return ok and (tonumber(n) or 0) > 0
end

-- 只把播放项加入列表、不打断当前播放
function M.enqueue_item(item)
    if type(item) ~= "table" or not item.path or item.path == "" then return false end
    local ok, n = pcall(function() return vlc.playlist.enqueue({ item }) end)
    return ok and (tonumber(n) or 0) > 0
end

-- 去掉 <em> 高亮标签、&nbsp; 等 HTML 残留
function M.clean_html_text(s)
    s = tostring(s or "")
    s = s:gsub("&nbsp;", " ")
    s = s:gsub("&amp;", "&")
    s = s:gsub("&lt;", "<"):gsub("&gt;", ">")
    s = s:gsub("<em>", ""):gsub("</em>", "")
    s = s:gsub("<[^>]+>", "")
    return M.trim(s)
end

function M.fmt_duration(sec)
    sec = math.floor(tonumber(sec) or 0)
    if sec <= 0 then return "--:--" end
    return string.format("%02d:%02d", math.floor(sec / 60), math.floor(sec % 60))
end

function M.is_audio_path(path_or_uri)
    local p = tostring(path_or_uri or ""):gsub("[?#].*$", ""):lower()
    local ext = p:match("%.([%a%d]+)$")
    return ext ~= nil and AUDIO_EXTS[ext] == true
end

--------------------------------------------------------------------
-- JSON 解码器（标准 JSON，Lua 5.1）
--------------------------------------------------------------------
function M.json_decode(text)
    text = tostring(text or "")
    text = text:gsub("^\239\187\191", "") -- 去 BOM
    local pos = 1
    local len = #text

    local function skip_ws()
        while pos <= len do
            local b = text:byte(pos)
            if b == 32 or b == 9 or b == 10 or b == 13 then pos = pos + 1 else break end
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
                out[#out + 1] = e; pos = q + 2
            elseif e == 'b' then out[#out + 1] = '\b'; pos = q + 2
            elseif e == 'f' then out[#out + 1] = '\f'; pos = q + 2
            elseif e == 'n' then out[#out + 1] = '\n'; pos = q + 2
            elseif e == 'r' then out[#out + 1] = '\r'; pos = q + 2
            elseif e == 't' then out[#out + 1] = '\t'; pos = q + 2
            elseif e == 'u' then
                local cp = tonumber(text:sub(q + 2, q + 5), 16)
                if not cp then error("无效 Unicode 转义") end
                pos = q + 6
                if cp >= 0xD800 and cp <= 0xDBFF and text:sub(pos, pos + 1) == "\\u" then
                    local low = tonumber(text:sub(pos + 2, pos + 5), 16)
                    if low and low >= 0xDC00 and low <= 0xDFFF then
                        cp = 0x10000 + (cp - 0xD800) * 0x400 + (low - 0xDC00)
                        pos = pos + 6
                    end
                end
                out[#out + 1] = M.utf8_char(cp)
            else
                out[#out + 1] = e; pos = q + 2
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
            else break end
        end
        local n = tonumber(text:sub(start, pos - 1))
        if not n then error("无效数字") end
        return n
    end

    local function parse_array()
        pos = pos + 1
        local arr = {}
        skip_ws()
        if text:sub(pos, pos) == "]" then pos = pos + 1; return arr end
        while true do
            arr[#arr + 1] = parse_value()
            skip_ws()
            local c = text:sub(pos, pos)
            if c == "," then pos = pos + 1
            elseif c == "]" then pos = pos + 1; return arr
            else error("数组格式错误") end
        end
    end

    local function parse_object()
        pos = pos + 1
        local obj = {}
        skip_ws()
        if text:sub(pos, pos) == "}" then pos = pos + 1; return obj end
        while true do
            skip_ws()
            if text:sub(pos, pos) ~= '"' then error("对象键必须是字符串") end
            local k = parse_string()
            skip_ws()
            if text:sub(pos, pos) ~= ":" then error("缺少冒号") end
            pos = pos + 1
            obj[k] = parse_value()
            skip_ws()
            local c = text:sub(pos, pos)
            if c == "," then pos = pos + 1
            elseif c == "}" then pos = pos + 1; return obj
            else error("对象格式错误") end
        end
    end

    parse_value = function()
        skip_ws()
        local c = text:sub(pos, pos)
        if c == '"' then return parse_string()
        elseif c == "{" then return parse_object()
        elseif c == "[" then return parse_array()
        elseif c == "t" then pos = pos + 4; return true
        elseif c == "f" then pos = pos + 5; return false
        elseif c == "n" then pos = pos + 4; return nil
        elseif c == "-" or (c >= "0" and c <= "9") then return parse_number()
        else error("无法识别的 JSON 字符: " .. tostring(c)) end
    end

    return parse_value()
end

local function json_escape_str(s)
    s = tostring(s)
    s = s:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\b", "\\b"):gsub("\f", "\\f")
    s = s:gsub("\n", "\\n"):gsub("\r", "\\r"):gsub("\t", "\\t")
    s = s:gsub("[%z\1-\31]", function(c)
        return string.format("\\u%04x", c:byte())
    end)
    return '"' .. s .. '"'
end

local function is_pure_array(t)
    local n = 0
    for k, _ in pairs(t) do
        if type(k) ~= "number" or k <= 0 or math.floor(k) ~= k then return false end
        if k > n then n = k end
    end
    return n == #t and n > 0
end

local encode_value
local function encode_table(t)
    if is_pure_array(t) then
        local parts = {}
        for i = 1, #t do parts[#parts + 1] = encode_value(t[i]) end
        return "[" .. table.concat(parts, ",") .. "]"
    else
        local parts = {}
        for k, v in pairs(t) do
            if type(k) == "string" and v ~= nil then
                parts[#parts + 1] = json_escape_str(k) .. ":" .. encode_value(v)
            end
        end
        return "{" .. table.concat(parts, ",") .. "}"
    end
end

encode_value = function(v)
    local tv = type(v)
    if v == nil then return "null"
    elseif tv == "boolean" then return v and "true" or "false"
    elseif tv == "number" then
        if v ~= v or v == math.huge or v == -math.huge then return "0" end
        if math.floor(v) == v and math.abs(v) < 1e15 then
            return string.format("%.0f", math.floor(v))
        end
        return string.format("%.4f", v)
    elseif tv == "string" then return json_escape_str(v)
    elseif tv == "table" then return encode_table(v)
    else return json_escape_str(tostring(v)) end
end

function M.json_encode(v)
    return encode_value(v)
end

--------------------------------------------------------------------
-- Base64 解码（纯 Lua 5.1，无位运算依赖）
--------------------------------------------------------------------
local B64_CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local B64_MAP = {}
for i = 1, #B64_CHARS do
    B64_MAP[B64_CHARS:sub(i, i)] = i - 1
end

function M.b64_decode(s)
    s = tostring(s or ""):gsub("[^A-Za-z0-9+/=]", ""):gsub("=", "")
    local out = {}
    local n = #s
    local i = 1
    while i <= n do
        local a = B64_MAP[s:sub(i, i)] or 0
        local b = B64_MAP[s:sub(i + 1, i + 1)]
        local c = B64_MAP[s:sub(i + 2, i + 2)]
        local d = B64_MAP[s:sub(i + 3, i + 3)]
        local k = 4
        if i + 3 > n then k = n - i + 1 end
        if k >= 2 and b then
            out[#out + 1] = string.char((a * 4 + math.floor(b / 16)) % 256)
        end
        if k >= 3 and c then
            out[#out + 1] = string.char(((b % 16) * 16 + math.floor(c / 4)) % 256)
        end
        if k >= 4 and d then
            out[#out + 1] = string.char(((c % 4) * 64 + d) % 256)
        end
        i = i + 4
    end
    local res = table.concat(out):gsub("^\239\187\191", "")
    return res
end

--------------------------------------------------------------------
-- 网络与文件读写
--------------------------------------------------------------------
local function brief_cpu_wait(sec)
    local t0 = os.clock()
    while (os.clock() - t0) < sec do end
end

-- 注意：VLC 的 stream:read(size) 要求 size 严格小于流剩余大小，否则返回 nil；
-- 对短文本响应（如 112 字节的 URL）直接 read 会读到空。因此文本接口统一用 readline 逐行拼接。
-- 通道 A：vlc.stream + readline（适合 HTTPS 接口；不受 read(size) 大小限制）
function M.http_get_stream(url, max_bytes)
    if type(url) ~= "string" or url == "" then return nil, "URL 为空" end
    local ok_open, stream, err = pcall(vlc.stream, url)
    if not ok_open or not stream then
        return nil, "无法连接接口" .. (err and (": " .. tostring(err)) or "")
    end
    max_bytes = max_bytes or (4 * 1024 * 1024)
    local chunks = {}
    local total = 0
    local empty_tries = 0
    while total < max_bytes do
        local ok_r, line = pcall(function() return stream:readline() end)
        if ok_r and type(line) == "string" and #line > 0 then
            chunks[#chunks + 1] = line
            total = total + #line + 1
            empty_tries = 0
        else
            empty_tries = empty_tries + 1
            if empty_tries >= 2 then break end
        end
    end
    if total == 0 then return nil, "接口返回为空" end
    return table.concat(chunks, "\n")
end

local function split_http_url(url)
    local proto, hostport, rest = tostring(url or ""):match("^(%a+)://([^/]+)(.*)$")
    if not proto or not hostport then return nil end
    proto = proto:lower()
    if rest == "" then rest = "/" end
    local default_port = (proto == "https") and 443 or 80
    local host, port = hostport, default_port
    local h, p = hostport:match("^(.-):(%d+)$")
    if h then host, port = h, tonumber(p) end
    return proto, host, port, rest, hostport
end

-- 通道 B：基于 vlc.net 的 HTTP/1.0 原始 TCP 请求（与 VLSub 同源方案）
-- 避免 vlc.stream 把 text/html 当网页流处理导致 read/getsize 失败的问题；支持 301/302 重定向与自动降级 HTTPS 流读取。
local function tcp_http_get(url, max_bytes, hop)
    hop = hop or 0
    max_bytes = max_bytes or (4 * 1024 * 1024)
    local proto, host, port, path = split_http_url(url)
    if proto ~= "http" then return nil, "TCP直连仅支持HTTP协议" end
    if not (vlc.net and vlc.net.connect_tcp and vlc.net.send and vlc.net.recv) then
        return nil, "当前环境不支持 vlc.net"
    end
    local ok_c, fd = pcall(vlc.net.connect_tcp, host, port)
    if not ok_c or type(fd) ~= "number" or fd < 0 then
        return nil, "TCP连接失败: " .. tostring(host) .. ":" .. tostring(port)
    end
    local function close_fd() pcall(vlc.net.close, fd) end

    local req = table.concat({
        "GET ", path, " HTTP/1.0\r\n",
        "Host: ", host, "\r\n",
        "User-Agent: VLC/3.0.24 LibVLC/3.0.24\r\n",
        "Accept: */*\r\n",
        "Connection: close\r\n\r\n",
    })
    local sent_total = 0
    local send_t0 = os.clock()
    while sent_total < #req do
        local ok_s, n = pcall(vlc.net.send, fd, req:sub(sent_total + 1), #req - sent_total)
        if not ok_s or type(n) ~= "number" or n <= 0 then
            close_fd()
            return nil, "发送HTTP请求失败"
        end
        sent_total = sent_total + n
        if os.clock() - send_t0 > 6 then close_fd(); return nil, "发送请求超时" end
    end

    local pollfds = { [fd] = (vlc.net.POLLIN or 1) }
    local raw = {}
    local raw_len = 0
    local header_end = nil
    local content_length = nil
    local idle_rounds = 0
    local t_start = os.clock()

    while (raw_len - (header_end or 0)) < max_bytes do
        if (os.clock() - t_start) > 10 then break end -- 总超时 10 秒保护
        local okp, pr = true, nil
        if vlc.net.poll then
            okp, pr = pcall(vlc.net.poll, pollfds, 400)
        end
        -- 若 poll 不可用则直接 recv（阻塞至收到数据或连接关闭）
        if not vlc.net.poll or (okp and type(pr) == "number" and pr > 0) then
            local ok_r, chunk = pcall(vlc.net.recv, fd, 16384)
            if ok_r and type(chunk) == "string" and #chunk > 0 then
                raw[#raw + 1] = chunk
                raw_len = raw_len + #chunk
                idle_rounds = 0
                if not header_end then
                    local all = table.concat(raw)
                    local he = all:find("\r\n\r\n", 1, true) or all:find("\n\n", 1, true)
                    if he then
                        local sep_len = all:sub(he, he + 3) == "\r\n\r\n" and 4 or 2
                        header_end = he + sep_len - 1 -- 指向正文起始位置的前一个索引（即 \n 位置）
                        local hstr = all:sub(1, he - 1)
                        for k, v in hstr:gmatch("\n([^:\r\n]+):([^\r\n]*)") do
                            if k:lower() == "content-length" then
                                content_length = tonumber(M.trim(v))
                            end
                        end
                        local status_code = tonumber(hstr:match("^HTTP/%d%.%d (%d+)") or "0") or 0
                        if status_code >= 300 and status_code < 400 then
                            local loc = hstr:match("[Ll]ocation:%s*([^\r\n]+)")
                            close_fd()
                            if not loc then return nil, "重定向缺少Location" end
                            loc = M.trim(loc)
                            if hop >= 4 then return nil, "重定向次数过多" end
                            local next_url
                            if loc:sub(1, 4) == "http" then
                                next_url = loc
                            elseif loc:sub(1, 2) == "//" then
                                next_url = proto .. ":" .. loc
                            else
                                local base = url:match("^http://[^/]+") or ("http://" .. host)
                                next_url = base .. (loc:sub(1, 1) == "/" and loc or ("/" .. loc))
                            end
                            if next_url:sub(1, 5) == "https" then
                                return M.http_get_stream(next_url, max_bytes)
                            end
                            return tcp_http_get(next_url, max_bytes, hop + 1)
                        end
                    end
                end
                -- 若已拿到完整 Content-Length 的正文则立即返回（header_end 为分隔符末尾索引，正文从 header_end+1 开始）
                if header_end then
                    local actual_body_len = raw_len - header_end
                    if content_length and actual_body_len >= content_length then
                        close_fd()
                        local all = table.concat(raw)
                        local body = all:sub(header_end + 1, header_end + content_length)
                        if body == "" then return nil, "接口返回正文为空" end
                        return body, nil
                    end
                end
            else
                idle_rounds = idle_rounds + 1
                if idle_rounds >= 2 then break end
            end
        else
            idle_rounds = idle_rounds + 1
            -- 头已读完但无 Content-Length（或服务端直接关流）时，连续超时数次即可结束读取
            local max_idle = header_end and 4 or 10
            if idle_rounds >= max_idle then break end
        end
    end
    close_fd()
    local all = table.concat(raw)
    if not header_end then
        return nil, "未收到完整HTTP响应头"
    end
    local hstr = all:sub(1, header_end)
    local sc = tonumber(hstr:match("^HTTP/%d%.%d (%d+)") or "0") or 0
    if sc ~= 200 and sc ~= 206 then
        return nil, "HTTP状态码异常: " .. tostring(sc)
    end
    local body = all:sub(header_end + 1)
    if content_length and #body > content_length then body = body:sub(1, content_length) end
    if body == "" then return nil, "HTTP响应正文为空" end
    if #body > max_bytes then body = body:sub(1, max_bytes) end
    return body, nil
end

function M.http_get(url, max_bytes)
    if type(url) ~= "string" or url == "" then return nil, "URL 为空" end
    max_bytes = max_bytes or (4 * 1024 * 1024)
    local is_kw_anti = url:find("antiserver%.kuwo%.cn/anti%.s") ~= nil
    if is_kw_anti then
        -- 酷我 anti.s 的 Content-Type 为 text/html，vlc.stream 会误判；其 HTTP 端点原生支持，直接走 TCP 通道最快最稳
        local http_url = "http" .. url:sub(6) -- https:// -> http://（若已是 http:// 会被修正处理）
        if url:sub(1, 7) == "http://" then http_url = url end
        local body, err = tcp_http_get(http_url, max_bytes)
        if body then return body, nil end
        return M.http_get_stream(url, max_bytes)
    end
    if url:sub(1, 7) == "http://" then
        local body = tcp_http_get(url, max_bytes)
        if body then return body, nil end
        return M.http_get_stream(url, max_bytes)
    end
    -- https:// 通用接口：优先流通道，失败后自动降级 http:// TCP 通道
    local body, err = M.http_get_stream(url, max_bytes)
    if body then return body, nil end
    if url:sub(1, 8) == "https://" then
        local b2 = tcp_http_get("http://" .. url:sub(9), max_bytes)
        if b2 then return b2, nil end
    end
    return nil, err or "接口返回为空（可能被限流或网络不可达）"
end

local function open_file(path, mode)
    if vlc.io and vlc.io.open then
        local ok, f = pcall(vlc.io.open, path, mode)
        if ok and f then return f end
    end
    local ok, f = pcall(io.open, path, mode)
    if ok then return f end
    return nil
end

function M.read_file(path)
    local f = open_file(path, "rb")
    if not f then return nil end
    local ok, data = pcall(function() return f:read("*a") end)
    pcall(function() f:close() end)
    if not ok or type(data) ~= "string" then return nil end
    return data
end

function M.write_file(path, content)
    local f = open_file(path, "wb")
    if not f then return false end
    local ok = pcall(function() f:write(content) end)
    pcall(function() f:close() end)
    return ok
end

--------------------------------------------------------------------
-- 路径与配置
--------------------------------------------------------------------
function M.config_dir()
    local dir
    pcall(function() dir = vlc.config.configdir() end)
    if not dir or dir == "" then
        dir = (os.getenv("APPDATA") or os.getenv("TEMP") or ".") .. "\\vlc"
    end
    return dir
end

function M.lua_dir()
    local s = (package.config:sub(1, 1) == "/") and "/" or "\\"
    return M.config_dir() .. s .. "lua"
end

function M.conf_path()
    return M.lua_dir() .. "\\netease_sources.json"
end

function M.now_playing_path()
    return M.lua_dir() .. "\\netease_now_playing.json"
end

function M.default_conf()
    return {
        version = 3,
        play_sources = { "netease", "kuwo" },          -- 参与合并搜索的内置播放源（顺序即优先级）
        lyric_sources = { "netease", "qq", "kugou", "kuwo" }, -- 歌词在线源匹配顺序（本地 LRC 始终最先）
        search_scope = "all",                          -- 搜索页默认范围："all" 或某个来源标识
        local_dirs = {},                               -- 用户添加的本地音乐文件夹
        custom_apis = {},                              -- 自定义接口源列表
        extra_songs = {},                              -- 手动补充的单曲列表
    }
end

local function merge_conf(saved)
    local def = M.default_conf()
    if type(saved) ~= "table" then return def end
    for k, v in pairs(def) do
        if saved[k] == nil then saved[k] = v end
    end
    if type(saved.play_sources) ~= "table" then saved.play_sources = def.play_sources end
    if type(saved.lyric_sources) ~= "table" then saved.lyric_sources = def.lyric_sources end
    if type(saved.local_dirs) ~= "table" then saved.local_dirs = {} end
    if type(saved.custom_apis) ~= "table" then saved.custom_apis = {} end
    if type(saved.extra_songs) ~= "table" then saved.extra_songs = {} end
    return saved
end

function M.load_conf()
    local txt = M.read_file(M.conf_path())
    if not txt or txt == "" then
        local def = M.default_conf()
        M.save_conf(def) -- 首次自动生成一份默认配置，方便用户查看/手动编辑
        return def
    end
    local ok, tbl = pcall(M.json_decode, txt)
    if not ok or type(tbl) ~= "table" then
        return M.default_conf()
    end
    return merge_conf(tbl)
end

function M.save_conf(conf)
    local ok, txt = pcall(M.json_encode, conf)
    if not ok then return false, "配置序列化失败" end
    local ok_w = M.write_file(M.conf_path(), txt)
    if not ok_w then
        -- 目录可能不存在，尝试创建 lua 目录
        pcall(os.execute, 'mkdir "' .. M.lua_dir():gsub("/", "\\") .. '" >nul 2>nul')
        ok_w = M.write_file(M.conf_path(), txt)
    end
    return ok_w, ok_w and nil or "写入配置文件失败"
end

function M.save_now_playing(info)
    pcall(function()
        local payload = {
            uri = info.url or "",
            name = info.name or "",
            title = info.title or "",
            artist = info.artist or "",
            source = info.source or "",
            id = info.id or "",
            saved_at = os.time(),
        }
        M.write_file(M.now_playing_path(), M.json_encode(payload))
    end)
end

function M.load_now_playing()
    local txt = M.read_file(M.now_playing_path())
    if not txt or txt == "" then return nil end
    local ok, t = pcall(M.json_decode, txt)
    if ok and type(t) == "table" then return t end
    return nil
end

--------------------------------------------------------------------
-- 通用 JSON 路径与字段提取（用于自定义接口）
--------------------------------------------------------------------
-- 支持点号路径，如 data.list、result.songs、0.items 等（数字索引按 1-based 理解）
function M.get_by_path(obj, path)
    if obj == nil then return nil end
    path = M.trim(path)
    if path == "" then return obj end
    local cur = obj
    for seg in path:gmatch("[^%.]+") do
        if type(cur) ~= "table" then return nil end
        if cur[seg] ~= nil then
            cur = cur[seg]
        else
            local idx = tonumber(seg)
            if idx and cur[idx] ~= nil then
                cur = cur[idx]
            else
                -- 容错：大小写不敏感匹配键
                local found = nil
                for k, v in pairs(cur) do
                    if type(k) == "string" and k:lower() == seg:lower() then found = v; break end
                end
                if found ~= nil then cur = found else return nil end
            end
        end
    end
    return cur
end

local function field_candidates(kind)
    if kind == "name" then
        return { "name", "songname", "title", "songName", "SongName", "trackName", "musicName", "audioName" }
    elseif kind == "artist" then
        return { "artist", "singer", "ar", "artists", "singerName", "SingerName", "artistName", "author", "singers" }
    elseif kind == "id" then
        return { "id", "songid", "songId", "songID", "rid", "mid", "songmid", "songMid", "hash", "Hash", "musicId", "audio_id" }
    elseif kind == "duration" then
        return { "duration", "dur", "interval", "Duration", "time", "length" }
    elseif kind == "url" then
        return { "url", "play_url", "playUrl", "src", "audioUrl", "mp3", "mp3url", "songUrl", "link" }
    end
    return {}
end

-- 把任意值（字符串/数字/数组/table）转成可显示的字符串；歌手数组自动拼名
function M.value_to_text(v)
    if v == nil then return "" end
    if type(v) == "string" then return M.clean_html_text(v) end
    if type(v) == "number" then return tostring(v) end
    if type(v) == "table" then
        -- 像 { name = "xxx" } 的单个对象
        if v.name or v.title or v.singerName then
            local s = M.clean_html_text(v.name or v.title or v.singerName)
            if s ~= "" then return s end
        end
        -- 数组：拼接各元素的 name/title
        local parts = {}
        for _, item in ipairs(v) do
            if type(item) == "string" then
                parts[#parts + 1] = item
            elseif type(item) == "table" then
                local nm = item.name or item.title or item.artist or item.singerName
                if nm then parts[#parts + 1] = tostring(nm) end
            end
        end
        return M.clean_html_text(table.concat(parts, "/"))
    end
    return ""
end

function M.extract_field(item, custom_key, kind)
    if custom_key and M.trim(custom_key) ~= "" then
        local v = M.get_by_path(item, custom_key)
        local t = M.value_to_text(v)
        if t ~= "" then return t, v end
    end
    for _, k in ipairs(field_candidates(kind)) do
        local v = M.get_by_path(item, k)
        local t = M.value_to_text(v)
        if t ~= "" then return t, v end
    end
    return "", nil
end

-- 自动寻找歌曲数组：优先用户指定 list_path，否则按常见路径探测
function M.find_song_list(data, list_path)
    if type(data) ~= "table" then return nil, "返回 JSON 不是对象或数组" end
    if list_path and M.trim(list_path) ~= "" then
        local v = M.get_by_path(data, list_path)
        if type(v) == "table" then return v end
        return nil, "找不到列表路径“" .. list_path .. "”，请检查路径是否写对（例如 data.list）"
    end
    local candidates = {
        "data.list", "data.lists", "data.songs", "data.data", "data.records", "data.rows",
        "result.songs", "result.list", "result.data",
        "list", "lists", "songs", "items", "rows", "records", "result",
        "data",
    }
    for _, p in ipairs(candidates) do
        local v = M.get_by_path(data, p)
        if type(v) == "table" and type(v[1]) == "table" then
            return v, p
        end
    end
    if type(data[1]) == "table" then return data, "(根数组)" end
    return nil, "未自动找到歌曲列表数组，请手动填写“列表路径”（例如 data.list）"
end

local function norm_duration(v)
    local n = tonumber(v)
    if not n or n < 0 then return 0 end
    if n > 3000 then n = n / 1000 end -- 超过 3000 视为毫秒单位，自动换算为秒
    return math.floor(n)
end

--------------------------------------------------------------------
-- 网易云（搜索 + 外链播放 + 歌词）
--------------------------------------------------------------------
local function ne_search(keyword, limit)
    local body, err = M.http_get(string.format(NE_SEARCH, M.encode_uri(keyword), limit or 20))
    if not body then return nil, err end
    local ok, data = pcall(M.json_decode, body)
    if not ok or type(data) ~= "table" or not data.result then
        return nil, (data and (data.message or data.msg)) or "网易云搜索返回解析失败"
    end
    local out = {}
    for _, s in ipairs(data.result.songs or {}) do
        local artists = {}
        for _, a in ipairs(s.artists or {}) do
            if a.name then artists[#artists + 1] = a.name end
        end
        out[#out + 1] = {
            id = s.id,
            name = s.name or "",
            artist = table.concat(artists, "/"),
            album = (s.album and s.album.name) or (s.al and s.al.name) or "",
            pic = (s.album and s.album.picUrl) or (s.al and s.al.picUrl) or "",
            duration = math.floor((tonumber(s.duration) or 0) / 1000),
            fee = tonumber(s.fee) or 0,
            source = "netease",
            source_label = "网易",
            source_name = "网易云音乐",
            is_vip = (s.fee == 1 or s.fee == 4),
        }
    end
    return out
end

local function ne_lyric_by_id(id)
    local body = M.http_get(string.format(NE_LYRIC, tostring(id)))
    if not body then return nil end
    local ok, data = pcall(M.json_decode, body)
    if not ok or type(data) ~= "table" then return nil end
    local lyric = data.lrc and data.lrc.lyric
    if type(lyric) ~= "string" or M.trim(lyric) == "" then return nil end
    return lyric
end

--------------------------------------------------------------------
-- 酷我（r.s 伪 JSON 搜索 + anti.s 完整播放流 + lrclist 歌词）
--------------------------------------------------------------------
local function clean_kw_text(s)
    s = tostring(s or "")
    s = s:gsub("&nbsp;", " "):gsub("&amp;", "&")
    s = s:gsub("\\+", "\\") -- 多个连续反斜杠归一
    s = s:gsub("\\u(%x%x%x%x)", function(hex)
        local cp = tonumber(hex, 16)
        if cp then return M.utf8_char(cp) end
        return ""
    end)
    return M.trim(s)
end

-- 读取引号包围的字符串（支持 \' \" \\ \n 等转义），返回内容与下一个位置
local function read_quoted(s, pos, n)
    local quote = s:sub(pos, pos)
    local buf = {}
    local p = pos + 1
    while p <= n do
        local c = s:sub(p, p)
        if c == "\\" then
            local nxt = s:sub(p + 1, p + 1)
            if nxt == "n" then buf[#buf + 1] = "\n"
            elseif nxt == "r" then buf[#buf + 1] = "\r"
            elseif nxt == "t" then buf[#buf + 1] = "\t"
            else buf[#buf + 1] = nxt end
            p = p + 2
        elseif c == quote then
            return table.concat(buf), p + 1
        else
            buf[#buf + 1] = c
            p = p + 1
        end
    end
    return table.concat(buf), p
end

local function parse_kv_pairs(block)
    local fields = {}
    local p, bn = 1, #block
    while p <= bn do
        while p <= bn and block:sub(p, p):match("[%s,]") do p = p + 1 end
        if p > bn then break end
        local qch = block:sub(p, p)
        local key, after_key = nil, p
        if qch == "'" or qch == '"' then
            key, after_key = read_quoted(block, p, bn)
        else
            local raw_key = block:sub(p):match("^([%w_%-]+)")
            if raw_key then
                key = raw_key
                after_key = p + #raw_key
            else
                break
            end
        end
        if not key then break end
        local colon = block:find(":", after_key, true)
        if not colon then break end
        local vp = colon + 1
        while vp <= bn and block:sub(vp, vp):match("%s") do vp = vp + 1 end
        if vp > bn then break end
        local vc = block:sub(vp, vp)
        if vc == "'" or vc == '"' then
            local val, after_val = read_quoted(block, vp, bn)
            fields[key] = val
            p = after_val
        else
            local vs = vp
            local depth = 0
            while vp <= bn do
                local c = block:sub(vp, vp)
                if c == "[" or c == "{" then depth = depth + 1
                elseif c == "]" or c == "}" then depth = depth - 1
                elseif c == "," and depth <= 0 then break end
                vp = vp + 1
            end
            fields[key] = M.trim(block:sub(vs, vp - 1))
            p = vp + 1
        end
    end
    return fields
end

-- 解析酷我 r.s 返回的单引号伪 JSON：定位 abslist 数组，提取其中每个歌曲对象 {}
function M.parse_kw_loose(text)
    text = tostring(text or "")
    local objs = {}
    local search_from = 1
    local kw_pos = text:find("abslist", 1, true)
    local arr_start = nil
    if kw_pos then
        local b = text:find("%[", kw_pos)
        arr_start = b or (kw_pos + 1)
        -- 若遇到的是逗号或冒号再往后找 [
        if not text:find("%[", kw_pos) then arr_start = kw_pos + 7 end
    else
        local b = text:find("%[", 1)
        arr_start = b or 1
        search_from = 1
    end

    local n = #text
    local i = arr_start
    local depth = 0
    local in_str = false
    local str_ch = nil
    local start_pos = nil
    local bdepth = 0
    while i <= n do
        local ch = text:sub(i, i)
        if in_str then
            if ch == "\\" then
                i = i + 1
            elseif ch == str_ch then
                in_str = false
            end
        else
            if ch == "'" or ch == '"' then
                in_str = true
                str_ch = ch
            elseif ch == "[" then
                bdepth = bdepth + 1
            elseif ch == "]" then
                bdepth = bdepth - 1
                if bdepth <= 0 and depth == 0 then break end
            elseif ch == "{" then
                if depth == 0 then start_pos = i end
                depth = depth + 1
            elseif ch == "}" then
                if depth > 0 then depth = depth - 1 end
                if depth == 0 and start_pos then
                    local block = text:sub(start_pos + 1, i - 1)
                    local fields = parse_kv_pairs(block)
                    if next(fields) ~= nil then objs[#objs + 1] = fields end
                    start_pos = nil
                end
            end
        end
        i = i + 1
    end
    return objs
end

-- 模板占位符填充：使用函数替换值，避免 URL 百分号编码中的 % 触发 gsub 转义错误
function M.fill_template(tpl, map)
    local out = tostring(tpl or "")
    for k, v in pairs(map or {}) do
        local ph = "{" .. k .. "}"
        local val = tostring(v or "")
        out = out:gsub(ph, function() return val end)
    end
    return out
end

local function split_tokens(keyword)
    local tokens = {}
    local normalized = tostring(keyword or ""):gsub("，", " "):gsub("、", " "):gsub("，", " "):gsub("、", " ")
    for raw_tok in normalized:gmatch("[^%s,/]+") do
        local t = M.trim(raw_tok)
        if t ~= "" then tokens[#tokens + 1] = t end
    end
    if #tokens == 0 and M.trim(keyword) ~= "" then tokens = { M.trim(keyword) } end
    return tokens
end

local function kw_once(search_word)
    local url = string.format(KW_SEARCH, M.encode_uri(search_word))
    local body, err = M.http_get(url, 4 * 1024 * 1024)
    if not body then return nil, err end
    return M.parse_kw_loose(body)
end

local function kw_score_entry(e, tokens)
    local name = clean_kw_text(e.NAME or "")
    local sname = clean_kw_text(e.SONGNAME or ""):gsub("^%s+", "")
    if sname == "" then sname = name end
    local artist = clean_kw_text(e.ARTIST or "")
    local dur = tonumber(e.DURATION) or 0
    local nn, ns, na = M.norm(name), M.norm(sname), M.norm(artist)
    local score = 0
    for idx, tok in ipairs(tokens) do
        local nt = M.norm(tok)
        if nt ~= "" then
            local w = (idx == 1) and 1.0 or 0.8
            if nn == nt then
                score = score + 80 * w
            elseif nn:find(nt, 1, true) then
                score = score + 40 * w
            end
            if na ~= "" and (na:find(nt, 1, true) or nt:find(na, 1, true)) then
                score = score + 55 * w
            end
        end
    end
    -- 时长与版本倾向：完整曲目优先，超短片段/非原唱修饰词适当靠后
    if dur >= 120 then score = score + 20
    elseif dur > 0 and dur < 45 then score = score - 45 end
    local low_sname = sname:lower()
    local has_extra_tag = false
    for _, bad in ipairs({ "片段", "dj", "remix", "伴奏", "cover", "翻唱", "降调", "奥特曼" }) do
        if low_sname:find(bad, 1, true) then has_extra_tag = true; break end
    end
    if has_extra_tag then
        local user_want_tag = false
        local raw_kw = table.concat(tokens, " "):lower()
        for _, tag in ipairs({ "片段", "dj", "remix", "伴奏", "cover", "翻唱", "降调" }) do
            if raw_kw:find(tag, 1, true) then user_want_tag = true; break end
        end
        if not user_want_tag then score = score - 25 end
    end
    -- 纯器乐/钢琴曲/八音盒等非演唱版本：除非用户明确搜索这类词，否则沉底放在人声版本之后
    local inst_kw = table.concat(tokens, " ")
    local user_want_inst = false
    for _, ik in ipairs({ "钢琴", "纯音乐", "轻音乐", "器乐", "八音盒", "吉他", "萨克斯", "bgm", "BGM" }) do
        if inst_kw:find(ik, 1, true) then user_want_inst = true; break end
    end
    if not user_want_inst then
        for _, bad_i in ipairs({ "钢琴", "纯音乐", "轻音乐", "八音盒", "萨克斯", "古筝", "琵琶" }) do
            if low_sname:find(bad_i, 1, true) then score = score - 90; break end
        end
    end
    -- 超长串烧（多个 "+" 串歌名或超长时长且歌名带 "+"）适当靠后，单曲优先
    if (sname:find("+", 1, true) and dur > 420) or #sname > 38 then score = score - 45 end
    return score, name, sname, artist, dur
end

local function kw_search(keyword, limit)
    limit = limit or 20
    local tokens = split_tokens(keyword)
    if #tokens == 0 then return {} end

    -- 酷我 all 参数原生支持空格多关键词整串搜索，优先整串搜以精准命中「歌手 歌名」
    local merged = {}
    local seen = {}
    local function add_raw(list)
        for _, e in ipairs(list or {}) do
            local rawrid = tostring(e.MUSICRID or "")
            local rid = rawrid:gsub("^MUSIC_", "")
            if rid ~= "" then
                if not seen[rid] then
                    seen[rid] = true
                    merged[#merged + 1] = e
                end
            end
        end
    end
    local raw_all, err_all = kw_once(keyword)
    if raw_all then add_raw(raw_all) end

    -- 若整串结果较少或不足 limit，再按拆词补搜合并，避免结果过少
    if #merged < math.min(limit, 10) then
        for _, tok in ipairs(tokens) do
            if #merged >= limit * 2 then break end
            local raw_t = kw_once(tok)
            if raw_t then add_raw(raw_t) end
        end
    end
    if #merged == 0 and err_all then return nil, err_all end

    local scored = {}
    for i, e in ipairs(merged) do
        local sc, nm, snm, art, dur = kw_score_entry(e, tokens)
        local rawrid = tostring(e.MUSICRID or "")
        local rid = rawrid:gsub("^MUSIC_", "")
        local is_point = tostring(e.IS_POINT or e.PAY or "0") == "1"
        scored[#scored + 1] = {
            sort_score = sc,
            seq = i,
            song = {
                id = rid,
                name = snm ~= "" and snm or nm,
                clean_name = nm,
                artist = art,
                album = clean_kw_text(e.ALBUM or ""),
                duration = dur,
                source = "kuwo",
                source_label = is_point and "酷我·会员" or "酷我",
                source_name = "酷我音乐",
                is_vip = false,
                kw_point = is_point,
            }
        }
    end
    table.sort(scored, function(a, b)
        if a.sort_score == b.sort_score then return a.seq < b.seq end
        return a.sort_score > b.sort_score
    end)
    local out = {}
    for i = 1, math.min(limit, #scored) do
        out[#out + 1] = scored[i].song
    end
    return out
end

local kw_url_cache = {} -- [rid] = { url=..., t=os.time() }

local function kw_resolve(song, skip_check)
    local rid = tostring(song.id or ""):gsub("^MUSIC_", "")
    if rid == "" then return nil, "缺少酷我歌曲 ID" end
    local cached = kw_url_cache[rid]
    if cached and (os.time() - cached.t) < 1800 and (skip_check or cached.checked) then
        return cached.url
    end
    local body, err = M.http_get(string.format(KW_PLAY, M.encode_uri(rid)), 65536)
    if not body then return nil, err end
    local u = M.trim(body)
    if u:sub(1, 1) == "{" then
        local ok, j = pcall(M.json_decode, u)
        if ok and type(j) == "table" then u = M.trim(j.url or (j.data and j.data.url) or "") end
    end
    u = u:gsub("%s+", "")
    if u:sub(1, 4) ~= "http" then
        return nil, "酷我未提供该曲目的免费播放地址"
    end
    -- 校验流文件大小，过滤只返回十几秒试听片段的版权受限曲目（首曲严格校验，后台预入队跳过以秒级入队）
    local expect_dur = tonumber(song.duration) or 0
    local checked = false
    if expect_dur >= 60 and not skip_check then
        local ok_s, st = pcall(vlc.stream, u)
        if ok_s and st then
            local ok_g, sz = pcall(function() return st:getsize() end)
            local num_sz = tonumber(sz) or 0
            if num_sz > 0 and num_sz < expect_dur * 11000 then
                local approx_sec = math.max(1, math.floor(num_sz / 16000))
                return nil, string.format("酷我版权限制：该曲目仅提供约 %d 秒试听片段，已拦截以免播放半截歌曲", approx_sec)
            end
        end
        checked = true
    end
    kw_url_cache[rid] = { url = u, t = os.time(), checked = checked or (cached and cached.checked) or false }
    return u
end

local function kw_lyric_by_id(rid)
    if not rid or tostring(rid) == "" then return nil end
    local body = M.http_get(string.format(KW_LYRIC, M.encode_uri(tostring(rid))), 2 * 1024 * 1024)
    if not body then return nil end
    local ok, j = pcall(M.json_decode, body)
    if not ok or type(j) ~= "table" then return nil end
    local data = j.data
    local lrclist = data and data.lrclist
    if type(lrclist) ~= "table" or #lrclist == 0 then return nil end
    local lines = {}
    for _, it in ipairs(lrclist) do
        local t = tonumber(it.time)
        local txt = M.trim(it.lineLyric or "")
        if t and txt ~= "" then
            local mm = math.floor(t / 60)
            local ss = t - mm * 60
            lines[#lines + 1] = string.format("[%02d:%05.2f]%s", mm, ss, txt)
        end
    end
    if #lines == 0 then return nil end
    return table.concat(lines, "\n")
end

--------------------------------------------------------------------
-- QQ 音乐（搜索与歌词源：用于歌词互补匹配，不作为默认在线播放源）
--------------------------------------------------------------------
local function qq_search(keyword, limit)
    local body, err = M.http_get(string.format(QQ_SEARCH, M.encode_uri(keyword), limit or 10))
    if not body then return nil, err end
    local ok, j = pcall(M.json_decode, body)
    if not ok or type(j) ~= "table" then return nil, "QQ 搜索解析失败" end
    local list = j.data and j.data.song and j.data.song.list or {}
    local out = {}
    for _, s in ipairs(list) do
        local singers = {}
        for _, sg in ipairs(s.singer or {}) do
            if sg.name then singers[#singers + 1] = M.clean_html_text(sg.name) end
        end
        local pay = s.pay or {}
        out[#out + 1] = {
            id = s.songid or s.songmid,
            mid = s.songmid,
            songid = tonumber(s.songid) or 0,
            name = M.clean_html_text(s.songname or s.name),
            artist = table.concat(singers, "/"),
            album = M.clean_html_text(s.albumname or ""),
            albummid = s.albummid or "",
            pic = (s.albummid and s.albummid ~= "") and ("https://y.gtimg.cn/music/photo_new/T002R300x300M000" .. tostring(s.albummid) .. ".jpg") or "",
            duration = tonumber(s.interval) or 0,
            source = "qq",
            source_label = "QQ曲库",
            source_name = "QQ音乐曲库",
            is_vip = (pay.payplay == 1 or pay.payinfo == 1),
            bridge = true,
        }
    end
    return out
end

-- 酷狗音乐公开搜索（曲库补充源：搜到的曲目播放时自动去酷我/网易匹配免费流）
local function kg_search(keyword, limit)
    local url = string.format("https://songsearch.kugou.com/song_search_v2?keyword=%s&page=1&pagesize=%d&userid=-1&clientver=&platform=WebFilter&tag=em&filter=2&iscorrection=1&privilege_filter=0",
        M.encode_uri(keyword), tonumber(limit) or 20)
    local body, err = M.http_get(url, 4 * 1024 * 1024)
    if not body then return nil, err end
    local ok, j = pcall(M.json_decode, body)
    if not ok or type(j) ~= "table" or tonumber(j.status) ~= 1 or type(j.data) ~= "table" then
        return nil, "酷狗搜索返回异常"
    end
    local out = {}
    for _, s in ipairs(j.data.lists or {}) do
        local hash = tostring(s.FileHash or s.Hash or "")
        local nm = M.clean_html_text(s.SongName or "")
        if hash ~= "" and nm ~= "" then
            out[#out + 1] = {
                id = hash:lower(),
                hash = hash:lower(),
                name = nm,
                clean_name = nm,
                artist = M.clean_html_text(s.SingerName or ""),
                album = M.clean_html_text(s.AlbumName or ""),
                pic = s.Image and s.Image ~= "" and M.https_url(s.Image:gsub("{size}", "400")) or "",
                duration = tonumber(s.Duration) or 0,
                source = "kugou",
                source_label = "酷狗",
                source_name = "酷狗音乐曲库",
                is_vip = (tonumber(s.Privilege) or 0) ~= 0,
                bridge = true,
            }
        end
    end
    return out
end

local function qq_lyric(song)
    local songid = tonumber(song.songid or song.id) or 0
    local mid = song.mid or ""
    if songid == 0 and mid == "" then return nil end
    local req = {
        req_0 = {
            module = "music.musichallSong.PlayLyricInfo",
            method = "GetPlayLyricInfo",
            param = { songID = songid, songMID = mid },
        },
        comm = { uin = 0, format = "json", ct = 24, cv = 0 },
    }
    local url = "https://u.y.qq.com/cgi-bin/musicu.fcg?data=" .. M.encode_uri(M.json_encode(req))
    local body = M.http_get(url, 2 * 1024 * 1024)
    if not body then return nil end
    local ok, j = pcall(M.json_decode, body)
    if not ok or type(j) ~= "table" then return nil end
    local r0 = j.req_0
    local ly = r0 and r0.data and r0.data.lyric
    if type(ly) ~= "string" or ly == "" then return nil end
    local txt = M.b64_decode(ly)
    if M.trim(txt) == "" then return nil end
    return txt
end

--------------------------------------------------------------------
-- 酷狗（歌词源：免签名 LRC 搜索与下载）
--------------------------------------------------------------------
local function kg_lyric_search(keyword, dur_sec)
    local body = M.http_get(string.format(KG_LRC_SCH, M.encode_uri(keyword)), 2 * 1024 * 1024)
    if not body then return nil end
    local ok, j = pcall(M.json_decode, body)
    if not ok or type(j) ~= "table" then return nil end
    return j.candidates
end

local function kg_lyric_download(id, accesskey)
    if not id or not accesskey then return nil end
    local body = M.http_get(string.format(KG_LRC_DL, M.encode_uri(tostring(id)), M.encode_uri(tostring(accesskey))), 2 * 1024 * 1024)
    if not body then return nil end
    local ok, j = pcall(M.json_decode, body)
    if not ok or type(j) ~= "table" or type(j.content) ~= "string" then return nil end
    local txt = M.b64_decode(j.content)
    if M.trim(txt) == "" then return nil end
    return txt
end

--------------------------------------------------------------------
-- 本地音乐文件夹扫描
--------------------------------------------------------------------
function M.path_to_file_uri(path)
    path = tostring(path or ""):gsub("\\", "/")
    path = path:gsub("^file:///*", "")
    local segs = {}
    for seg in path:gmatch("[^/]+") do
        local es = M.encode_uri(seg):gsub("%%3A", ":")
        segs[#segs + 1] = es
    end
    return "file:///" .. table.concat(segs, "/")
end

local local_scan_cache = {} -- [dir_path] = { t=os.time(), items={...} }

function M.clear_local_cache()
    local_scan_cache = {}
end

local function child_uri(c)
    if type(c) == "table" then
        if type(c.path) == "string" and c.path ~= "" then
            local p = c.path
            if p:match("^[%a]:") or p:sub(1, 1) == "/" then
                return M.path_to_file_uri(p), p
            end
            return p, p
        end
        if type(c.mrl) == "string" then return c.mrl end
        if type(c.uri) == "function" then
            local ok, u = pcall(c.uri, c)
            if ok and type(u) == "string" then return u end
        elseif type(c.uri) == "string" then
            return c.uri
        end
    elseif type(c) == "userdata" then
        local ok, u = pcall(function() return c:uri() end)
        if ok and type(u) == "string" then return u end
        local ok2, nm = pcall(function() return c:name() end)
        if ok2 and type(nm) == "string" then return nm end
    end
    return nil
end

local NON_DIR_EXTS = {
    lrc=true, txt=true, srt=true, ass=true, sub=true, nfo=true, jpg=true, jpeg=true, png=true, gif=true, bmp=true, webp=true,
    pdf=true, doc=true, docx=true, xls=true, xlsx=true, zip=true, rar=true, ["7z"]=true, gz=true, tar=true,
    mp4=true, mkv=true, avi=true, mov=true, flv=true, wmv=true, rmvb=true, ts=true, webm=true, mpg=true, mpeg=true,
    exe=true, dll=true, bat=true, cmd=true, msi=true, lnk=true, url=true, ini=true, log=true, json=true, xml=true, db=true,
    html=true, htm=true, css=true, js=true, cue=true, m3u=true, m3u8=true, pls=true, torrent=true, part=true, cfg=true,
}

local function norm_entry_basename(raw)
    if type(raw) ~= "string" then return nil end
    local s = raw
    if s:sub(1, 7) == "file://" then
        pcall(function() s = vlc.strings.decode_uri(s) end)
        s = s:gsub("^file:///*", "")
    end
    s = s:gsub("[?#].*$", ""):gsub("[/\\]+$", "")
    local base = s:match("([^/\\]+)$") or s
    return base
end

-- 优先使用 VLC 官方目录枚举接口 vlc.io.readdir(path)（返回纯文件名数组），
-- 兜底兼容部分版本/模拟环境下的 vlc.directory_stream。
local function list_local_dir(dir_path)
    if type(vlc.io) == "table" and vlc.io.readdir ~= nil then
        local ok, items = pcall(vlc.io.readdir, dir_path)
        if ok and type(items) == "table" then return items end
        return nil
    end
    local ok, ds = pcall(function() return vlc.directory_stream and vlc.directory_stream(M.path_to_file_uri(dir_path)) end)
    if not ok or not ds then return nil end
    local ok2, items = pcall(function() return ds:readdir() end)
    if ok2 and type(items) == "table" then return items end
    return nil
end

function M.dir_readable(dir_path)
    dir_path = M.trim(dir_path or ""):gsub("[/\\]+$", "")
    if dir_path == "" then return false end
    return list_local_dir(dir_path) ~= nil
end

local function scan_local_dir(root_dir)
    root_dir = M.trim(root_dir):gsub("[/\\]+$", "")
    if root_dir == "" then return {} end
    local cached = local_scan_cache[root_dir]
    if cached and (os.time() - cached.t) < 300 then return cached.items end

    local found = {}
    local dir_budget = 250
    local function walk(dir_path, depth, pre_items)
        if depth > 4 or #found >= 5000 then return end
        local items = pre_items
        if not items then
            if dir_budget <= 0 then return end
            dir_budget = dir_budget - 1
            items = list_local_dir(dir_path)
        end
        if not items then return end
        for _, c in ipairs(items) do
            local raw = type(c) == "string" and c or (type(c) == "table" and (c.name or c.path) or nil)
            local name = norm_entry_basename(raw)
            if name and name ~= "" and name ~= "." and name ~= ".." and name:sub(1, 1) ~= "$" then
                local full_path = dir_path .. "/" .. name
                if M.is_audio_path(name) then
                    local uri = M.path_to_file_uri(full_path)
                    local display_name = name:gsub("%.[^%.]+$", "")
                    found[#found + 1] = {
                        id = uri,
                        name = display_name,
                        artist = "",
                        duration = 0,
                        url = uri,
                        file_path = full_path,
                        source = "local",
                        source_label = "本地",
                        source_name = "本地音乐",
                        is_vip = false,
                    }
                elseif depth < 4 and dir_budget > 0 then
                    local ext = name:match("%.([%a%d]+)$")
                    ext = ext and ext:lower() or ""
                    -- 带明确非目录扩展名的文件直接跳过，避免把普通文件当文件夹反复尝试打开
                    if ext == "" or not NON_DIR_EXTS[ext] then
                        local sub_items = list_local_dir(full_path)
                        if sub_items then
                            dir_budget = dir_budget - 1
                            walk(full_path, depth + 1, sub_items)
                        end
                    end
                end
            end
        end
    end
    dir_budget = dir_budget - 1
    walk(root_dir, 1, list_local_dir(root_dir))
    local_scan_cache[root_dir] = { t = os.time(), items = found }
    return found
end

local function search_local_all(keyword, dirs)
    local out = {}
    local nkw = M.norm(keyword)
    local seen_uri = {}
    for _, d in ipairs(dirs or {}) do
        local files = scan_local_dir(d)
        for _, f in ipairs(files) do
            local nname = M.norm(f.name)
            if nkw == "" or nname:find(nkw, 1, true) or nkw:find(nname, 1, true) then
                -- 把关键词各词拆开，要求全部词都在文件名中（提高多词搜索准确度）
                local all_hit = true
                if nkw ~= "" and nkw:find(" ", 1, true) == nil then
                    -- 已是连续串
                else
                    for tok in tostring(keyword):gmatch("[^%s]+") do
                        if not nname:find(M.norm(tok), 1, true) then all_hit = false; break end
                    end
                end
                if (all_hit or nname:find(nkw, 1, true)) and not seen_uri[f.url] then
                    seen_uri[f.url] = true
                    out[#out + 1] = f
                    if #out >= 50 then return out end
                end
            end
        end
    end
    return out
end

--------------------------------------------------------------------
-- 补充单曲搜索
--------------------------------------------------------------------
local function search_extra_songs(keyword, extra_list)
    local out = {}
    local nkw = M.norm(keyword)
    for _, it in ipairs(extra_list or {}) do
        local title = it.title or it.name or ""
        local artist = it.artist or ""
        local blob = M.norm(title .. " " .. artist)
        if nkw == "" or blob:find(nkw, 1, true) or nkw:find(M.norm(title), 1, true) then
            local all_tok = true
            for tok in tostring(keyword or ""):gmatch("[^%s]+") do
                if not blob:find(M.norm(tok), 1, true) then all_tok = false; break end
            end
            if nkw == "" or blob:find(nkw, 1, true) or all_tok then
                out[#out + 1] = {
                    id = it.id or "",
                    name = title,
                    artist = artist,
                    duration = tonumber(it.duration) or 0,
                    url = it.url or "",
                    extra_url = it.url or "",
                    extra_api_id = it.api_id or "",
                    source = "extra",
                    source_label = "补充",
                    source_name = "我的补充音乐",
                    is_vip = false,
                }
            end
        end
        if #out >= 50 then break end
    end
    return out
end

--------------------------------------------------------------------
-- 自定义接口（搜索 + 播放地址解析）
--------------------------------------------------------------------
local function custom_search_one(api, keyword, limit)
    local tpl = api.search_url or ""
    if M.trim(tpl) == "" then return {} end
    local url = M.fill_template(tpl, { keyword = M.encode_uri(keyword), limit = tostring(limit or 20) })
    local body, err = M.http_get(url, 4 * 1024 * 1024)
    if not body then return nil, err end
    local ok, data = pcall(M.json_decode, body)
    if not ok then
        -- 部分接口返回类 JSON 单引号，尝试按酷我式字典块解析后找数组
        return nil, "返回内容不是标准 JSON（若接口是单引号伪 JSON，暂不支持该格式自定义源）"
    end
    local list, lerr = M.find_song_list(data, api.list_path)
    if not list then return nil, lerr end
    local out = {}
    for i = 1, math.min(#list, limit or 20) do
        local it = list[i]
        if type(it) == "table" then
            local name = M.extract_field(it, api.name_field, "name")
            local artist = M.extract_field(it, api.artist_field, "artist")
            local sid = M.extract_field(it, api.id_field, "id")
            local _, dur_raw = M.extract_field(it, api.duration_field, "duration")
            local dur = norm_duration(dur_raw)
            local direct_url = ""
            if api.url_field and M.trim(api.url_field) ~= "" then
                direct_url = M.value_to_text(M.get_by_path(it, api.url_field))
            else
                -- 未指定 URL 字段时，仅自动采纳带音频后缀的直链，避免把网页链接当歌曲播
                local auto_u = M.value_to_text(M.get_by_path(it, "url"))
                if auto_u == "" then auto_u = M.value_to_text(M.get_by_path(it, "playUrl")) end
                if auto_u == "" then auto_u = M.value_to_text(M.get_by_path(it, "play_url")) end
                if auto_u ~= "" and (auto_u:lower():match("%.mp3") or auto_u:lower():match("%.flac") or auto_u:lower():match("%.m4a")) then
                    direct_url = auto_u
                end
            end
            out[#out + 1] = {
                id = sid,
                name = name ~= "" and name or ("曲目 " .. i),
                artist = artist,
                duration = dur,
                url = direct_url,
                custom_api_id = api.id,
                custom_api_name = api.name,
                raw = it,
                source = "api:" .. tostring(api.id),
                source_label = api.name or "自定义",
                source_name = api.name or "自定义接口",
                is_vip = false,
            }
        end
    end
    return out
end

local function extract_url_from_body(body, json_path)
    body = M.trim(body or "")
    if body == "" then return nil end
    if body:sub(1, 1) == "{" then
        local ok, j = pcall(M.json_decode, body)
        if ok and type(j) == "table" then
            if json_path and M.trim(json_path) ~= "" then
                local v = M.get_by_path(j, json_path)
                if type(v) == "string" and v:find("^https?://") then return v end
            end
            local _, uv = M.extract_field(j, nil, "url")
            if type(uv) == "string" and uv:find("^https?://") then return uv end
            -- 常见嵌套结构再扫一遍 data.url / result.url / data.play_url
            for _, p in ipairs({ "data.url", "data.play_url", "data.playUrl", "data.src", "result.url", "result.data.url", "data.data.url" }) do
                local v = M.get_by_path(j, p)
                if type(v) == "string" and v:find("^https?://") then return v end
            end
        end
        return nil
    end
    -- 非 JSON：可能第一行就是 URL（纯文本接口），去掉多余空白/引号/前缀
    local first = body:match("^[^\r\n]+") or body
    first = first:gsub('^["\']', ""):gsub('["\']$', "")
    first = M.trim(first)
    if first:find("^https?://") then return first end
    -- 有些接口返回 JSONP 包裹，尝试正则抠出 http(s) 链接（不含引号空格括号）
    local u = body:match('["\'](https?://[^"\']+)["\']') or body:match("(https?://[^%s\"'<>]+)")
    if u then return u end
    return nil
end

function M.resolve_custom_api(api, song)
    local tpl = api.play_url or ""
    local id_str = tostring((song and song.id) or "")
    local name_str = (song and song.name) or ""
    local artist_str = (song and song.artist) or ""

    if M.trim(tpl) ~= "" then
        local url = M.fill_template(tpl, {
            id = M.encode_uri(id_str),
            name = M.encode_uri(name_str),
            artist = M.encode_uri(artist_str),
        })
        local path_only = url:gsub("[?#].*$", ""):lower()
        local looks_direct = path_only:match("%.mp3$") or path_only:match("%.flac$")
            or path_only:match("%.m4a$") or path_only:match("%.wav$") or path_only:match("%.ogg$")
            or url:find("outer/url", 1, true) ~= nil

        if looks_direct or url:find("outer/url", 1, true) or url:find("response=url", 1, true) then
            return url
        end
        -- 流式预读前 64 字节判音频头；非音频流改用 readline 读完文本（read(size) 在 size>=流大小时会返回 nil）
        local body
        local ok_s, stream = pcall(vlc.stream, url)
        if ok_s and stream then
            local chunks = {}
            local total = 0
            local ok1, first = pcall(function() return stream:read(64) end)
            if ok1 and type(first) == "string" and #first > 0 then
                local head3 = first:sub(1, 3)
                local is_audio_head = (head3 == "ID3") or (head3 == "fLaC") or (head3 == "OggS") or (first:sub(1, 4) == "RIFF")
                    or (first:byte(1) == 0xFF and first:byte(2) and (first:byte(2) % 16) >= 12)
                    or (first:find("\0", 1, true) ~= nil)
                if is_audio_head then
                    return url
                end
                chunks[#chunks + 1] = first
                total = total + #first
            end
            while total < 1024 * 1024 do
                local ok_r, line = pcall(function() return stream:readline() end)
                if not ok_r or type(line) ~= "string" or line == "" then break end
                chunks[#chunks + 1] = line
                total = total + #line + 1
            end
            if #chunks > 0 then body = table.concat(chunks, "\n") end
        end
        if body then
            local extracted = extract_url_from_body(body, api.play_json_path)
            if extracted then return extracted end
            -- 模板解析未拿到 JSON/纯文本 URL 时，若歌曲自带有效 URL 则回退使用
            if song and song.url and song.url:find("^https?://") then return song.url end
            return nil, "播放接口返回内容中未解析出音频 URL（若返回的是 JSON，可检查“播放地址 JSON 路径”）"
        else
            if song and song.url and song.url:find("^https?://") then return song.url end
            return nil, err or "请求播放地址接口失败或返回为空"
        end
    end

    -- 未填播放模板：直接使用搜索结果自带的歌曲 URL 字段
    if song and song.url and song.url ~= "" then
        -- 若搜索结果自带的 url 就是音频直链后缀，直接放行；否则也交给 VLC 尝试打开
        return song.url
    end
    return nil, "该自定义源没有填写“播放地址模板”，搜索结果中也没有可用的歌曲 URL"
end

--------------------------------------------------------------------
-- 统一搜索（多来源）
--------------------------------------------------------------------
function M.get_enabled_custom_apis(conf)
    local out = {}
    for _, api in ipairs(conf.custom_apis or {}) do
        if api.enabled ~= false then out[#out + 1] = api end
    end
    return out
end

function M.find_custom_api_by_id(conf, id_str)
    local s = tostring(id_str or "")
    if s:sub(1, 4) == "api:" then s = s:sub(5) end
    for _, api in ipairs(conf.custom_apis or {}) do
        if tostring(api.id) == s then return api end
    end
    return nil
end

function M.list_search_scopes(conf)
    local scopes = {
        { key = "all", label = "全部曲库合并搜索" },
        { key = "netease", label = "仅网易云音乐" },
        { key = "kuwo", label = "仅酷我音乐" },
        { key = "qq", label = "QQ音乐曲库" },
        { key = "kugou", label = "酷狗音乐曲库" },
        { key = "local", label = "仅本地音乐与我的补充" },
    }
    for _, api in ipairs(M.get_enabled_custom_apis(conf)) do
        scopes[#scopes + 1] = { key = "api:" .. tostring(api.id), label = "自定义源：" .. (api.name or "未命名") }
    end
    return scopes
end

function M.search_multi(keyword, scope, conf)
    conf = conf or M.load_conf()
    scope = scope or conf.search_scope or "all"
    local results = {}
    local errors = {}
    local per_src = 20

    local function is_play_src_on(key)
        for _, s in ipairs(conf.play_sources or {}) do
            if s == key then return true end
        end
        return false
    end

    local function append(list)
        for _, s in ipairs(list or {}) do
            results[#results + 1] = s
        end
    end

    local want_netease = (scope == "all" and is_play_src_on("netease")) or scope == "netease"
    local want_kuwo = (scope == "all" and is_play_src_on("kuwo")) or scope == "kuwo"
    local want_local = (scope == "all") or scope == "local"

    if want_local then
        local extras = search_extra_songs(keyword, conf.extra_songs)
        local llist = search_local_all(keyword, conf.local_dirs)
        -- 补充的单曲放在最前还是靠后？放在最前，让用户自己补充的音乐优先展示
        for i = #extras, 1, -1 do table.insert(results, 1, extras[i]) end
        append(llist)
    end

    if want_netease then
        local list, err = ne_search(keyword, per_src)
        if list then append(list) else errors[#errors + 1] = "网易云：" .. tostring(err or "失败") end
    end
    if want_kuwo then
        local list, err = kw_search(keyword, per_src)
        if list then append(list) else errors[#errors + 1] = "酷我：" .. tostring(err or "失败") end
    end

    -- 扩展曲库音源：QQ 音乐曲库与酷狗音乐曲库（聚合补充曲名/封面/时长，播放时自动跨源匹配免费音源）
    local want_qq = (scope == "all" or scope == "qq")
    local want_kg = (scope == "all" or scope == "kugou")
    if want_qq then
        local ok_q, list, err = pcall(qq_search, keyword, per_src)
        if ok_q and list then append(list) elseif scope == "qq" then errors[#errors + 1] = "QQ音乐曲库：" .. tostring(err or "失败") end
    end
    if want_kg then
        local ok_k, list, err = pcall(kg_search, keyword, per_src)
        if ok_k and list then append(list) elseif scope == "kugou" then errors[#errors + 1] = "酷狗曲库：" .. tostring(err or "失败") end
    end

    local apis_to_run = {}
    if scope:sub(1, 4) == "api:" then
        local a = M.find_custom_api_by_id(conf, scope)
        if a and a.enabled ~= false then apis_to_run[1] = a end
    elseif scope == "all" then
        apis_to_run = M.get_enabled_custom_apis(conf)
    end
    for _, api in ipairs(apis_to_run) do
        if M.trim(api.search_url or "") ~= "" then
            local list, err = custom_search_one(api, keyword, per_src)
            if list then append(list) else errors[#errors + 1] = (api.name or "自定义源") .. "：" .. tostring(err or "失败") end
        end
    end

    return results, errors
end

--------------------------------------------------------------------
-- 统一获取播放地址（点播前调用，做权限与完整性检查）
--------------------------------------------------------------------
function M.get_play_url(song, conf, skip_check)
    conf = conf or M.load_conf()
    local src = song.source or ""

    if src == "netease" then
        if song.is_vip then
            return nil, "《" .. tostring(song.name) .. "》是网易云 VIP/付费歌曲，免登录无法直接播放（可点“跨源找免费版”）"
        end
        return string.format(OUTER_URL, tostring(song.id))
    elseif src == "kuwo" then
        return kw_resolve(song, skip_check)
    elseif src == "qq" or src == "kugou" then
        -- 曲库桥接条目（QQ/酷狗搜索补充）：交由 find_alternative 去酷我/网易匹配同名免费流
        return nil, "曲库推荐曲目，自动匹配免费音源播放"
    elseif src == "local" then
        return song.url or M.path_to_file_uri(song.file_path), nil
    elseif src == "extra" then
        if song.extra_url and song.extra_url ~= "" then
            return song.extra_url
        elseif song.extra_api_id and song.extra_api_id ~= "" then
            local api = M.find_custom_api_by_id(conf, song.extra_api_id)
            if api then
                return M.resolve_custom_api(api, { id = song.id, name = song.name, artist = song.artist })
            end
        end
        return nil, "该补充音乐缺少有效的播放链接或解析接口"
    elseif src:sub(1, 4) == "api:" then
        local api = M.find_custom_api_by_id(conf, src)
        if not api then return nil, "该自定义来源已被删除或禁用" end
        return M.resolve_custom_api(api, song)
    end
    return nil, "未知的来源类型"
end

-- 构造适合 vlc.playlist.add / enqueue 的表
function M.make_playlist_item(song, url)
    local name = song.name or "未命名"
    local artist = M.trim(song.artist or "")
    local disp = (artist ~= "") and (name .. " - " .. artist) or name
    local item = {
        path = url,
        name = disp,
        title = name,
        artist = artist,
    }
    if song.album and song.album ~= "" then item.album = song.album end
    if tonumber(song.duration) and tonumber(song.duration) > 0 then
        item.duration = math.floor(tonumber(song.duration))
    end
    return item
end

--------------------------------------------------------------------
-- 跨源找免费版（同曲名跨平台/跨接口替补）
--------------------------------------------------------------------
local function strip_version_parens(s)
    s = tostring(s or "")
    s = s:gsub("%s*%(DJ.-%)" , ""):gsub("%s*（.-版）", "")
    s = s:gsub("%s*%(.-[Ll][Ii][Vv].-%)" , "")
    s = s:gsub("%s*%(.-[Cc][Oo][Vv][Ee].-%)" , "")
    s = s:gsub("%s*（.-片段）", ""):gsub("%s*%(.-片段.-%)" , "")
    return M.trim(s)
end

local function core_title(s)
    return strip_version_parens(s):gsub("%s*%-%-%-.*$", ""):gsub("%s*%-%s*From.*$", "")
end

function M.find_alternative(song, conf, on_progress)
    conf = conf or M.load_conf()
    local base_title = core_title(song.clean_name or song.name or "")
    local artist = song.artist or ""
    local kw = base_title
    if artist ~= "" then
        local first_art = artist:match("^[^/&]+") or artist
        kw = base_title .. " " .. M.trim(first_art)
    end

    -- 收集其他启用的来源，排除与当前完全相同的来源
    local pools = {}
    local function push_pool(label, list_fn, resolver)
        pools[#pools + 1] = { label = label, list_fn = list_fn, resolver = resolver }
    end

    local function is_play_src_on(key)
        for _, s in ipairs(conf.play_sources or {}) do
            if s == key then return true end
        end
        return false
    end

    if song.source ~= "netease" and is_play_src_on("netease") then
        push_pool("网易云音乐", function(k) return ne_search(k, 10) end, nil)
    end
    if song.source ~= "kuwo" and is_play_src_on("kuwo") then
        push_pool("酷我音乐", function(k) return kw_search(k, 10) end, nil)
    end
    push_pool("本地音乐", function(k) return search_local_all(k, conf.local_dirs) end, nil)
    push_pool("补充音乐", function(k) return search_extra_songs(k, conf.extra_songs) end, nil)
    for _, api in ipairs(M.get_enabled_custom_apis(conf)) do
        if M.trim(api.search_url or "") ~= "" then
            push_pool("自定义源：" .. (api.name or ""), function(k)
                return (custom_search_one(api, k, 10))
            end, function(cand) return M.resolve_custom_api(api, cand) end)
        end
    end

    local orig_dur = tonumber(song.duration) or 0
    local first_art = artist ~= "" and (artist:match("^[^/&]+") or artist) or ""
    local kw_list = {}
    if first_art ~= "" then kw_list[#kw_list + 1] = base_title .. " " .. M.trim(first_art) end
    kw_list[#kw_list + 1] = base_title

    -- strict_artist=true 时只找同歌手免费版；false 时兜底接受同名免费版
    local function try_round(strict_artist)
        for _, pool in ipairs(pools) do
            if on_progress then
                local tag = strict_artist and "（优先同歌手）" or "（扩展同名版本）"
                pcall(on_progress, "正在从「" .. pool.label .. "」查找《" .. base_title .. "》" .. tag .. "…")
            end
            local merged, seen = {}, {}
            for _, q in ipairs(kw_list) do
                local ok_l, list = pcall(pool.list_fn, q)
                if ok_l and type(list) == "table" then
                    for _, item in ipairs(list) do
                        local key = tostring(item.id or "") .. "|" .. tostring(item.name or "") .. "|" .. tostring(item.artist or "")
                        if not seen[key] then
                            seen[key] = true
                            merged[#merged + 1] = item
                        end
                    end
                end
            end

            local cands = {}
            for _, c in ipairs(merged) do
                local cn = c.name or ""
                local cc = M.norm(core_title(c.clean_name or cn))
                local bt = M.norm(base_title)
                local n1 = M.norm(cn)
                local name_hit = (cc == bt or n1 == bt) or
                    (bt ~= "" and (n1:find(bt, 1, true) or bt:find(n1, 1, true)))
                local ar_ok = true
                if strict_artist and first_art ~= "" and c.artist and c.artist ~= "" then
                    local na, nca = M.norm(first_art), M.norm(c.artist)
                    ar_ok = (nca:find(na, 1, true) ~= nil) or (na:find(nca, 1, true) ~= nil)
                end
                local dur_ok = true
                local cdur = tonumber(c.duration) or 0
                if orig_dur >= 60 and cdur > 0 then
                    dur_ok = math.abs(cdur - orig_dur) <= (strict_artist and 30 or 60)
                end
                if name_hit and ar_ok and dur_ok and not c.is_vip then
                    cands[#cands + 1] = c
                end
            end
            for i = 1, math.min(#cands, 8) do
                local c = cands[i]
                local url, err
                if pool.resolver then
                    local ok_r, u, e = pcall(pool.resolver, c)
                    if ok_r then url, err = u, e else err = "解析异常" end
                else
                    local ok_g, u, e = pcall(M.get_play_url, c, conf)
                    if ok_g then url, err = u, e else err = "解析异常" end
                end
                if url and url ~= "" then
                    return c, url, pool.label
                end
            end
        end
        return nil
    end

    local c1, u1, l1 = try_round(true)
    if c1 then return c1, u1, l1 end
    local c2, u2, l2 = try_round(false)
    if c2 then return c2, u2, l2 end
    return nil, "在其他来源中也没有找到可免费完整播放的同名版本（可能版权受限或接口未收录）"
end

--------------------------------------------------------------------
-- 多源歌词匹配
--------------------------------------------------------------------
local function local_lrc_for_uri(uri)
    if not uri or uri == "" then return nil end
    local path
    if uri:sub(1, 8) == "file:///" then
        path = uri:sub(9)
    elseif uri:sub(1, 7) == "file://" then
        path = uri:sub(8)
    else
        return nil
    end
    pcall(function() path = vlc.strings.decode_uri("file:///" .. path) end)
    path = path:gsub("^file:///*", "")
    local lrc_path = path:gsub("%.[^%./\\]+$", ".lrc")
    if lrc_path == path then lrc_path = path .. ".lrc" end
    local data = M.read_file(lrc_path)
    if not data or data == "" then return nil end
    data = data:gsub("^\239\187\191", "")
    -- 若非合法 UTF-8，尝试按 GB18030 转码
    local ok_v, conv = pcall(function() return vlc.strings.from_charset("GB18030", data) end)
    if ok_v and conv and conv ~= "" then
        -- 只有当原串含非法 UTF-8 时才替换（from_charset 对纯 ASCII 也不变）
        local has_non_ascii = data:find("[\128-\255]") ~= nil
        if has_non_ascii then
            local only_ascii_or_utf8 = true
            local i, n = 1, #data
            while i <= n do
                local b = data:byte(i)
                if b < 0x80 then i = i + 1
                elseif b >= 0xC2 and b <= 0xDF and data:byte(i+1) and data:byte(i+1) >= 0x80 and data:byte(i+1) < 0xC0 then i = i + 2
                elseif b >= 0xE0 and b <= 0xEF and data:byte(i+1) and data:byte(i+1) >= 0x80 and data:byte(i+2) and data:byte(i+2) >= 0x80 then i = i + 3
                elseif b >= 0xF0 and b <= 0xF4 and data:byte(i+1) and data:byte(i+1) >= 0x80 and data:byte(i+1) < 0xC0 and data:byte(i+2) and data:byte(i+2) >= 0x80 and data:byte(i+2) < 0xC0 and data:byte(i+3) and data:byte(i+3) >= 0x80 and data:byte(i+3) < 0xC0 then i = i + 4
                else only_ascii_or_utf8 = false; break end
            end
            if not only_ascii_or_utf8 then data = conv end
        end
    end
    return data
end

local function score_lyric_cand(c, title, artist, dur_sec)
    local ct = M.norm(c.name or "")
    local nt = M.norm(title)
    if ct == "" or nt == "" then return -999 end
    local score = 0
    if ct == nt then score = score + 100 end
    local c_strip = M.norm(M.trim((c.name or ""):gsub("%b()", ""):gsub("%b（）", "")))
    local t_strip = M.norm(M.trim((title or ""):gsub("%b()", ""):gsub("%b（）", "")))
    if c_strip ~= "" and c_strip == t_strip and score < 85 then score = score + 85 end
    if score == 0 and (ct:find(nt, 1, true) or nt:find(ct, 1, true)) then score = score + 40 end

    if artist and artist ~= "" then
        local na = M.norm(artist:match("^[^/&]+") or artist)
        local ca = M.norm(c.artist or "")
        if ca ~= "" and na ~= "" then
            if ca == na then score = score + 50
            elseif ca:find(na, 1, true) or na:find(ca, 1, true) then score = score + 35 end
        end
    else
        score = score + 10
    end

    local cd = tonumber(c.duration) or 0
    local td = tonumber(dur_sec) or 0
    if cd > 0 and td > 0 then
        local diff = math.abs(cd - td)
        if diff <= 3 then score = score + 25
        elseif diff <= 12 then score = score + 12
        elseif diff > 35 then score = score - 35 end
    end
    return score
end

local function best_lyric_cands(list, title, artist, dur_sec, top_n)
    if type(list) ~= "table" or #list == 0 then return {} end
    local scored = {}
    for i = 1, math.min(#list, 10) do
        local sc = score_lyric_cand(list[i], title, artist, dur_sec) + (10 - i) * 0.5
        if sc >= 50 then scored[#scored + 1] = { sc = sc, item = list[i] } end
    end
    table.sort(scored, function(a, b) return a.sc > b.sc end)
    local out = {}
    for i = 1, math.min(top_n or 3, #scored) do
        out[#out + 1] = scored[i].item
    end
    return out
end

-- 对外接口：歌词插件调用，返回 lyric_text, source_desc, used_source_key
function M.get_lyric_multi(info, conf)
    conf = conf or M.load_conf()
    local title = M.trim(info.title or "")
    local artist = M.trim(info.artist or "")
    local uri = info.uri or ""
    local dur_sec = tonumber(info.duration_sec) or 0

    -- -1) 最高优先级：当前队列项自身的来源与真实歌曲 ID（由 api 从播放队列与 URL 元数据查出，切歌/连播永不错配）
    local info_sid = info.sid
    local info_src = info.source or ""
    if info_sid and tostring(info_sid) ~= "" then
        if info_src == "netease" then
            local lrc = ne_lyric_by_id(info_sid)
            if lrc and #M.trim(lrc) > 0 then
                return lrc, "网易云音乐（精准匹配当前播放曲目）", "netease"
            end
        elseif info_src == "kuwo" then
            local lrc = kw_lyric_by_id(info_sid)
            if lrc and #M.trim(lrc) > 0 then
                return lrc, "酷我音乐（精准匹配当前播放曲目）", "kuwo"
            end
        end
    end

    -- 0) 精确匹配插件刚点播的来源 ID（跳过搜索猜歌环节，需同时核对歌名与歌手防止同名歌串歌词）
    local np = M.load_now_playing()
    local np_artist = M.norm(np and np.artist or "")
    local cur_artist = M.norm(artist)
    local artist_ok = (np_artist == "" or cur_artist == "" or np_artist == cur_artist or np_artist:find(cur_artist, 1, true) or cur_artist:find(np_artist, 1, true))
    if np and artist_ok and ((np.uri ~= "" and uri ~= "" and np.uri == uri)
        or (np.title and M.norm(np.title) ~= "" and M.norm(np.title) == M.norm(title))) then
        local ntitle = M.trim(np.title or "")
        if ntitle ~= "" and M.norm(ntitle) ~= M.norm(title) then
            title = ntitle
            artist = M.trim(np.artist or "") ~= "" and np.artist or artist
        end
        if np.source == "netease" and np.id and tostring(np.id) ~= "" then
            local lrc = ne_lyric_by_id(np.id)
            if lrc and #M.trim(lrc) > 0 then
                return lrc, "网易云音乐（精准匹配曲目 ID）", "netease"
            end
        elseif np.source == "kuwo" and np.id and tostring(np.id) ~= "" then
            local lrc = kw_lyric_by_id(np.id)
            if lrc and #M.trim(lrc) > 0 then
                return lrc, "酷我音乐（精准匹配曲目 ID）", "kuwo"
            end
        end
    end

    -- 1) 本地同名 .lrc 文件优先
    local local_lrc = local_lrc_for_uri(uri)
    if local_lrc and #M.trim(local_lrc) > 0 then
        return local_lrc, "本地 LRC 文件", "local"
    end

    local keyword = title
    if artist ~= "" then keyword = title .. " " .. artist end

    local order = conf.lyric_sources or { "netease", "qq", "kugou", "kuwo" }
    for _, src in ipairs(order) do
        if src == "netease" then
            local songs = ne_search(keyword, 8)
            local picks = best_lyric_cands(songs, title, artist, dur_sec, 3)
            for _, pick in ipairs(picks) do
                local lrc = ne_lyric_by_id(pick.id)
                if lrc and #M.trim(lrc) > 0 then
                    return lrc, "网易云音乐（" .. pick.name .. " - " .. pick.artist .. "）", "netease"
                end
            end
        elseif src == "qq" then
            local songs = qq_search(keyword, 8)
            local picks = best_lyric_cands(songs, title, artist, dur_sec, 2)
            for _, pick in ipairs(picks) do
                local lrc = qq_lyric(pick)
                if lrc and #M.trim(lrc) > 0 then
                    return lrc, "QQ 音乐（" .. pick.name .. " - " .. pick.artist .. "）", "qq"
                end
            end
        elseif src == "kugou" then
            -- 酷狗歌词搜索接口按歌名检索最准（带“歌名 空格 歌手”会返回空列表），歌手在本地打分筛选
            local cands = kg_lyric_search(title, dur_sec)
            if (not cands or #cands == 0) and keyword ~= title then
                cands = kg_lyric_search(keyword, dur_sec)
            end
            if cands and #cands > 0 then
                local norm_cands = {}
                for _, c in ipairs(cands) do
                    norm_cands[#norm_cands + 1] = {
                        id = c.id, accesskey = c.accesskey,
                        name = c.song or "", artist = c.singer or "",
                        duration = math.floor((tonumber(c.duration) or 0) / 1000),
                    }
                end
                local picks = best_lyric_cands(norm_cands, title, artist, dur_sec, 4)
                for _, pick in ipairs(picks) do
                    local lrc = kg_lyric_download(pick.id, pick.accesskey)
                    if lrc and #M.trim(lrc) > 0 then
                        return lrc, "酷狗音乐（" .. pick.name .. " - " .. pick.artist .. "）", "kugou"
                    end
                end
            end
        elseif src == "kuwo" then
            local list = kw_search(keyword, 8)
            local picks = best_lyric_cands(list, title, artist, dur_sec, 4)
            for _, pick in ipairs(picks) do
                local lrc = kw_lyric_by_id(pick.id)
                if lrc and #M.trim(lrc) > 0 then
                    return lrc, "酷我音乐（" .. pick.name .. " - " .. pick.artist .. "）", "kuwo"
                end
            end
        end
    end
    return nil, "未找到歌词", nil
end

--------------------------------------------------------------------
-- 自定义接口测试工具
--------------------------------------------------------------------
function M.test_custom_api(api, test_keyword)
    local lines = {}
    local kw = (test_keyword and M.trim(test_keyword) ~= "") and M.trim(test_keyword) or "晴天"
    lines[#lines + 1] = "测试关键词：" .. kw
    local sample_song = nil

    if api.search_url and M.trim(api.search_url) ~= "" then
        local url = M.fill_template(api.search_url, { keyword = M.encode_uri(kw), limit = "5" })
        lines[#lines + 1] = "请求搜索接口：" .. url
        local body, err = M.http_get(url, 4 * 1024 * 1024)
        if not body then
            lines[#lines + 1] = "✘ 搜索请求失败：" .. tostring(err)
            return table.concat(lines, "\n"), false
        end
        local ok, data = pcall(M.json_decode, body)
        if not ok then
            lines[#lines + 1] = "✘ 返回不是标准 JSON：" .. tostring(body):sub(1, 80)
            return table.concat(lines, "\n"), false
        end
        local list, lerr = M.find_song_list(data, api.list_path)
        if not list then
            lines[#lines + 1] = "✘ 歌曲列表提取失败：" .. tostring(lerr)
            return table.concat(lines, "\n"), false
        end
        lines[#lines + 1] = string.format("✔ 搜索成功，解析到 %d 条结果", #list)
        if #list == 0 then
            lines[#lines + 1] = "提示：列表为空，可换关键词或检查列表路径"
            return table.concat(lines, "\n"), true
        end
        local tmp_api = {}
        for k, v in pairs(api) do tmp_api[k] = v end
        tmp_api.id = tmp_api.id or "test_tmp"
        local parsed = {}
        for i = 1, math.min(#list, 5) do
            local it = list[i]
            local name = M.extract_field(it, api.name_field, "name")
            local artist = M.extract_field(it, api.artist_field, "artist")
            local sid = M.extract_field(it, api.id_field, "id")
            local _, dur_raw = M.extract_field(it, api.duration_field, "duration")
            local s = {
                id = sid, name = name, artist = artist, duration = norm_duration(dur_raw),
                source = "api:" .. tostring(tmp_api.id), raw = it,
            }
            if api.url_field and M.trim(api.url_field) ~= "" then
                s.url = M.value_to_text(M.get_by_path(it, api.url_field))
            end
            parsed[#parsed + 1] = s
        end
        sample_song = parsed[1]
        for i, s in ipairs(parsed) do
            lines[#lines + 1] = string.format("   第%d条：%s | 歌手:%s | ID:%s | 时长:%s | 自带URL:%s",
                i, s.name, s.artist, tostring(s.id), M.fmt_duration(s.duration), (s.url and s.url ~= "") and "有" or "无")
        end
    else
        lines[#lines + 1] = "未填写搜索接口模板（跳过搜索测试，直接测试播放解析）"
    end

    if api.play_url and M.trim(api.play_url) ~= "" then
        local test_s = sample_song or { id = (api.test_id or "1"), name = kw, artist = "" }
        local final_url, perr = M.resolve_custom_api(api, test_s)
        if final_url and final_url ~= "" then
            lines[#lines + 1] = "✔ 播放地址解析成功：" .. final_url
            -- 尝试读取文件头，确认是否为音频而非 HTML 网页
            local ok_s, st = pcall(vlc.stream, final_url)
            if ok_s and st then
                local ok_r, head = pcall(function() return st:read(12) end)
                if ok_r and type(head) == "string" then
                    local low = head:lower()
                    if low:find("<html") or low:find("<!doc") or low:find("{") then
                        lines[#lines + 1] = "⚠ 注意：该链接返回内容看起来像网页或文本（开头：" .. head:sub(1, 10) .. "），可能不是音频流，建议试播确认"
                    else
                        lines[#lines + 1] = "✔ 音频流可连接（文件头字节正常，非网页错误页）"
                    end
                end
            end
        else
            lines[#lines + 1] = "✘ 播放地址解析失败：" .. tostring(perr)
            return table.concat(lines, "\n"), false
        end
    else
        lines[#lines + 1] = "提示：未填写播放地址模板（若搜索结果本身带音频 URL，请在「歌曲 URL 字段」里填字段名，如 url）"
        if sample_song and sample_song.url and sample_song.url:find("^https?://") then
            lines[#lines + 1] = "✔ 已从搜索结果歌曲 URL 字段拿到链接：" .. sample_song.url
        end
    end
    return table.concat(lines, "\n"), true
end


--------------------------------------------------------------------
-- 聚合播放器扩展接口（推荐、歌单、分类榜单、LRC 解析、收藏夹）
--------------------------------------------------------------------
function M.https_url(u)
    u = M.trim(u or "")
    if u:sub(1, 7) == "http://" then return "https://" .. u:sub(8) end
    return u
end

-- 二进制安全下载图片（stream:read 按字节块读取，保留 \n 不损坏 JPEG/PNG 数据）
function M.http_get_binary(url, max_bytes)
    if type(url) ~= "string" or url == "" then return nil end
    max_bytes = max_bytes or (2 * 1024 * 1024)
    local ok, st = pcall(vlc.stream, url)
    if not ok or not st then return nil end
    local chunks, total = {}, 0
    while total < max_bytes do
        local okr, data = pcall(function() return st:read(65536) end)
        if okr and type(data) == "string" and #data > 0 then
            chunks[#chunks + 1] = data
            total = total + #data
        else
            break
        end
    end
    if total < 600 then return nil end
    local bin = table.concat(chunks)
    local b1, b2, b3 = bin:byte(1, 3)
    if (b1 == 0xFF and b2 == 0xD8 and b3 == 0xFF) or (b1 == 0x89 and b2 == 0x50) then
        return bin
    end
    return nil
end

-- 给缺封面的歌曲跨源补齐公开封面 URL（QQ 音乐公开图床优先，网易搜索兜底；不绕过版权，只取封面图）
function M.resolve_song_pic(song, fast_only)
    if type(song) ~= "table" then return nil end
    if song.pic and song.pic ~= "" then return M.https_url(song.pic) end
    local title = M.trim(song.name or song.title or "")
    local artist = M.trim(song.artist or "")
    if title == "" then return nil end
    local kw = (artist ~= "" and artist ~= "未知歌手") and (title .. " " .. artist) or title
    local target_n = M.norm(title)

    -- 1) QQ 公开搜索（自带高清 albummid 图床封面）
    local ok_q, qlist = pcall(qq_search, kw, 4)
    if (not ok_q or type(qlist) ~= "table" or #qlist == 0) then
        ok_q, qlist = pcall(qq_search, title, 4)
    end
    if ok_q and type(qlist) == "table" then
        local best, best_sc = nil, -1
        for _, q in ipairs(qlist) do
            if q.pic and q.pic ~= "" then
                local sc = 0
                local qn, qa = M.norm(q.name or ""), M.norm(q.artist or "")
                if qn == target_n then sc = sc + 50 elseif qn:find(target_n, 1, true) or target_n:find(qn, 1, true) then sc = sc + 25 end
                if artist ~= "" and qa:find(M.norm(artist), 1, true) then sc = sc + 30 end
                if sc > best_sc then best_sc, best = sc, q end
            end
        end
        if best then
            song.pic = best.pic
            return best.pic
        end
    end
    if fast_only then return nil end

    -- 2) 网易公开搜索兜底封面
    local ok_n, nlist = pcall(ne_search, kw, 5)
    if not ok_n or type(nlist) ~= "table" or #nlist == 0 then
        ok_n, nlist = pcall(ne_search, title, 5)
    end
    if ok_n and type(nlist) == "table" then
        for _, n in ipairs(nlist) do
            if n.pic and n.pic ~= "" then
                local nn = M.norm(n.name or "")
                if nn == target_n or nn:find(target_n, 1, true) or target_n:find(nn, 1, true) then
                    song.pic = M.https_url(n.pic)
                    return song.pic
                end
            end
        end
    end
    return nil
end

-- 把歌曲封面下载/复用为本地 JPG 文件，返回 file:/// URI 供 VLC 原生播放列表图标与主窗口封面显示
function M.local_cover_uri_for_song(song, allow_search_fill)
    local pic = nil
    if type(song) == "table" and song.pic and song.pic ~= "" then
        pic = M.https_url(song.pic)
    elseif allow_search_fill then
        pic = M.resolve_song_pic(song)
    end
    if not pic or pic == "" then return nil end

    local h = 5381
    for i = 1, #pic do h = (h * 33 + pic:byte(i)) % 2147483647 end
    local sep_c = package.config:sub(1, 1)
    local path = M.lua_dir() .. sep_c .. "nm_cover_" .. tostring(h) .. ".jpg"

    local function is_img_file(p)
        local f = open_file(p, "rb")
        if not f then return false end
        local head = f:read(3) or ""
        f:close()
        local b1, b2, b3 = head:byte(1, 3)
        return (b1 == 0xFF and b2 == 0xD8 and b3 == 0xFF) or (b1 == 0x89 and b2 == 0x50)
    end

    if is_img_file(path) then
        return M.path_to_file_uri(path)
    end

    local dl_url = pic
    if pic:find("126%.net") and not pic:find("?") then dl_url = pic .. "?param=300y300" end
    local bin = M.http_get_binary(dl_url, 2 * 1024 * 1024)
    if not bin then bin = M.http_get_binary(pic, 2 * 1024 * 1024) end
    if bin and M.write_file(path, bin) and is_img_file(path) then
        return M.path_to_file_uri(path)
    end
    return nil
end

-- 解析 LRC 文本为按时间排序的行数组 {{t=秒, text=内容}, ...}
function M.parse_lrc(text)
    local out = {}
    if type(text) ~= "string" or text == "" then return out end
    for line in (text .. "\n"):gmatch("(.-)\r?\n") do
        local tags = {}
        local rest = line
        while true do
            local mm, ss, cc, after = rest:match("^%s*%[(%d+):(%d+)[:%.](%d+)%](.*)$")
            if not mm then break end
            local frac = cc
            if #frac == 2 then frac = tonumber(frac) / 100
            else frac = tonumber(frac) end
            local t = tonumber(mm) * 60 + tonumber(ss) + (tonumber(frac) or 0)
            tags[#tags + 1] = t
            rest = after
        end
        local txt = M.trim(rest)
        if #tags > 0 then
            for _, t in ipairs(tags) do
                out[#out + 1] = { t = math.floor(t * 100 + 0.5) / 100, text = txt }
            end
        end
    end
    table.sort(out, function(a, b) return a.t < b.t end)
    return out
end

-- 统一格式化歌曲为前端轻量结构（去掉 raw 大对象，避免响应过大）
function M.song_brief(s)
    if type(s) ~= "table" then return nil end
    return {
        id = s.id,
        name = s.name or "",
        clean_name = s.clean_name,
        artist = s.artist or "",
        album = s.album or "",
        pic = M.https_url(s.pic or s.cover or ""),
        duration = tonumber(s.duration) or 0,
        dur_text = M.fmt_duration(s.duration),
        fee = tonumber(s.fee) or 0,
        is_vip = s.is_vip and true or false,
        source = s.source or "netease",
        source_label = s.source_label or "网易",
        bridge = s.bridge and true or false,
        url = s.url or "",
        extra_url = s.extra_url,
        extra_api_id = s.extra_api_id,
        custom_api_id = s.custom_api_id,
        kw_point = s.kw_point and true or false,
    }
end

local function ne_detail_url(id)
    return "https://music.163.com/api/song/detail/?id=" .. M.encode_uri(tostring(id)) .. "&ids=%5B" .. M.encode_uri(tostring(id)) .. "%5D"
end

-- 给没有封面的网易歌曲批量补齐封面（最多补前 N 首，控制耗时）
local function fill_ne_pics(list, max_fill)
    max_fill = max_fill or 10
    local filled = 0
    for _, s in ipairs(list or {}) do
        if (not s.pic or s.pic == "") and s.id and filled < max_fill then
            local body = M.http_get(ne_detail_url(s.id), 1024 * 1024)
            if body then
                local ok, j = pcall(M.json_decode, body)
                if ok and type(j) == "table" and type(j.songs) == "table" and j.songs[1] then
                    local al = j.songs[1].album or j.songs[1].al
                    if al and al.picUrl then s.pic = al.picUrl end
                end
            end
            filled = filled + 1
        end
    end
end

function M.get_playlist_detail(id)
    id = tostring(id or ""):match("(%d+)")
    if not id then return nil, "无法从输入中识别歌单 ID" end
    local body, err = M.http_get("https://music.163.com/api/playlist/detail?id=" .. id, 8 * 1024 * 1024)
    if not body then return nil, err end
    local ok, data = pcall(M.json_decode, body)
    if not ok or type(data) ~= "table" then return nil, "歌单数据解析失败" end
    local r = data.playlist or data.result
    if type(r) ~= "table" then
        return nil, (data.message or data.msg or "未找到该歌单，请检查歌单 ID")
    end
    local tracks = {}
    for _, t in ipairs(r.tracks or {}) do
        local artists = {}
        for _, a in ipairs(t.artists or t.ar or {}) do
            if type(a) == "table" and a.name then artists[#artists + 1] = a.name end
        end
        local al = t.album or t.al or {}
        local fee = tonumber(t.fee) or 0
        tracks[#tracks + 1] = {
            id = t.id,
            name = t.name or "未知歌曲",
            artist = table.concat(artists, "/"),
            album = al.name or "",
            pic = M.https_url(al.picUrl or ""),
            duration = math.floor((tonumber(t.duration) or 0) / 1000),
            fee = fee,
            is_vip = (fee == 1 or fee == 4),
            source = "netease",
            source_label = "网易",
        }
    end
    local brief = {}
    for i, s in ipairs(tracks) do brief[i] = M.song_brief(s) end
    return {
        id = id,
        name = r.name or ("歌单 " .. id),
        cover = M.https_url(r.coverImgUrl or r.cover or ""),
        desc = M.clean_html_text(r.description or ""),
        playCount = tonumber(r.playCount) or 0,
        trackCount = tonumber(r.trackCount) or #brief,
        creator = (type(r.creator) == "table" and r.creator.nickname) or "",
        tracks = brief,
    }
end

function M.get_recommend_new_songs(limit)
    local body, err = M.http_get("https://music.163.com/api/personalized/newsong", 4 * 1024 * 1024)
    if not body then return nil, err end
    local ok, d = pcall(M.json_decode, body)
    local out = {}
    if ok and type(d) == "table" and type(d.result) == "table" then
        for _, it in ipairs(d.result) do
            local sg = it.song or {}
            local artists = {}
            for _, a in ipairs(sg.artists or sg.ar or {}) do
                if type(a) == "table" and a.name then artists[#artists + 1] = a.name end
            end
            local fee = tonumber(sg.fee) or 0
            out[#out + 1] = {
                id = it.id or sg.id,
                name = it.name or sg.name or "",
                artist = table.concat(artists, "/"),
                pic = M.https_url(it.picUrl or ""),
                duration = math.floor((tonumber(sg.duration) or 0) / 1000),
                fee = fee,
                is_vip = (fee == 1 or fee == 4),
                source = "netease",
                source_label = "网易",
            }
        end
    end
    local brief = {}
    for i = 1, math.min(limit or 12, #out) do brief[i] = M.song_brief(out[i]) end
    return brief
end

function M.get_recommend_playlists(limit)
    local body, err = M.http_get(string.format("https://music.163.com/api/personalized/playlist?limit=%d", limit or 10), 4 * 1024 * 1024)
    if not body then return nil, err end
    local ok, d = pcall(M.json_decode, body)
    local out = {}
    if ok and type(d) == "table" and type(d.result) == "table" then
        for _, p in ipairs(d.result) do
            out[#out + 1] = {
                id = tostring(p.id),
                name = p.name or "推荐歌单",
                cover = M.https_url(p.picUrl or p.coverImgUrl or ""),
                playCount = tonumber(p.playCount) or 0,
                trackCount = tonumber(p.trackCount) or 0,
                tag = p.copywriter or "",
            }
        end
    end
    return out
end

M.OFFICIAL_CHARTS = {
    { id = "3778678", name = "热歌榜" },
    { id = "19723756", name = "飙升榜" },
    { id = "3779629", name = "新歌榜" },
    { id = "2884035", name = "原创榜" },
    { id = "991319590", name = "说唱榜" },
    { id = "1279085138", name = "电音榜" },
    { id = "180106", name = "UK排行榜周榜" },
    { id = "60198", name = "美国Billboard周榜" },
}

function M.get_chart_cards(limit)
    local out = {}
    for i = 1, math.min(limit or 6, #M.OFFICIAL_CHARTS) do
        local c = M.OFFICIAL_CHARTS[i]
        local pl = M.get_playlist_detail(c.id)
        if pl then
            local top3 = {}
            for k = 1, math.min(3, #pl.tracks) do top3[k] = pl.tracks[k].name end
            out[#out + 1] = {
                id = c.id, name = pl.name or c.name, cover = pl.cover,
                playCount = pl.playCount, trackCount = pl.trackCount,
                top = top3, tag = "排行榜",
            }
        end
    end
    return out
end

function M.search_playlists_kw(kw, limit, offset)
    limit = limit or 24
    local url = string.format("https://music.163.com/api/search/get/web?csrf_token=&s=%s&type=1000&offset=%d&total=true&limit=%d",
        M.encode_uri(kw or ""), tonumber(offset) or 0, limit)
    local body, err = M.http_get(url, 4 * 1024 * 1024)
    if not body then return nil, err end
    local ok, d = pcall(M.json_decode, body)
    local out = {}
    if ok and type(d) == "table" and type(d.result) == "table" and type(d.result.playlists) == "table" then
        for _, p in ipairs(d.result.playlists) do
            out[#out + 1] = {
                id = tostring(p.id), name = p.name or "", cover = M.https_url(p.coverImgUrl or ""),
                playCount = tonumber(p.playCount) or 0, trackCount = tonumber(p.trackCount) or 0,
                tag = (p.tags and p.tags[1]) or kw or "精选歌单",
            }
        end
        -- 按播放量从高到低排序，热门优质歌单排在最前
        table.sort(out, function(a, b) return (a.playCount or 0) > (b.playCount or 0) end)
    end
    return out
end

function M.get_playlists_by_cat(cat, offset, limit, kw, prefer_kw)
    -- 场景/心情等口语化分类直接走歌单关键词搜索（避免非官方 cat 返回个人兜底歌单）
    if prefer_kw then
        local s_out = M.search_playlists_kw(kw or cat, (tonumber(limit) or 24) * 2, 0) or {}
        local start_idx = (tonumber(offset) or 0) + 1
        local out = {}
        for i = start_idx, #s_out do out[#out + 1] = s_out[i] end
        if #out > 0 then return out end
    end
    cat = (cat and cat ~= "" and cat ~= "全部") and cat or "全部"
    local url = string.format("https://music.163.com/api/playlist/list?cat=%s&order=hot&offset=%d&limit=%d",
        M.encode_uri(cat), tonumber(offset) or 0, tonumber(limit) or 24)
    local body, err = M.http_get(url, 4 * 1024 * 1024)
    local out = {}
    if body then
        local ok, d = pcall(M.json_decode, body)
        if ok and type(d) == "table" and type(d.playlists) == "table" then
            for _, p in ipairs(d.playlists) do
                out[#out + 1] = {
                    id = tostring(p.id), name = p.name or "", cover = M.https_url(p.coverImgUrl or ""),
                    playCount = tonumber(p.playCount) or 0, trackCount = tonumber(p.trackCount) or 0,
                    tag = cat,
                }
            end
        end
    end
    -- 非官方分类 tag 无结果时，用歌单关键词搜索兜底，保证口语化分类也能出歌单
    if #out == 0 and cat ~= "全部" then
        local s_out = M.search_playlists_kw(kw or cat, limit or 24, offset) or {}
        if #s_out > 0 then return s_out end
    end
    if #out == 0 and not body and err then return nil, err end
    return out
end

-- 收藏夹（独立于安装脚本，卸载时保留）
function M.favs_path()
    return M.lua_dir() .. "/netease_favs.json"
end

function M.load_favs()
    local txt = M.read_file(M.favs_path())
    if not txt or txt == "" then return {} end
    local ok, t = pcall(M.json_decode, txt)
    if ok and type(t) == "table" then return t end
    return {}
end

function M.save_favs(list)
    M.write_file(M.favs_path(), M.json_encode(list or {}))
end

function M.toggle_fav(song)
    local list = M.load_favs()
    local sid = tostring(song.id or "") .. "|" .. tostring(song.source or "") .. "|" .. tostring(song.name or "")
    local found_idx = nil
    for i, it in ipairs(list) do
        local k = tostring(it.id or "") .. "|" .. tostring(it.source or "") .. "|" .. tostring(it.name or "")
        if k == sid or (song.id and tostring(it.id) == tostring(song.id) and it.name == song.name) then
            found_idx = i; break
        end
    end
    if found_idx then
        table.remove(list, found_idx)
        M.save_favs(list)
        return false, list
    else
        table.insert(list, 1, M.song_brief(song))
        M.save_favs(list)
        return true, list
    end
end


-- 用一次批量接口给列表里缺封面的网易歌曲补齐封面（最多前 max_n 首）
function M.fill_songs_pics_batch(list, max_n)
    max_n = max_n or 20
    local ids, map_idx = {}, {}
    for i, s in ipairs(list or {}) do
        if (not s.pic or s.pic == "") and s.id and (s.source == nil or s.source == "netease") and #ids < max_n then
            ids[#ids + 1] = tostring(s.id)
        end
    end
    if #ids == 0 then return list end
    local url = "https://music.163.com/api/song/detail?ids=%5B" .. table.concat(ids, ",") .. "%5D"
    local body = M.http_get(url, 8 * 1024 * 1024)
    if not body then return list end
    local ok, d = pcall(M.json_decode, body)
    if not (ok and type(d) == "table" and type(d.songs) == "table") then return list end
    local pic_by_id = {}
    for _, sg in ipairs(d.songs) do
        local al = sg.album or sg.al or {}
        if sg.id and al.picUrl then pic_by_id[tostring(sg.id)] = al.picUrl end
    end
    for _, s in ipairs(list or {}) do
        if (not s.pic or s.pic == "") and s.id and pic_by_id[tostring(s.id)] then
            s.pic = pic_by_id[tostring(s.id)]
        end
    end
    return list
end

return M
