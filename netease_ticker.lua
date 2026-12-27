--[[
    VLC 音乐插件：歌词逐句滚动的心跳定时器 (netease_ticker.lua)
    安装位置：%APPDATA%\vlc\lua\intf\netease_ticker.lua
    启用方式：vlcrc 中设置
        extraintf=luaintf
        lua-intf=netease_ticker
    说明：VLC 3.0 的 Lua 扩展里没有定时器，也没有 var 回调；
          本脚本作为额外的 Lua 接口随 VLC 启动，每 0.25 秒检查一次歌词窗口的心跳文件，
          心跳新鲜时改一次当前媒体元数据，触发歌词扩展的 meta_changed 回调刷新逐句高亮。
          歌词窗口关闭后心跳停止，本脚本自动静默，不触发任何事件。
]]

local TICK_US = 250000   -- 0.25 秒（微秒）
local TEMP = os.getenv("TEMP") or "."
local HB_PATH = TEMP .. "\\netease_lyrics.heartbeat"
local seq = 0

local function read_stamp()
    local f = io.open(HB_PATH, "r")
    if not f then return nil end
    local ok, data = pcall(function() return f:read("*a") end)
    f:close()
    if not ok or not data then return nil end
    return tonumber(data:match("%d+"))
end

while true do
    -- vlc.misc 只在 Lua 接口环境里加载：mwait 会真正挂起线程，几乎不占 CPU
    vlc.misc.mwait(vlc.misc.mdate() + TICK_US)

    -- 读取心跳失败不应让定时器退出，所以包一层 pcall
    pcall(function()
        local stamp = read_stamp()
        if stamp and (os.time() - stamp) <= 2 then
            local item = vlc.input.item()
            if item then
                seq = seq + 1
                -- 用不显眼的 setting 元数据做心跳，只触发 meta_changed，不改标题/歌手/专辑
                item:set_meta("setting", "netease_lyrics_tick_" .. seq)
            end
        end
    end)
end