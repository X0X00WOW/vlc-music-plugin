# 音乐聚合播放器

用于 Windows VLC 的音乐聚合播放扩展，在 VLC 内提供多源搜索、歌单与榜单、逐字歌词高亮、本地音乐库、自定义音源接口、快捷键配置与配置导入导出。

当前版本：`v5.0.0` ｜ [查看版本说明与全部发布文件](https://github.com/X0X00WOW/vlc-music-plugin/releases/latest)

---

## 一键安装 / 卸载

普通使用只需要下面 3 个链接：

| 用途 | 下载 | 用法 |
| --- | --- | --- |
| **联网一键安装（推荐）** | [下载 install-auto.cmd](https://github.com/X0X00WOW/vlc-music-plugin/releases/latest/download/install-auto.cmd) | 下载后直接双击运行，自动拉取最新完整包并装好，无需手动解压 |
| **离线完整安装包** | [下载 VLC-Music-Plugin.zip](https://github.com/X0X00WOW/vlc-music-plugin/releases/latest/download/VLC-Music-Plugin.zip) | 右键「全部解压缩」，进入文件夹双击 `一键安装VLC音乐插件.cmd` |
| **一键卸载** | [下载 uninstall.cmd](https://github.com/X0X00WOW/vlc-music-plugin/releases/latest/download/uninstall.cmd) | 下载后直接双击运行（离线包内也自带 `一键卸载VLC音乐插件.cmd`） |

**离线包安装步骤**：
1. 下载 `VLC-Music-Plugin.zip` 后右键「全部解压缩」（解压出一个完整的 `VLC音乐插件` 文件夹）；
2. 双击文件夹内的 `一键安装VLC音乐插件.cmd`，等待提示安装完成；
3. 双击你原来的「VLC media player」图标即可打开播放器；也可按 `Ctrl + Alt + M` 或点 VLC 顶部「视图 → 音乐聚合播放器」。

补充说明：
- 如果下载 GitHub Release 较慢，也可以下载源码包 [main.zip](https://github.com/X0X00WOW/vlc-music-plugin/archive/refs/heads/main.zip)，解压后同样双击 `一键安装VLC音乐插件.cmd`。
- 从旧版覆盖升级后，若顶部「视图」菜单项未刷新，在 VLC 点一次「工具 → 插件和扩展 → 重新加载扩展」即可，不需要重启播放中的音乐。

**安装器会自动处理**：
- 部署播放所需模块、扩展、页面与后端模板到 `%APPDATA%\vlc\lua\`；
- 将自动启动引导合并进 VLC 的 `http\custom.lua`（保留原有其它内容），并配置 `vlcrc` 本地 HTTP（仅监听 `127.0.0.1` 并带密码，自动备份原配置）；
- 检测并安装 WebView2 Runtime（缺失时通过微软官方安装程序补齐），配置本地神经语音服务用于彩蛋文案朗读（不可用时自动回退到在线语音，不影响听歌）；
- 不创建桌面快捷方式，不设置开机后台常驻播放器窗口。

---

## 功能与使用说明

- **推荐新歌**：首页「推荐新歌」右上角提供「刷新」按钮，点击换一批新歌（自动排除当前展示的歌曲）；点击卡片或「播放全部」播放的都是当前显示的这批歌。窗口拉窄时卡片自动切换为 2 列显示。
- **音乐来源与歌单**：支持多源搜索与播放优先级设置、自定义接口添加、分类歌单、官方榜单、本地音乐扫描（含 MP4 音轨、专辑/歌手/封面/时长元数据与专辑墙）以及配置导入导出。
- **歌词与歌词同步**：逐句滚动高亮歌词，支持带逐字时间戳歌词的卡拉 OK 逐字高亮与尾迹效果，可在设置中调整歌词偏移。
- **打开与收起**：双击原版 VLC 即可在窗口内打开播放页；收起只隐藏当前播放界面，音乐继续播放；关闭 VLC 时播放器宿主与其 WebView2 子进程会一起退出，不留后台残留。

### 默认快捷键（可在设置里点击录制修改）

| 按键 | 功能 |
| --- | --- |
| `Ctrl + Alt + M` | 展开 / 收起切换 |
| `Ctrl + Alt + O` | 进入 / 唤回播放屏 |
| `Ctrl + Alt + H` | 收起回到 VLC |
| `Esc`（短按） | 逐级返回 / 收起当前页 |
| `Esc`（长按） | 满 1 秒显示提示，继续按住满 3 秒离开播放屏、满 5 秒关闭整个 VLC |
| 空格 / `←` `→` / `↑` `↓` / `M` / `F` / `Q` | 播放暂停 / 快退快进 / 音量 / 静音 / 全屏播放页 / 播放队列 |

---

## 卸载说明

双击 `一键卸载VLC音乐插件.cmd` 或单独下载的 `uninstall.cmd`：
- 停止内嵌播放器宿主、相关 WebView2 进程与本地语音守护进程，并移除其开机自启项；
- 从 `custom.lua` 移除本插件启动块并还原 `vlcrc` 中本插件写入的 HTTP 设置；
- **会保留**你的收藏（`netease_favs.json`）、自定义音源（`netease_sources.json`）与快捷键配置（`music_hotkeys.json`），方便以后重装继续使用。

---

## 仓库目录结构

| 路径 | 说明 |
| --- | --- |
| `music/index.html` | 播放器前端页面 |
| `music/api.json` | VLC Lua HTTP 后端路由模板 |
| `modules/netease_api.lua`、`modules/netease_lib.lua` | 后端接口与多源聚合核心库 |
| `extensions/netease_player.lua` | 「视图 → 音乐聚合播放器」菜单扩展 |
| `custom.lua`、`http_index.html` | 自动启动引导与本地 HTTP 入口跳转模板 |
| `client/` | 宿主程序源码与可执行文件、WebView2 依赖、本地语音服务脚本与依赖库 |
| `一键安装VLC音乐插件.cmd` 等 `.cmd` | 一键安装、自动安装与一键卸载脚本（仓库根目录与 Release 提供同一套入口） |
| `screenshots/` | 界面截图 |

## 界面预览

| 内嵌于 VLC 主窗口 | 首页与推荐新歌 | 全屏歌词 |
| --- | --- | --- |
| ![内嵌播放屏](screenshots/plugin-window.png) | ![首页](screenshots/home.png) | ![全屏歌词](screenshots/now-playing.png) |

窄窗口下的两列自适应与「推荐新歌」刷新入口：

![窄窗口自适应与推荐新歌刷新](screenshots/narrow-405-refresh.png)

## 版权与合规说明

- 本项目是 VLC 的播放界面与聚合管理扩展，**不破解任何 VIP 或付费墙**，仅检索与播放公开可免费获取的音源与接口；
- 请尊重音乐版权，支持正版音乐；本地音乐功能仅处理用户自己电脑上的文件。
