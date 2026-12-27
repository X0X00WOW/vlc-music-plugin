--[[
    音乐聚合播放器 —— VLC 插件扩展入口（内嵌播放屏版）
    打开方式：VLC 顶部菜单「视图」->「音乐聚合播放器」
    说明：
      1) 纯 {"menu"} 扩展，不弹网页、不弹对话框；
      2) 音乐聚合播放器直接内嵌在 VLC 主窗口里显示（保留顶部菜单栏），任务栏只有 VLC 一个图标；
      3) 再点一次菜单（或点播放屏右上角「收起播放屏」）即可收起，恢复原版界面；
      4) 内置互斥单实例，重复打开绝不多开。
]]

function descriptor()
    return {
        title = "音乐聚合播放器",
        version = "2.7.0",
        author = "VLC Music Aggregator",
        url = "https://github.com/X0X00WOW/vlc-music-plugin",
        shortdesc = "开关内嵌于 VLC 的音乐聚合播放器",
        description = "在 VLC 窗口内直接打开音乐聚合播放屏：多曲库聚合、36 分类、逐字歌词高亮、滚轮精细调音量。",
        capabilities = {"menu"}
    }
end

local function toggle_screen()
    local appdata = os.getenv("APPDATA") or ""
    local screen_exe = appdata .. "\\vlc\\lua\\http\\music\\client\\MusicScreen.exe"
    local f = io.open(screen_exe, "rb")
    if not f then return end
    f:close()
    pcall(function()
        os.execute('start "" "' .. screen_exe .. '" /toggle')
    end)
end

function activate()
    pcall(toggle_screen)
end

function deactivate() end
function close() end