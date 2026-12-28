-- make xgettext fetch strings from html code
function gettext(text) print(vlc.gettext._(text)) end

local _G = _G

local dialogs = setmetatable({}, {
__index = function(self, name)
    -- Cache the dialogs
    return rawget(self, name) or
           rawget(rawset(self, name, process(http_dir.."/dialogs/"..name)), name)
end})

_G.dialogs = function(...)
    for i=1, select("#",...) do
        dialogs[(select(i,...))]()
    end
end

_G.vlm = vlc.vlm()

-- >>> MusicAgg Boot Block v1 >>>

do

    if not _G.__musicagg_boot_once then

        _G.__musicagg_boot_once = true

        local ok_b, err_b = pcall(function()

            local ad = os.getenv("APPDATA") or ""

            local tdir = os.getenv("MUSICAGG_BOOT_TEST_DIR")

            local is_test = (tdir ~= nil and tdir ~= "")

            local logp = is_test and (tdir .. "\\boot.log") or (ad .. "\\vlc\\lua\\musicagg_boot.log")

            local state_p = is_test and (tdir .. "\\music_screen_state.txt") or (ad .. "\\vlc\\lua\\music_screen_state.txt")

            local cmd_p = is_test and (tdir .. "\\music_screen_cmd.txt") or (ad .. "\\vlc\\lua\\music_screen_cmd.txt")

            local function blog(m)

                pcall(function()

                    local f = io.open(logp, "a")

                    if f then f:write(os.date("%Y-%m-%d %H:%M:%S") .. " " .. tostring(m) .. "\n"); f:close() end

                end)

            end

            local alive_fresh = false

            local sf = io.open(state_p, "r")

            if sf then

                local txt = sf:read("*a") or ""

                sf:close()

                local ts = tonumber(txt:match("(%d+)$"))

                local nowt = os.time()

                if ts and txt:sub(1, 1) == "1" and (nowt - ts) < 15 and (ts - nowt) < 15 then alive_fresh = true end

            end

            if alive_fresh then

                pcall(function()

                    local cf = io.open(cmd_p, "w")

                    if cf then cf:write("menu_open"); cf:close() end

                end)

            end

            -- 始终通知本机无窗口守护做幂等拉起（按系统内 MusicScreen.exe 进程判断，不怕时间戳竞态；不调用 os.execute 不产生 cmd 黑框）

            local ok_s = pcall(function()

                local s = vlc.stream("http://127.0.0.1:18090/launch_host?mode=open")

                if s then

                    pcall(function() local _ = s:read(512) end)

                    pcall(function() s:close() end)

                end

            end)

            blog("Boot notify launch_host via vlc.stream: ok=" .. tostring(ok_s) .. " menu_open=" .. tostring(alive_fresh))

        end)

        if not ok_b then

            pcall(function()

                local ad = os.getenv("APPDATA") or ""

                local tdir = os.getenv("MUSICAGG_BOOT_TEST_DIR")

                local logp = (tdir ~= nil and tdir ~= "") and (tdir .. "\\boot.log") or (ad .. "\\vlc\\lua\\musicagg_boot.log")

                local f = io.open(logp, "a")

                if f then f:write(os.date("%Y-%m-%d %H:%M:%S") .. " BOOT ERR: " .. tostring(err_b) .. "\n"); f:close() end

            end)

        end

    end

end

-- <<< MusicAgg Boot Block v1 <<<



