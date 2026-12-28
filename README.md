# 音乐聚合播放器（VLC 原版一体内嵌 · YesPlayMusic 风格）

在 **VLC 主窗口内部**直接嵌入深蓝 YesPlayMusic 风的全能音乐播放屏：聚合多源搜索、分类歌单、官方榜单、本地音乐（含 MP4 音轨与专辑墙）、逐字卡拉OK高亮歌词、多源优先级与自定义接口、配置导入导出。

**本版核心形态（v5.0.0）**：
- **原版 VLC 一体内嵌**：双击原版 VLC 图标自动内嵌打开，不生成桌面快捷方式、不占独立任务栏图标；
- **一体生命周期**：收起只隐藏当前会话界面（音乐照放），关闭 VLC 时 `MusicScreen.exe` 与其全部 WebView2 子进程**同步彻底退出**；
- **缩放与性能修复 v4**：外框即时跟随 + 内层合并推送（拖拽时自动关毛玻璃动画），纯静止柔光背景，空闲 CPU 占用接近 0；
- **首页「推荐新歌」刷新按钮**：一键换一批新歌（排除当前展示批次），点击卡片与「播放全部」严格对应新列表；405px 极窄窗口自动 2 列不裁切；
- **彩蛋规则**：仅左上角红色音符 Logo 触发（第 3 下播报神经音色文案，无提醒气泡）；「晚上好」问候小字按日期/节日动态更新；世界时钟无「+」、精确到秒。

---

## 🚀 一键安装 / 一键卸载（点一下直接下载，双击即完成）

> **最省事方式（推荐）**：下载下面这一个文件，双击运行，自动联网拉取最新完整包并完成全部配置，**无需手动解压**：

### [⬇️ 点击下载：一键自动安装（install-auto.cmd）](https://github.com/X0X00WOW/vlc-music-plugin/releases/latest/download/install-auto.cmd)

