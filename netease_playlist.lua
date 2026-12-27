--[[
    VLC 音乐插件：网易云歌单导入 (netease_playlist.lua)
    功能：粘贴网易云歌单链接/ID，一键把歌单里的免费歌曲加入 VLC 播放列表；
          内置热歌榜、新歌榜、飙升榜、原创榜快捷按钮。免登录。
    安装位置：%APPDATA%\vlc\lua\extensions\netease_playlist.lua
    使用：VLC 菜单「视图」→「网易云歌单导入」
]]

local PLAYLIST_URL = "https://music.163.com/api/playlist/detail?id=%s"
local OUTER_URL    = "https://music.163.com/song/media/outer/url?id=%s.mp3"
local MAX_IMPORT   = 100

local CHARTS = {
    { name = "热歌榜", id = "3778678" },
    { name = "新歌榜", id = "3779629" },
    { name = "飙升榜", id = "19723756" },
    { name = "原创榜", id = "2884035" },
}

--------------------------------------------------------------------
-- 通用小工具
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

local function trim(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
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
        local chunk = stream:read(16384)
        if not chunk or chunk == "" or chunk == 0 then break end
        chunks[#chunks + 1] = chunk
        total = total + #chunk
        if total > 8 * 1024 * 1024 then break end
    end
    return table.concat(chunks)
end

local function api_playlist(id)
    local body, err = http_get(string.format(PLAYLIST_URL, tostring(id)))
    if not body then return nil, err end
    local ok, data = pcall(json_decode, body)
    if not ok or type(data) ~= "table" then
        return nil, "歌单数据解析失败"
    end
    local r = data.result
    if type(r) ~= "table" then
        return nil, (data.message or data.msg or "未找到该歌单，请检查歌单 ID")
    end
    local tracks = {}
    for _, t in ipairs(r.tracks or {}) do
        local artists = {}
        for _, a in ipairs(t.artists or {}) do
            artists[#artists + 1] = a.name or ""
        end
        tracks[#tracks + 1] = {
            id = t.id,
            name = t.name or "未知歌曲",
            artist = table.concat(artists, "/"),
            fee = t.fee or 0,
        }
    end
    return {
        name = r.name or ("歌单 " .. tostring(id)),
        tracks = tracks,
        track_count = r.trackCount or #tracks,
    }
end

--------------------------------------------------------------------
-- VLC 扩展界面
--------------------------------------------------------------------
local dlg
local id_box
local status_label
local busy = false

local function set_status(msg)
    if status_label then status_label:set_text(msg) end
    if dlg then dlg:update() end
end

local function import_playlist(id)
    if busy then return end
    busy = true
    set_status("正在读取歌单 " .. tostring(id) .. " …")
    local ok, err = pcall(function()
        local pl, e = api_playlist(id)
        if not pl then
            set_status("读取失败：" .. tostring(e))
            return
        end
        local items = {}
        local skipped_vip = 0
        local skipped_limit = 0
        for _, t in ipairs(pl.tracks) do
            if t.id and t.fee ~= 1 and t.fee ~= 4 then
                if #items < MAX_IMPORT then
                    items[#items + 1] = {
                        path = string.format(OUTER_URL, tostring(t.id)),
                        name = t.name .. " - " .. t.artist,
                    }
                else
                    skipped_limit = skipped_limit + 1
                end
            else
                skipped_vip = skipped_vip + 1
            end
        end
        if #items == 0 then
            set_status("歌单《" .. pl.name .. "》里没有可直接播放的免费歌曲")
            return
        end
        local added = 0
        local ok_b, nb = pcall(function() return vlc.playlist.enqueue(items) end)
        if ok_b and tonumber(nb) then
            added = tonumber(nb)
        else
            for _, it in ipairs(items) do
                local ok1, n1 = pcall(function() return vlc.playlist.enqueue({ it }) end)
                if ok1 and tonumber(n1) then added = added + tonumber(n1) end
            end
        end
        local msg = string.format("已加入 %d 首到播放列表：《%s》", added, pl.name)
        local notes = {}
        if skipped_vip > 0 then notes[#notes + 1] = "跳过 VIP/付费 " .. skipped_vip .. " 首" end
        if skipped_limit > 0 then notes[#notes + 1] = "超出上限未加入 " .. skipped_limit .. " 首" end
        if #notes > 0 then msg = msg .. "（" .. table.concat(notes, "，") .. "）" end
        set_status(msg)
    end)
    busy = false
    if not ok then
        set_status("导入出错：" .. tostring(err))
    end
end

function descriptor()
    return {
        title = "网易云歌单导入",
        version = "1.0",
        author = "Doubao",
        shortdesc = "导入网易云歌单/榜单到播放列表",
        description = "粘贴网易云歌单链接或 ID，把歌单里的免费歌曲批量加入 VLC 播放列表；也支持热歌榜、新歌榜、飙升榜、原创榜一键导入。",
        capabilities = {}
    }
end

function activate()
    busy = false
    dlg = vlc.dialog("网易云歌单导入")
    dlg:add_label("粘贴网易云歌单链接/ID，把免费歌曲加入播放列表（免登录，VIP/付费会跳过）", 1, 1, 6, 1)
    id_box = dlg:add_text_input("", 1, 2, 4, 1)
    dlg:add_button("导入歌单", wrap_btn("click_import", click_import), 5, 2, 2, 1)
    dlg:add_label("热门榜单快捷导入（每个榜单最多加入 " .. MAX_IMPORT .. " 首）：", 1, 3, 6, 1)
    dlg:add_button(CHARTS[1].name, wrap_btn("click_chart1", click_chart1), 1, 4, 1, 1)
    dlg:add_button(CHARTS[2].name, wrap_btn("click_chart2", click_chart2), 2, 4, 1, 1)
    dlg:add_button(CHARTS[3].name, wrap_btn("click_chart3", click_chart3), 3, 4, 1, 1)
    dlg:add_button(CHARTS[4].name, wrap_btn("click_chart4", click_chart4), 4, 4, 1, 1)
    dlg:add_button("关闭", wrap_btn("click_close", click_close), 5, 4, 2, 1)
    status_label = dlg:add_label("就绪：输入歌单后点“导入歌单”，或直接点榜单按钮", 1, 5, 6, 1)
    dlg:show()
end

function click_import()
    if not dlg or busy then return end
    local raw = trim(id_box:get_text())
    if raw == "" then
        set_status("请先输入歌单链接或数字 ID")
        return
    end
    local id
    if raw:match("^%d+$") then
        id = raw
    else
        id = raw:match("[?&]id=(%d+)") or raw:match("/playlist/(%d+)") or raw:match("(%d+)")
    end
    if not id then
        set_status("无法识别歌单 ID，请输入数字 ID 或完整歌单链接")
        return
    end
    import_playlist(id)
end

function click_chart1() import_playlist(CHARTS[1].id) end
function click_chart2() import_playlist(CHARTS[2].id) end
function click_chart3() import_playlist(CHARTS[3].id) end
function click_chart4() import_playlist(CHARTS[4].id) end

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
    id_box = nil
    status_label = nil
    busy = false
    vlc.deactivate()
end

function deactivate()
    if dlg then
        local d = dlg
        dlg = nil
        pcall(d.delete, d)
    end
    id_box = nil
    status_label = nil
    busy = false
end