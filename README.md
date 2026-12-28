# 🎵 VLC 音乐聚合播放器（内嵌于 VLC 窗口的插件扩展）

这是一个 **VLC 的插件扩展**：安装后从 VLC 顶部菜单 **「视图」→「音乐聚合播放器」** 打开，音乐播放器会**直接嵌在 VLC 窗口里面显示**（保留 VLC 顶部菜单栏，下面铺满 YesPlayMusic 风格的深蓝音乐播放屏），**不是独立软件，不弹浏览器网页**。

![播放器嵌入 VLC 窗口实拍效果](screenshots/plugin-window.png)

## ✨ 产品形态与使用方式

- **真正内嵌在 VLC 窗口里，不是独立软件**：
  - 播放器直接铺满 VLC 主窗口的内容区域，打开 VLC 看到的就是音乐播放器，鼠标悬停在任务栏 VLC 图标上的预览缩略图里显示的也是它（不再是一堆锥桶图标列表）。
  - **任务栏只有 VLC 一个橙锥桶图标**，绝不单独冒出音符软件图标。
- **菜单开关切换，绝不多开**（扩展 v2.8.1 起采用标准 `trigger` 单次触发模式）：
  - 「视图」菜单里固定显示普通一项 **「音乐聚合播放器」**（**不带 ✓ 勾选勾、不带 ▸ 子菜单箭头**）。
  - 点一下菜单「视图 → 音乐聚合播放器」→ 打开播放器；再点一下 → 收起播放器、恢复 VLC 原版界面。
  - 播放屏右上角的 **「收起播放屏」** 按钮只收起全屏歌词页，**回到播放器里的选歌/搜索/分类页**（不会退回 VLC 原版界面，音乐继续播）；想停止声音点底部播放胶囊的暂停。
  - 内置互斥单实例，连续点多少次菜单都不会叠出多个窗口。
  - *提示：若你电脑里装过旧版插件，覆盖安装后请**完整退出并重启一次 VLC**，让菜单样式刷新为无勾选的新样式；当前若菜单显示带 ✓ 的长名字，点旁边「收起播放屏」即可收起，重启后自动恢复为干净的「音乐聚合播放器」。*
- **窗口大小与布局自适应**：
  - 直接拖动 VLC 窗口任意边缘缩放、最大化或还原，里面的播放屏、封面和歌词布局实时跟着自适应铺满。
  - 最小化 VLC 时，整个播放器作为一个整体收进任务栏唯一的 VLC 图标里（音乐照常在后台播）；点一下任务栏 VLC 图标即可恢复。
- **不自动打扰**：采用纯 `{"menu"}` 菜单型扩展，VLC 启动时不会自动弹窗，只有你主动点菜单才打开。

## 🎛️ 功能特性

- **多曲库聚合与音源**：
  - 网易云音乐、酷我音乐免费直连播放；QQ 曲库、酷狗曲库扩充搜索（遇到 VIP/版权曲目不绕过付费墙，自动跨源匹配酷我/网易同名**免费完整版**替补播放）。
  - 支持按指定曲库搜索、自定义解析接口、本地音乐目录与手动补充音乐源。
- **36 项彩色图标分类歌单**：
  - 三组各 12 项：**语种曲风**（华语、粤语、欧美、日语、韩语、轻音乐、古典、电子、国风、说唱、摇滚、民谣）、**场景生活**（通勤、运动、学习专注、小酒馆微醺、打游戏、驾车、KTV、咖啡午后…）、**心情情绪**（深夜 EMO、治愈系、浪漫情歌、甜美女声、怀旧老歌、助眠…）。
  - 场景与心情分类按「关键词 + 播放量降序」精选热门歌单，切题不歪楼。
- **歌词与封面**：
  - **逐字逐句卡拉 OK 高亮**（锚点时钟消除延迟与回跳），支持 `-0.5s / +0.5s` 微调、鼠标悬停歌词滚轮自然方向浏览、点击任意歌词跳转播放。
  - 搜索列表、播放页与 VLC 原生播放列表自动补齐专辑封面。
- **超精细音量调节**：
  - 鼠标悬停在音量图标/进度条上滚动滚轮，按 **VLC 最小物理刻度（1/256 ≈ 0.39%）** 步进微调，音量数字实时显示到 **0.1% 精度**（如 `17.6% → 17.2%`），不跳变、不回弹。

## ⬇️ 文件下载（GitHub Release v2.0.0）

