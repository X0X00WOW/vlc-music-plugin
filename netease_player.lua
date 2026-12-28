--[[
    音乐聚合播放器 —— VLC 插件扩展入口（内嵌播放屏版）
    打开方式：VLC 顶部菜单「视图」->「音乐聚合播放器」
    说明：
      1) 采用标准 trigger 单次触发模式：菜单固定为普通一项，不带勾选勾、不带子菜单箭头；
      2) 点一下菜单：打开音乐播放器（内嵌于 VLC 窗口内）；
      3) 再点一下菜单：收起整个音乐播放屏（恢复 VLC 原版界面，音乐后台继续播）；
         播放屏右上角「收起播放屏」按钮只收起全屏歌词页、回到播放器内选歌/浏览页。
      4) 音乐播放器直接内嵌在 VLC 主窗口里显示，任务栏只有 VLC 一个图标，内置互斥单实例绝不多开。
]]

function descriptor()
    return {
        title = "音乐聚合播放器",
        version = "2.8.1",
        author = "VLC Music Aggregator",
        url = "https://github.com/X0X00WOW/vlc-music-plugin",
        shortdesc = "音乐聚合播放器",
        description = "在 VLC 窗口内直接打开/收起内嵌音乐聚合播放屏：多曲库聚合、36 分类、逐字歌词高亮、滚轮精细调音量。",
        capabilities = { "trigger" }
    }
end

local function toggle_screen()
    local appdata = os.getenv("APPDATA") or ""
    local screen_exe = appdata .. "\\vlc\\lua\\http\\music\\client\\MusicScreen.exe"
    local f = io.open(screen_exe, "rb")
    if not f then
        if vlc and vlc.msg then
            vlc.msg.err("[MusicPlugin] 找不到播放屏组件: " .. screen_exe)
        end
        return false
    end
    f:close()
    os.execute('start "" "' .. screen_exe .. '" /toggle')
    return true
end

function trigger()
    pcall(toggle_screen)
end

-- 兼容入口：若外部以激活方式调用，也走同一套开关逻辑并立即释放扩展，避免残留勾选状态
function activate()
    pcall(function()
        toggle_screen()
        if vlc and vlc.deactivate then pcall(vlc.deactivate) end
    end)
end

function deactivate() end
function close() end