| 离线完整包（右键「全部解压缩」后双击 `一键安装VLC音乐插件.cmd`） | 一键卸载 |
| --- | --- |
| [📦 下载完整一键安装包 VLC-Music-Plugin.zip](https://github.com/X0X00WOW/vlc-music-plugin/releases/latest/download/VLC-Music-Plugin.zip) | [🗑️ 下载一键卸载脚本 uninstall.cmd](https://github.com/X0X00WOW/vlc-music-plugin/releases/latest/download/uninstall.cmd) |

**离线包极简 3 步**：
1. 点上面的 ZIP 链接下载，**右键 → 全部解压缩**（解压后得到一个 `VLC音乐插件` 文件夹，文件不会散一地）；
2. 进入文件夹，双击 **`一键安装VLC音乐插件.cmd`**，按回车等待完成；
3. **直接双击你原来的「VLC media player」图标**，播放器自动内嵌进 VLC 窗口！也可按 **`Ctrl + Alt + M`** 或点 **`视图 → 音乐聚合播放器`**。若从旧版升级后顶部菜单样式未刷新，在 VLC 里点一次 **`工具 → 插件和扩展 → 重新加载扩展`** 即可（音乐不中断）。

> **国内直连 GitHub 慢时**：也可下载仓库源码包 [main.zip](https://github.com/X0X00WOW/vlc-music-plugin/archive/refs/heads/main.zip)（内含完整运行文件与一键脚本），解压后同样双击 `一键安装VLC音乐插件.cmd`。

### 安装器自动做了什么
- 自动检测并部署 WebView2 Runtime（缺失时自动下载微软官方运行库）；
- 按现行结构安装到 `%APPDATA%\vlc\lua\`：`modules\netease_lib.lua`、`netease_api.lua`，`extensions\netease_player.lua`，`http\music\index.html` 与完整 `api.json`，`http\music\client\`；
- 将「自动内嵌启动块」**幂等合并**进 `http\custom.lua`（保留你原有的 `custom.lua` 其它内容）；
- 配置 `vlcrc` 仅监听 `127.0.0.1` 带密码的本地 HTTP（自动备份原 `vlcrc`）；
- 自动配置本地神经语音朗读与拉起守护（注册表 `Run\VLCMusicNeuralTTS`，静默 `pythonw` 运行；若系统无 Python 会自动安装官方 Python 并匹配安装 `edge-tts`，失败也不影响听歌——彩蛋会自动使用在线语音兜底）；
- **绝不创建桌面快捷方式，绝不设置开机后台常驻播放器窗口**。

---

## 🎛️ 使用与开关规则

- **打开**：双击原版 VLC（HTTP 接口启动后自动拉起并内嵌）。也可以点 VLC 顶部 **`视图` → `音乐聚合播放器`**（带对号 ✓ 状态联动）。
- **收起**：点菜单项取消对号、按 `Ctrl+Alt+M` 切换、或短按 `Esc` 逐层返回——只收起当前会话界面，**音乐继续播放**。
- **快捷键**（默认，均可在「设置 → 全局快捷键」里点击录制修改）：
  - `Ctrl+Alt+M`：展开 / 收起切换
  - `Ctrl+Alt+O`：进入 / 唤回播放屏
  - `Ctrl+Alt+H`：仅收起回 VLC
  - 长按 `Esc` 满 1 秒出现提示，继续按住满 3 秒离开播放屏、满 5 秒关闭整个 VLC 与播放器
- **播放器内**：空格 播放/暂停；`←`/`→` 快退快进；`↑`/`↓` 音量；`M` 静音；`F` 全屏播放页；`Q` 队列。

---

## 🗑️ 一键卸载

双击 **`一键卸载VLC音乐插件.cmd`** 或 **`uninstall.cmd`**：
- 结束后台内嵌宿主、它的 WebView2 内核与本地神经语音守护进程，删除开机自启项 `VLCMusicNeuralTTS`；
- 从 `http\custom.lua` 精准移除本插件启动块（**保留你原有的 `custom.lua` 内容**），删除插件模块、扩展与页面；
- 还原 `vlcrc` 中本插件写入的本地 HTTP 配置；
- **保留**你的收藏 `netease_favs.json`、自定义音源 `netease_sources.json` 与快捷键配置 `music_hotkeys.json`。

---

## 📂 仓库目录结构（`main` 与最新 Release 保持一致）

| 路径 | 说明 |
| --- | --- |
| `music/index.html` | 最新版播放屏前端（含推荐新歌刷新、窄屏自适应、性能与缩放优化、彩蛋规则） |
| `music/api.json` | 完整 VLC Lua HTTP 后端模板（路由、TTS 代理、彩蛋内容源、模块热重载） |
| `modules/netease_api.lua` | 后端接口模块（含 `home_new_refresh` 换一批新歌接口） |
| `modules/netease_lib.lua` | 多源聚合共享核心库 |
| `extensions/netease_player.lua` | 「视图 → 音乐聚合播放器」单一对号菜单扩展 |
| `custom.lua` | VLC 自动内嵌引导模板（含 Boot Block） |
| `client/MusicScreen.cs` / `client/MusicScreen.exe` | 内嵌宿主源码与预编译产物（v4 缩放修复 + 一体生命周期） |
| `client/neural_tts_server.py` | 本地神经音色与拉起守护服务（仅监听 127.0.0.1:18090） |

## 📸 界面预览
| 内嵌于 VLC 主窗口 | 全屏歌词 | 极窄窗口 2 列自适应 |
| --- | --- | --- |
| ![内嵌播放屏](screenshots/plugin-window.png) | ![全屏歌词](screenshots/now-playing.png) | ![窄屏自适应](screenshots/narrow-405-refresh.png) |

## 📄 版权与合规说明
- 本项目仅为 VLC 的聚合播放前端与界面插件，**不破解任何 VIP 或付费墙**，仅检索与播放公开可免费获取的音源与接口；
- 请尊重音乐版权，支持正版音乐；本地文件解析仅处理用户自己电脑上的合法文件。
