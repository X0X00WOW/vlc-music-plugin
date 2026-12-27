# VLC 音乐聚合播放器（YesPlayMusic 风专属播放屏 · 逐句滚动歌词）

适用环境：**Windows + VLC 3.x**（已在 **VLC 3.0.24** 实机验证，兼容 VLC 自带 Lua 5.1）。  
**完全免登录、不读 Cookie、不破解 VIP 付费墙**，只使用公开免费接口、免费音源和你自己提供的合法接口/本地文件。

以前分散的 5 个菜单扩展（搜索、歌词、歌单、来源管理、卸载）现已**合并成 1 个聚合入口「音乐聚合播放器」**，并配备一块专门优化的 **YesPlayMusic 风格全屏播放屏幕**：推荐新歌、分类歌单、大封面、逐句滚动高亮歌词、播放队列、音乐来源与接口管理全部集中在一个漂亮界面里。

---

## 📥 一键下载与安装（点下面链接直接下载文件，推荐第 1 个）

### 🚀 1. 一键自动安装（最省事，只下载 1 个文件）

**👉 [点这里直接下载「一键自动安装」脚本（install-online.cmd）](https://github.com/X0X00WOW/vlc-music-plugin/releases/download/v2.0.0/install-online.cmd)**

1. 点上面链接，浏览器**直接下载** `install-online.cmd`（无需解压，文件名不影响使用）；
2. **双击运行**（若 Windows SmartScreen 弹蓝色提示，点「更多信息」→「仍要运行」）；
3. 脚本会自动下载最新插件包、自动合并清理旧版 5 个分散插件、自动写好配置；
4. 完成后**重新打开 VLC**，点顶部菜单 **「视图」→「音乐聚合播放器」**，专属播放屏就会弹出！

### 📦 2. 完整 ZIP 安装包（离线本地安装，内含中文名一键脚本）

**👉 [点这里直接下载完整安装包 VLC-Music-Player-v2.0.0.zip](https://github.com/X0X00WOW/vlc-music-plugin/releases/download/v2.0.0/VLC-Music-Player-v2.0.0.zip)** ｜ [备用：GitHub 自动打包 main.zip](https://github.com/X0X00WOW/vlc-music-plugin/archive/refs/heads/main.zip)

只需 3 步：**① 右键「全部解压」 → ② 关闭 VLC，双击里面的中文名 `一键安装VLC音乐插件.cmd` → ③ 重开 VLC，点「视图 → 音乐聚合播放器」**。

### 🗑️ 3. 一键卸载（独立脚本，单独下载即可卸载干净）

**👉 [点这里直接下载「一键卸载」脚本（uninstall.cmd）](https://github.com/X0X00WOW/vlc-music-plugin/releases/download/v2.0.0/uninstall.cmd)**

下载后双击即可自动清理新旧全部插件文件并还原 VLC 网络配置；你的自定义来源配置与收藏夹默认保留。也可以直接在播放屏「设置 → 卸载插件」里一键卸载。

<details>
<summary>📎 更多单独文件下载（一般不需要，点击展开）</summary>

- [一键本地安装脚本（install-offline.cmd，ZIP 包内同款）](https://github.com/X0X00WOW/vlc-music-plugin/releases/download/v2.0.0/install-offline.cmd)
- [netease_player.lua（唯一 VLC 菜单扩展入口，放 lua\extensions\）](https://github.com/X0X00WOW/vlc-music-plugin/blob/main/netease_player.lua)
- [netease_lib.lua（共享核心库，放 lua\modules\）](https://github.com/X0X00WOW/vlc-music-plugin/blob/main/netease_lib.lua)
- [netease_api.lua（聚合播放屏后端接口，放 lua\modules\）](https://github.com/X0X00WOW/vlc-music-plugin/blob/main/netease_api.lua)
- [music_player.html（专属播放屏前端，放 lua\http\music\index.html）](https://github.com/X0X00WOW/vlc-music-plugin/blob/main/music_player.html)
- 全部版本与历史附件：[GitHub Releases 页面](https://github.com/X0X00WOW/vlc-music-plugin/releases)

</details>

---

## 🎨 专属播放屏幕效果预览（真实运行截图）

**首页：推荐新歌 + 推荐歌单（6 列封面网格）**
![首页](screenshots/home.png)

**全屏播放页：超大封面 + 逐句滚动高亮歌词（点击歌词可跳转播放进度）**
![全屏播放页](screenshots/now-playing.png)

**发现页：彩色分类胶囊 + 热门歌单 / 排行榜 / 新歌推荐切换**
![发现页](screenshots/discover.png)

**播放队列：封面、歌名、歌手、一键切歌与移除**
![播放队列](screenshots/queue.png)

---

## ✨ 功能一览（全部集中在这一个播放屏里）

| 功能模块 | 说明 |
| --- | --- |
| **唯一入口** | VLC「视图」菜单只保留 **1 个「音乐聚合播放器」**，点击自动用系统 Edge / Chrome 的独立应用窗口（无地址栏、像独立客户端）打开专属播放屏，找不到 Edge/Chrome 则用默认浏览器 |
| **首页与发现** | 实时网易云推荐新歌、推荐歌单；发现页支持 全部/华语/欧美/日语/韩语/轻音乐/古典/电子 彩色分类胶囊，以及热门歌单、排行榜、新歌推荐切换 |
| **大封面 + 逐句滚动歌词** | 全屏深蓝播放屏（另可选封面毛玻璃/暗夜纯黑主题），顶部「正在播放 / 播放队列」胶囊切换；左栏支持「歌词」与「接下来」列表切换，歌词逐句高亮平滑滚动、点击任意一句跳转进度 |
| **多来源搜索** | 同时聚合 **网易云、酷我、本地音乐目录、手动补充单曲、自定义接口**；自动做相关性重排（优先匹配歌手与完整免费版）、自动补齐封面 |
| **跨源找免费版** | 遇到 VIP / 受限曲目不绕过付费墙，可点「找免费版」自动在其他公开免费源找同曲版本 |
| **歌单导入** | 粘贴网易云歌单链接或 ID，或点击内置热歌榜/飙升榜/新歌榜/原创榜卡片，一键导入并自动跳过付费曲目入队 |
| **音乐来源管理（专门入口）** | 左侧「音乐来源」页：**自定义接口**增删改查、一键测试接口连通性（自动输出搜索与解析日志）；**补充音乐**支持直链或接口解析；**本地目录**添加文件夹搜本地歌曲；支持**音源优先级排序、歌词源顺序、配置导入导出** |
| **播放控制与歌词引擎** | 声音与队列完全由你本机 VLC 引擎负责，关闭播放屏窗口音乐照常播放；歌词依次尝试 **精准曲目 ID 直取 → 本地 .lrc → 网易云 → QQ 音乐 → 酷狗 → 酷我** |

---

## ❓ 常见问题

**1. 安装后点「视图 → 音乐聚合播放器」提示「服务暂未启动」？**  
插件内置的专属播放屏由 VLC 自带的本地 HTTP 服务托管，**首次安装或更新后必须完全关闭并重新打开一次 VLC**（含右下角托盘图标退出）才会启动该服务。重启后再点一次菜单即可。如果还是不行，点击弹窗里的「我已重启，重试连接」。

**2. 打开后提示输入用户名密码？**  
正常不会提示。扩展内部已经自动处理了本地访问认证。万一浏览器单独弹认证框，用户名留空，密码填 `vlcMusicAgg2026`（这是仅绑定 `127.0.0.1` 本机回环地址的本地服务密码，局域网无法访问）。如果手动输完密码后页面提示加载异常，刷新一下页面（按 F5）即可——页面脚本会自动把地址栏中的密码隐藏并正常发起请求。

**3. 升级后「视图」菜单还残留旧的 5 个插件？**  
一键安装脚本已经自动删除旧版 5 个 `.lua` 扩展文件并还原了旧的滚动定时器配置；若当前 VLC 尚未关闭，旧菜单仍在内存中，**完全退出并重启 VLC** 后只会剩「音乐聚合播放器」一个入口。若 `extraintf` 曾被旧版设为 `luaintf`，安装脚本也会把它清理为只保留 `http`。

**4. 如何彻底卸载？**  
双击 `一键卸载VLC音乐插件.cmd`，或在播放屏「设置」页点「卸载插件」，然后重启 VLC。你的 `netease_sources.json`（自定义来源）与 `netease_favs.json`（收藏夹）会保留在 `%APPDATA%\vlc\lua\` 中。

---

## 📁 仓库文件结构说明

| 文件 | 安装位置（自动完成，无需手动放） |
| --- | --- |
| `netease_player.lua` | `%APPDATA%\vlc\lua\extensions\netease_player.lua`（唯一菜单扩展） |
| `netease_lib.lua` | `%APPDATA%\vlc\lua\modules\netease_lib.lua`（核心库） |
| `netease_api.lua` | `%APPDATA%\vlc\lua\modules\netease_api.lua`（后端 API） |
| `music_player.html` | `%APPDATA%\vlc\lua\http\music\index.html`（专属播放屏页面） |
| （安装脚本自动生成） | `%APPDATA%\vlc\lua\http\music\api.json` 等本地接口模板与配置 |