| 文件 | 说明 | 直链 |
| --- | --- | --- |
| 📦 完整离线安装包 ZIP | 包含全部插件文件与 `client/` 播放屏组件，**推荐下载** | [VLC-Music-Player-v2.0.0.zip](https://github.com/X0X00WOW/vlc-music-plugin/releases/download/v2.0.0/VLC-Music-Player-v2.0.0.zip) |
| ⚡ 一键联网安装脚本 | 只需下载这一个文件双击，自动拉取 GitHub 最新包安装 | [install-online.cmd](https://github.com/X0X00WOW/vlc-music-plugin/releases/download/v2.0.0/install-online.cmd) |
| 📁 本地离线安装脚本 | 需配合 ZIP 完整解压后使用（与包内「一键安装VLC音乐插件.cmd」相同） | [install-offline.cmd](https://github.com/X0X00WOW/vlc-music-plugin/releases/download/v2.0.0/install-offline.cmd) |
| 🗑️ 一键卸载脚本 | 清理全部插件文件（含 `client/`）并还原 VLC 配置 | [uninstall.cmd](https://github.com/X0X00WOW/vlc-music-plugin/releases/download/v2.0.0/uninstall.cmd) |

> 仓库根目录的文件为**平铺存放**（没有外层 `VLC音乐插件/` 子文件夹），与 ZIP 包解压后的内容一致。中文 `.cmd` 与 Release 英文 `.cmd` 功能对应：`install-online.cmd` = `一键自动安装.cmd`，`install-offline.cmd` = `一键安装VLC音乐插件.cmd`，`uninstall.cmd` = `一键卸载VLC音乐插件.cmd`。

## 🚀 一键安装三步走

1. **下载**：点上方 `VLC-Music-Player-v2.0.0.zip` 下载并**完整解压**（或者直接下载 `install-online.cmd` 联网脚本单文件）。
2. **安装**：
   - 联网一键安装：双击 **`一键自动安装.cmd`**（或 `install-online.cmd`）；
   - 本地离线安装：解压 ZIP 后双击 **`一键安装VLC音乐插件.cmd`**（或 `install-offline.cmd`）。
3. **重启 VLC 使用**：安装完成后**完全退出并重新打开 VLC**（确保菜单加载新插件），点击顶部菜单 **「视图」→「音乐聚合播放器」**，播放器就会直接出现在 VLC 窗口里面。

## 📁 文件说明（每个文件是干什么的）

> **不需要手动双击 `MusicScreen.exe`**，它由 VLC 菜单自动调用；也不要把它复制到桌面当软件用。

```text
（解压后的文件，与仓库根目录平铺一致）
├── 一键自动安装.cmd                     # 联网下载 GitHub 最新 main 包并安装
├── 一键安装VLC音乐插件.cmd               # 用当前解压目录里的文件离线安装
├── 一键卸载VLC音乐插件.cmd               # 卸载插件并还原 VLC 配置
├── netease_player.lua                   # VLC 菜单扩展入口 v2.8.1（trigger 单次触发，负责「视图 -> 音乐聚合播放器」开关）
├── netease_lib.lua                      # 共享核心库（多曲库搜索、歌词解析、跨源免费完整版匹配）
├── netease_api.lua                      # 后端 HTTP 接口模块（播放控制、队列、0.39% 精确音量刻度）
├── music_player.html                    # 播放屏前端页面（安装后部署为 VLC http/music/index.html）
├── README.md                            # 本说明文档
├── screenshots/                         # 效果截图（插件内嵌实拍、分类页、歌词页等）
└── client/                              # 嵌入 VLC 的播放屏宿主组件（由菜单自动调用，勿手动移动）
    ├── MusicScreen.exe                  # 把 WebView2 嵌入 VLC 主窗口客户区的窗口宿主（单实例互斥）
    ├── Microsoft.Web.WebView2.Core.dll  # WebView2 运行库封装（核心）
    ├── Microsoft.Web.WebView2.WinForms.dll # WebView2 WinForms 控件封装
    ├── WebView2Loader.dll               # WebView2 原生加载器
    └── app.ico                          # 组件图标资源
```

### 安装后文件在电脑上的位置（供排查参考）
- 菜单入口：`%APPDATA%\vlc\lua\extensions\netease_player.lua`
- 核心与接口库：`%APPDATA%\vlc\lua\modules\netease_lib.lua`、`netease_api.lua`
- 前端页面与宿主：`%APPDATA%\vlc\lua\http\music\index.html` 以及同目录下 `client\` 文件夹

## 🗑️ 卸载方法
双击包内 **`一键卸载VLC音乐插件.cmd`**（或 Release 里的 `uninstall.cmd`），会自动清理全部插件文件（含 `client/` 播放屏组件）并还原 VLC 配置，重启 VLC 即可。

## ⚖️ 版权声明
本插件仅供学习与技术交流，不存储音频文件，不破解或绕过任何 VIP/版权付费机制；遇受限曲目仅自动匹配其他曲库公开免费完整版本。请支持正版音乐。

## 环境要求
- Windows 10 / 11（系统自带 Edge WebView2 Runtime；若没有，安装脚本环境或微软官网装一下 WebView2 运行时即可）
- VLC media player 3.0.x（64 位推荐），本地 HTTP 接口由一键安装脚本自动配置（仅监听 127.0.0.1 并设密码保护）
