--[[
    VLC 音乐来源管理插件 (netease_sources.lua)
    专门的“增加音乐来源 / 添加接口 / 补充音乐”入口。
    功能：
      1) 内置来源开关与歌词源优先级（网易云、酷我、QQ音乐、酷狗、本地LRC）；
      2) 添加、测试、编辑、启停、删除自定义音乐接口（搜索模板 + 播放解析模板 + JSON字段映射）；
      3) 补充单曲（音频直链即点即播 / 加入补充库）与添加本地音乐文件夹（自动纳入搜索与LRC匹配）；
      4) 接口配置的导入、导出与 URL 订阅，方便分享和一键还原。
    安装位置：%APPDATA%\vlc\lua\extensions\netease_sources.lua
    依赖模块：%APPDATA%\vlc\lua\modules\netease_lib.lua
    注意：顶层仅声明字面量与函数，所有系统/库调用均在激活后的运行期函数内执行。
]]

local lib = require("netease_lib")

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


local dlg
local ui = {}
local cur_page = "home"
local editing_api_id = nil
local last_api_report = ""
local last_local_msg = ""

local PAGE_TITLES = {
    home = "来源总览",
    builtin = "内置来源与歌词优先级",
    api = "自定义接口源（添加/测试/管理）",
    local_extra = "补充单曲与本地音乐",
    io = "导入 / 导出 / 订阅接口配置",
}

local LRC_LABEL = {
    netease = "网易云音乐",
    qq = "QQ音乐",
    kugou = "酷狗音乐",
    kuwo = "酷我音乐",
    local_lrc = "本地LRC",
}

local function trim(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function esc(s)
    if lib and lib.html_escape then return lib.html_escape(s) end
    s = tostring(s or "")
    s = s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")
    return s
end

local function to_html_lines(text)
    text = tostring(text or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
    local out = {}
    for line in (text .. "\n"):gmatch("(.-)\n") do
        out[#out + 1] = esc(line)
    end
    return table.concat(out, "<br>")
end

local function close_dlg_only()
    if dlg then
        local d = dlg
        dlg = nil
        pcall(d.delete, d)
    end
    ui = {}
end

local function open_page(target)
    if not lib then return end
    close_dlg_only()
    cur_page = target or "home"
    ui = {}
    dlg = vlc.dialog("音乐来源管理 - " .. (PAGE_TITLES[cur_page] or ""))
    if cur_page == "home" then build_home()
    elseif cur_page == "builtin" then build_builtin()
    elseif cur_page == "api" then build_api()
    elseif cur_page == "local_extra" then build_local_extra()
    elseif cur_page == "io" then build_io() end
    dlg:show()
    pcall(function() dlg:update() end)
end

local function save_conf(conf)
    local ok, err = lib.save_conf(conf)
    return ok, err
end

local function get_list_selection_index(list_widget, max_n)
    if not list_widget then return nil end
    local ok, sel = pcall(function() return list_widget:get_selection() end)
    if not ok or type(sel) ~= "table" then return nil end
    for id, _ in pairs(sel) do
        local idx = tonumber(id)
        if idx and idx >= 1 and idx <= (max_n or 9999) then return idx end
    end
    return nil
end

local function get_dropdown_index(dd, max_n)
    if not dd then return nil end
    local ok, v = pcall(function() return dd:get_value() end)
    if ok then
        if type(v) == "table" then v = v[1] end
        local idx = tonumber(v)
        if idx and idx >= 1 and idx <= (max_n or 9999) then return idx end
    end
    return nil
end

--------------------------------------------------------------------
-- 页面 0：来源总览
--------------------------------------------------------------------
function build_home()
    local conf = lib.load_conf()
    local ps = {}
    for _, k in ipairs(conf.play_sources or {}) do
        if k == "netease" then ps[#ps + 1] = "网易云音乐" elseif k == "kuwo" then ps[#ps + 1] = "酷我音乐" end
    end
    local custom_on, custom_names = 0, {}
    for _, a in ipairs(conf.custom_apis or {}) do
        if a.enabled ~= false then
            custom_on = custom_on + 1
            custom_names[#custom_names + 1] = tostring(a.name or a.id)
        end
    end
    local ls = {}
    for _, k in ipairs(conf.lyric_sources or {}) do
        ls[#ls + 1] = LRC_LABEL[k] or tostring(k)
    end

    local summary = {
        "<div style='font-size:11pt;'>",
        "<b>【当前启用的搜索来源】</b> ", (#ps > 0 and table.concat(ps, "、") or "（内置源已全部关闭）"),
        (#custom_names > 0 and (" + 自定义源：" .. table.concat(custom_names, "、")) or ""),
        "<br><b>【我的补充与本地】</b> 补充单曲 ", tostring(#(conf.extra_songs or {})), " 首；本地音乐文件夹 ", tostring(#(conf.local_dirs or {})), " 个",
        "<br><b>【歌词匹配顺序】</b> 本地同名 .lrc（自动优先）",
        (#ls > 0 and (" → " .. table.concat(ls, " → ")) or " → （请在下方开启歌词源）"),
        "<br><b>【配置文件位置】</b> ", esc(lib.conf_path()),
        "</div>",
    }
    ui.summary_html = dlg:add_html(table.concat(summary), 1, 1, 10, 4)

    dlg:add_button("① 内置来源开关 / 歌词源优先级", wrap_btn("click_go_builtin", click_go_builtin), 1, 5, 5, 1)
    dlg:add_button("② 添加 / 管理自定义音乐接口", wrap_btn("click_go_api", click_go_api), 6, 5, 5, 1)
    dlg:add_button("③ 补充单曲和本地音乐文件夹", wrap_btn("click_go_local_extra", click_go_local_extra), 1, 6, 5, 1)
    dlg:add_button("④ 导入 / 导出 / 订阅配置", wrap_btn("click_go_io", click_go_io), 6, 6, 5, 1)

    ui.tip = dlg:add_label("所有修改保存后，在“多来源音乐搜索”里点“刷新配置”或直接重新搜索即可生效。", 1, 8, 10, 1)
    dlg:add_button("打开配置文件所在目录", wrap_btn("click_open_cfg_dir", click_open_cfg_dir), 1, 9, 5, 1)
    dlg:add_button("关闭", wrap_btn("click_close_all", click_close_all), 6, 9, 5, 1)
end

--------------------------------------------------------------------
-- 页面 1：内置来源开关与歌词优先级
--------------------------------------------------------------------
function build_builtin()
    local conf = lib.load_conf()
    dlg:add_label("一、在线搜索 / 播放来源（影响“全部已启用来源”合并搜索）", 1, 1, 10, 1)
    ui.cb_ne = dlg:add_check_box("启用网易云音乐（原唱曲库最全，标 VIP 的曲目受版权限制不能直接播）", 1, 2, 10, 1)
    ui.cb_kw = dlg:add_check_box("启用酷我音乐（补充曲库；含翻唱/改编版本，过短的试听片段会自动拦截）", 1, 3, 10, 1)
    local ps_on = { netease = false, kuwo = false }
    for _, k in ipairs(conf.play_sources or {}) do ps_on[k] = true end
    ui.cb_ne:set_checked(ps_on.netease)
    ui.cb_kw:set_checked(ps_on.kuwo)

    dlg:add_label("二、歌词匹配来源（本地同名 .lrc 始终最优先，以下按勾选与顺序自动补词）", 1, 5, 10, 1)
    ui.cb_l_ne = dlg:add_check_box("启用网易云歌词", 1, 6, 5, 1)
    ui.cb_l_qq = dlg:add_check_box("启用 QQ 音乐歌词（原版词库全）", 6, 6, 5, 1)
    ui.cb_l_kg = dlg:add_check_box("启用酷狗歌词", 1, 7, 5, 1)
    ui.cb_l_kw = dlg:add_check_box("启用酷我歌词", 6, 7, 5, 1)
    local l_on = {}
    for _, k in ipairs(conf.lyric_sources or {}) do l_on[k] = true end
    ui.cb_l_ne:set_checked(l_on.netease)
    ui.cb_l_qq:set_checked(l_on.qq)
    ui.cb_l_kg:set_checked(l_on.kugou)
    ui.cb_l_kw:set_checked(l_on.kuwo)

    dlg:add_label("三、歌词源优先顺序（括号内保留已勾选的源）：", 1, 9, 10, 1)
    ui.lyric_order_dd = dlg:add_dropdown(1, 10, 10, 1)
    local presets = {
        { label = "网易云 → QQ音乐 → 酷狗 → 酷我（推荐均衡）", order = { "netease", "qq", "kugou", "kuwo" } },
        { label = "QQ音乐 → 网易云 → 酷狗 → 酷我（原版歌词优先）", order = { "qq", "netease", "kugou", "kuwo" } },
        { label = "网易云 → 酷狗 → QQ音乐 → 酷我", order = { "netease", "kugou", "qq", "kuwo" } },
        { label = "酷狗 → QQ音乐 → 网易云 → 酷我", order = { "kugou", "qq", "netease", "kuwo" } },
    }
    ui.lyric_presets = presets
    for i, p in ipairs(presets) do ui.lyric_order_dd:add_value(p.label, i) end
    -- 匹配当前顺序所在预设
    local cur_str = table.concat(conf.lyric_sources or {}, ",")
    for i, p in ipairs(presets) do
        local pset = {}
        for _, k in ipairs(p.order) do pset[k] = true end
        local filtered = {}
        for _, k in ipairs(conf.lyric_sources or {}) do if pset[k] then filtered[#filtered + 1] = k end end
        if #filtered == #(conf.lyric_sources or {}) and table.concat(filtered, ",") == cur_str then
            pcall(function() ui.lyric_order_dd:set_value(i) end)
            break
        end
    end

    ui.status = dlg:add_label("提示：保存后立即生效，无需重启 VLC。", 1, 12, 10, 1)
    dlg:add_button("💾 保存设置", wrap_btn("click_save_builtin", click_save_builtin), 1, 13, 4, 1)
    dlg:add_button("← 返回总览", wrap_btn("click_go_home", click_go_home), 5, 13, 3, 1)
    dlg:add_button("关闭", wrap_btn("click_close_all", click_close_all), 8, 13, 3, 1)
end

function click_save_builtin()
    if not dlg or not lib then return end
    local conf = lib.load_conf()
    local ps = {}
    if ui.cb_ne:get_checked() then ps[#ps + 1] = "netease" end
    if ui.cb_kw:get_checked() then ps[#ps + 1] = "kuwo" end
    local checked_map = {
        netease = ui.cb_l_ne:get_checked(),
        qq = ui.cb_l_qq:get_checked(),
        kugou = ui.cb_l_kg:get_checked(),
        kuwo = ui.cb_l_kw:get_checked(),
    }
    local idx = get_dropdown_index(ui.lyric_order_dd, #(ui.lyric_presets or {})) or 1
    local order = (ui.lyric_presets[idx] and ui.lyric_presets[idx].order) or { "netease", "qq", "kugou", "kuwo" }
    local ls = {}
    for _, k in ipairs(order) do
        if checked_map[k] then ls[#ls + 1] = k end
    end
    conf.play_sources = ps
    conf.lyric_sources = ls
    local ok, err = save_conf(conf)
    ui.status:set_text(ok and "已保存！歌词源顺序与内置来源开关立即生效。" or ("保存失败：" .. tostring(err)))
    pcall(function() dlg:update() end)
end

--------------------------------------------------------------------
-- 页面 2：自定义接口源
--------------------------------------------------------------------
local function fill_api_form(api)
    api = api or {}
    editing_api_id = api.id
    ui.api_name:set_text(api.name or "")
    ui.api_search_url:set_text(api.search_url or "")
    ui.api_play_url:set_text(api.play_url or "")
    ui.api_list_path:set_text(api.list_path or "")
    ui.api_play_json_path:set_text(api.play_json_path or "")
    ui.api_name_field:set_text(api.name_field or "")
    ui.api_artist_field:set_text(api.artist_field or "")
    ui.api_id_field:set_text(api.id_field or "")
    ui.api_dur_field:set_text(api.duration_field or "")
    ui.api_url_field:set_text(api.url_field or "")
    ui.api_enabled:set_checked(api.enabled ~= false)
    pcall(function() dlg:update() end)
end

local function collect_api_form()
    local api = {
        id = editing_api_id,
        name = trim(ui.api_name:get_text()),
        search_url = trim(ui.api_search_url:get_text()),
        play_url = trim(ui.api_play_url:get_text()),
        list_path = trim(ui.api_list_path:get_text()),
        play_json_path = trim(ui.api_play_json_path:get_text()),
        name_field = trim(ui.api_name_field:get_text()),
        artist_field = trim(ui.api_artist_field:get_text()),
        id_field = trim(ui.api_id_field:get_text()),
        duration_field = trim(ui.api_dur_field:get_text()),
        url_field = trim(ui.api_url_field:get_text()),
        enabled = ui.api_enabled:get_checked(),
    }
    if api.name == "" then api.name = "自定义源" end
    return api
end

local function refresh_api_list_widget(conf)
    if not ui.api_list then return end
    ui.api_list:clear()
    for i, a in ipairs(conf.custom_apis or {}) do
        local state = (a.enabled ~= false) and "[已启用]" or "[已停用]"
        ui.api_list:add_value(string.format("%d. %s %s（播放模板：%s）", i, state, a.name or "未命名",
            (a.play_url and a.play_url ~= "") and "有" or "无/用URL字段"), i)
    end
end

function build_api()
    local conf = lib.load_conf()
    local cur_api = nil
    if editing_api_id then
        for _, a in ipairs(conf.custom_apis or {}) do
            if tostring(a.id) == tostring(editing_api_id) then cur_api = a break end
        end
    end

    dlg:add_label("来源名称：", 1, 1, 2, 1)
    ui.api_name = dlg:add_text_input("", 3, 1, 4, 1)
    dlg:add_button("← 返回总览", wrap_btn("click_go_home", click_go_home), 7, 1, 2, 1)
    dlg:add_button("关闭", wrap_btn("click_close_all", click_close_all), 9, 1, 2, 1)

    dlg:add_label("搜索接口 URL 模板（用 {keyword} 代表关键词、{limit} 代表数量；需返回 JSON）：", 1, 2, 10, 1)
    ui.api_search_url = dlg:add_text_input("https://music.163.com/api/search/get/web?csrf_token=&s={keyword}&type=1&limit={limit}", 1, 3, 10, 1)
    dlg:add_label("播放地址模板（用 {id} {name} {artist}；若接口直接返回音频流也支持；不填则用下面“自带URL字段”）：", 1, 4, 10, 1)
    ui.api_play_url = dlg:add_text_input("https://music.163.com/song/media/outer/url?id={id}.mp3", 1, 5, 10, 1)

    dlg:add_label("列表路径(可空)", 1, 6, 2, 1)
    ui.api_list_path = dlg:add_text_input("result.songs", 3, 6, 2, 1)
    dlg:add_label("播放JSON路径(可空)", 5, 6, 3, 1)
    ui.api_play_json_path = dlg:add_text_input("", 8, 6, 3, 1)

    dlg:add_label("歌名字段", 1, 7, 2, 1)
    ui.api_name_field = dlg:add_text_input("", 3, 7, 2, 1)
    dlg:add_label("歌手字段", 5, 7, 2, 1)
    ui.api_artist_field = dlg:add_text_input("", 7, 7, 2, 1)
    dlg:add_label("ID字段", 9, 7, 1, 1)
    ui.api_id_field = dlg:add_text_input("", 10, 7, 1, 1)

    dlg:add_label("时长字段", 1, 8, 2, 1)
    ui.api_dur_field = dlg:add_text_input("", 3, 8, 2, 1)
    dlg:add_label("自带URL字段", 5, 8, 2, 1)
    ui.api_url_field = dlg:add_text_input("", 7, 8, 2, 1)
    ui.api_enabled = dlg:add_check_box("启用", true, 9, 8, 2, 1)

    dlg:add_label("测试词", 1, 9, 2, 1)
    ui.test_kw = dlg:add_text_input("晴天 周杰伦", 3, 9, 2, 1)
    dlg:add_button("🔍 测试接口", wrap_btn("click_test_api", click_test_api), 5, 9, 3, 1)
    dlg:add_button("💾 保存并启用", wrap_btn("click_save_api", click_save_api), 8, 9, 3, 1)

    ui.test_report = dlg:add_html("在此查看「测试接口」报告。字段映射框留空会自动识别 name/songname/title、artist/singer/ar、id/songmid、duration 等常见字段。", 1, 10, 10, 3)

    dlg:add_button("编辑选中接口", wrap_btn("click_edit_api", click_edit_api), 1, 13, 3, 1)
    dlg:add_button("启用/停用选中", wrap_btn("click_toggle_api", click_toggle_api), 4, 13, 3, 1)
    dlg:add_button("删除选中接口", wrap_btn("click_del_api", click_del_api), 7, 13, 2, 1)
    dlg:add_button("清空新建", wrap_btn("click_new_api", click_new_api), 9, 13, 2, 1)

    dlg:add_label("已保存的自定义接口（在“多来源音乐搜索”的来源范围里也能单独选某个接口搜）：", 1, 14, 10, 1)
    ui.api_list = dlg:add_list(1, 15, 10, 3)
    refresh_api_list_widget(conf)

    if cur_api then
        fill_api_form(cur_api)
        if last_api_report ~= "" then ui.test_report:set_text(to_html_lines(last_api_report)) end
    else
        editing_api_id = nil
        if last_api_report ~= "" then ui.test_report:set_text(to_html_lines(last_api_report)) end
    end
end

function click_test_api()
    if not dlg or not lib then return end
    local api = collect_api_form()
    ui.test_report:set_text("正在测试接口连接，请稍候…")
    pcall(function() dlg:update() end)
    local ok_call, report, passed = pcall(lib.test_custom_api, api, trim(ui.test_kw:get_text()))
    if not ok_call then
        report, passed = "测试过程出现异常：" .. tostring(report), false
    end
    last_api_report = tostring(report or "")
    ui.test_report:set_text(to_html_lines(report))
    pcall(function() dlg:update() end)
end

function click_save_api()
    if not dlg or not lib then return end
    local api = collect_api_form()
    if trim(api.search_url) == "" and trim(api.play_url) == "" then
        ui.test_report:set_text("请至少填写“搜索接口 URL 模板”或“播放地址模板”（若只填播放模板，可在补充单曲里配合接口使用）")
        pcall(function() dlg:update() end)
        return
    end
    local conf = lib.load_conf()
    conf.custom_apis = conf.custom_apis or {}
    -- 若 id 为空则生成一个简短唯一 ID（避免特殊字符，用时间戳与计数）
    if not api.id or trim(tostring(api.id)) == "" then
        api.id = "u" .. tostring(os.time()):sub(-6)
    end
    -- 若存在同名或同 ID 接口，执行更新；否则追加
    local replaced = false
    for i, old in ipairs(conf.custom_apis) do
        if tostring(old.id) == tostring(api.id) then
            conf.custom_apis[i] = api
            replaced = true
            break
        end
    end
    if not replaced then conf.custom_apis[#conf.custom_apis + 1] = api end
    editing_api_id = api.id
    local ok, err = save_conf(conf)
    refresh_api_list_widget(conf)
    if ok then
        local msg = "✔ 已保存并启用接口「" .. api.name .. "」！\n返回“多来源音乐搜索”点「刷新配置」，来源范围下拉框即可选它，合并搜索也会带上它。"
        ui.test_report:set_text(to_html_lines(msg))
    else
        ui.test_report:set_text("保存配置失败：" .. esc(err))
    end
    pcall(function() dlg:update() end)
end

function click_edit_api()
    if not dlg or not lib then return end
    local conf = lib.load_conf()
    local n = #(conf.custom_apis or {})
    local idx = get_list_selection_index(ui.api_list, n)
    if not idx then
        ui.test_report:set_text("请先在下方列表里点选一个已保存的接口，再点“编辑选中接口”")
        pcall(function() dlg:update() end)
        return
    end
    fill_api_form(conf.custom_apis[idx])
    ui.test_report:set_text("已把接口「" .. esc(conf.custom_apis[idx].name or "") .. "」载入上方表单，修改后点「保存并启用」即可覆盖更新。")
    pcall(function() dlg:update() end)
end

function click_toggle_api()
    if not dlg or not lib then return end
    local conf = lib.load_conf()
    local n = #(conf.custom_apis or {})
    local idx = get_list_selection_index(ui.api_list, n)
    if not idx then
        ui.test_report:set_text("请先在下方列表里点选一个接口")
        pcall(function() dlg:update() end)
        return
    end
    conf.custom_apis[idx].enabled = (conf.custom_apis[idx].enabled == false)
    save_conf(conf)
    refresh_api_list_widget(conf)
    ui.test_report:set_text("已" .. (conf.custom_apis[idx].enabled and "启用" or "停用") .. "接口「" .. esc(conf.custom_apis[idx].name) .. "」。")
    pcall(function() dlg:update() end)
end

function click_del_api()
    if not dlg or not lib then return end
    local conf = lib.load_conf()
    local n = #(conf.custom_apis or {})
    local idx = get_list_selection_index(ui.api_list, n)
    if not idx then
        ui.test_report:set_text("请先在下方列表里点选要删除的接口")
        pcall(function() dlg:update() end)
        return
    end
    local removed = table.remove(conf.custom_apis, idx)
    if removed and tostring(removed.id) == tostring(editing_api_id) then editing_api_id = nil end
    save_conf(conf)
    refresh_api_list_widget(conf)
    ui.test_report:set_text("已删除接口「" .. esc((removed and removed.name) or "") .. "」。")
    pcall(function() dlg:update() end)
end

function click_new_api()
    editing_api_id = nil
    last_api_report = ""
    fill_api_form({ enabled = true })
    ui.test_report:set_text("已清空为新建模式（表单内预填了网易公开接口示例模板，你可以直接点「测试接口」看效果，再改成自己的接口）。")
    pcall(function() dlg:update() end)
end

--------------------------------------------------------------------
-- 页面 3：补充单曲与本地音乐
--------------------------------------------------------------------
function build_local_extra()
    local conf = lib.load_conf()
    dlg:add_label("一、补充单曲（把你找到的任何音频直链补充进来，或绑定已添加的接口 ID）", 1, 1, 10, 1)
    dlg:add_label("歌名", 1, 2, 1, 1)
    ui.ex_title = dlg:add_text_input("", 2, 2, 3, 1)
    dlg:add_label("歌手", 5, 2, 1, 1)
    ui.ex_artist = dlg:add_text_input("", 6, 2, 2, 1)
    dlg:add_label("时长(秒,可空)", 8, 2, 2, 1)
    ui.ex_dur = dlg:add_text_input("", 10, 2, 1, 1)

    dlg:add_label("音频直链 URL（http 链接或本地完整路径如 D:\\music\\a.mp3）", 1, 3, 10, 1)
    ui.ex_url = dlg:add_text_input("", 1, 4, 10, 1)

    dlg:add_button("＋ 加入补充库", wrap_btn("click_add_extra", click_add_extra), 1, 5, 2, 1)
    dlg:add_button("▶ 立即播放直链", wrap_btn("click_play_extra_now", click_play_extra_now), 3, 5, 3, 1)
    dlg:add_button("▶ 播放选中补充", wrap_btn("click_play_extra_item", click_play_extra_item), 6, 5, 2, 1)
    dlg:add_button("删除选中", wrap_btn("click_del_extra", click_del_extra), 8, 5, 2, 1)

    ui.extra_list = dlg:add_list(1, 6, 10, 3)
    for i, s in ipairs(conf.extra_songs or {}) do
        ui.extra_list:add_value(string.format("%d. %s - %s  [%s]", i, s.title or s.name or "", s.artist or "",
            (s.url and s.url ~= "") and "直链" or ("接口:" .. tostring(s.api_id or ""))), i)
    end

    dlg:add_label("二、本地音乐文件夹（添加后会在“多来源音乐搜索”里一并搜到，自动找同名 .lrc 歌词）", 1, 9, 10, 1)
    ui.dir_input = dlg:add_text_input("D:\\Music", 1, 10, 7, 1)
    dlg:add_button("＋ 添加文件夹", wrap_btn("click_add_dir", click_add_dir), 8, 10, 3, 1)

    ui.dir_list = dlg:add_list(1, 11, 10, 2)
    for i, d in ipairs(conf.local_dirs or {}) do
        ui.dir_list:add_value(d, i)
    end

    dlg:add_button("移除选中目录", wrap_btn("click_del_dir", click_del_dir), 1, 13, 2, 1)
    dlg:add_button("清扫描缓存", wrap_btn("click_clear_cache", click_clear_cache), 3, 13, 2, 1)
    dlg:add_button("测试本地搜索", wrap_btn("click_test_local", click_test_local), 5, 13, 2, 1)
    dlg:add_button("返回总览", wrap_btn("click_go_home", click_go_home), 7, 13, 2, 1)
    dlg:add_button("关闭", wrap_btn("click_close_all", click_close_all), 9, 13, 2, 1)

    ui.local_html = dlg:add_html("可添加 D:\\Music 等目录；点“测试本地搜索”（输入框默认搜全部，填关键词更精准）验证目录是否已被识别。", 1, 14, 10, 3)
    if last_local_msg ~= "" then ui.local_html:set_text(to_html_lines(last_local_msg)) end
end

function click_add_extra()
    if not dlg or not lib then return end
    local title = trim(ui.ex_title:get_text())
    local url = trim(ui.ex_url:get_text())
    if title == "" or url == "" then
        last_local_msg = "请填写歌名和音频直链 URL。"
        ui.local_html:set_text(to_html_lines(last_local_msg))
        return
    end
    if not url:find("^https?://") and not url:lower():match("^%a:[/\\]") and not url:find("^file://") then
        last_local_msg = "URL 格式不对：请以 http:// 或 https:// 开头（本地文件请填完整路径如 D:\\Music\\a.mp3）。"
        ui.local_html:set_text(to_html_lines(last_local_msg))
        return
    end
    local dur = tonumber(trim(ui.ex_dur:get_text())) or 0
    local conf = lib.load_conf()
    conf.extra_songs = conf.extra_songs or {}
    for _, exist in ipairs(conf.extra_songs) do
        if (exist.url or "") == url then
            last_local_msg = "该直链已经在补充库里了（" .. tostring(exist.title or exist.name or "") .. "），无需重复添加。"
            ui.local_html:set_text(to_html_lines(last_local_msg))
            return
        end
    end
    table.insert(conf.extra_songs, 1, {
        title = title, artist = trim(ui.ex_artist:get_text()), url = url, duration = math.floor(dur),
    })
    local ok, err = save_conf(conf)
    if ok then
        last_local_msg = "✔ 已把《" .. title .. "》加入补充库！在搜索插件（含合并搜索）里搜歌名就能看到并播放。"
    else
        last_local_msg = "保存失败：" .. tostring(err)
    end
    open_page("local_extra")
    ui.local_html:set_text(to_html_lines(last_local_msg))
end

function click_play_extra_now()
    if not dlg or not lib then return end
    local url = trim(ui.ex_url:get_text())
    local title = trim(ui.ex_title:get_text())
    if url == "" then
        last_local_msg = "请先在上面填入音频直链 URL 再点播。"
        ui.local_html:set_text(to_html_lines(last_local_msg))
        return
    end
    local artist = trim(ui.ex_artist:get_text())
    if url:sub(1, 3) == "D:" or url:sub(1, 2) == "E:" or url:lower():match("^%a:[/\\]") then
        local ok_p, uri = pcall(function() return lib.path_to_file_uri(url) end)
        if ok_p and uri then url = uri end
    end
    local song = { name = title ~= "" and title or "补充音乐", artist = artist, duration = tonumber(ui.ex_dur:get_text()) or 0 }
    local disp = song.name .. (artist ~= "" and (" - " .. artist) or "")
    lib.save_now_playing({ url = url, name = song.name, title = song.name, artist = artist, source = "extra", id = "" })
    lib.play_now(lib.make_playlist_item(song, url))
    last_local_msg = "已开始播放补充音乐：" .. disp
    ui.local_html:set_text(to_html_lines(last_local_msg))
end

function click_play_extra_item()
    if not dlg or not lib then return end
    local conf = lib.load_conf()
    local list = conf.extra_songs or {}
    local idx = get_list_selection_index(ui.extra_list, #list)
    if not idx then
        last_local_msg = "请先在补充库列表里点选一首要播放的补充音乐。"
        ui.local_html:set_text(to_html_lines(last_local_msg))
        return
    end
    local s = list[idx]
    local song, err
    if s.url and s.url ~= "" then
        local url = s.url
        if url:match("^%a:[/\\]") then url = lib.path_to_file_uri(url) end
        song = { name = s.title or s.name, artist = s.artist, duration = s.duration, source = "extra", extra_url = url }
    end
    local url2 = nil
    if song then url2 = song.extra_url end
    if not url2 then
        local ok, u, e = pcall(lib.get_play_url, { source = "extra", extra_url = s.url, extra_api_id = s.api_id, id = s.id, name = s.title, artist = s.artist }, conf)
        if ok then url2, err = u, e end
    end
    if not url2 or url2 == "" then
        last_local_msg = "无法播放该补充项：" .. tostring(err or "链接为空")
        ui.local_html:set_text(to_html_lines(last_local_msg))
        return
    end
    local pl_item = { path = url2, name = (s.title or "") .. ((s.artist and s.artist ~= "") and (" - " .. s.artist) or ""),
        title = s.title or s.name or "", artist = s.artist or "", duration = s.duration }
    lib.save_now_playing({ url = url2, title = s.title or "", artist = s.artist or "", source = "extra", id = s.id or "" })
    lib.play_now(pl_item)
    last_local_msg = "已开始播放：" .. pl_item.name
    ui.local_html:set_text(to_html_lines(last_local_msg))
end

function click_del_extra()
    if not dlg or not lib then return end
    local conf = lib.load_conf()
    local list = conf.extra_songs or {}
    local idx = get_list_selection_index(ui.extra_list, #list)
    if not idx then
        last_local_msg = "请先在补充库列表里点选要删除的项。"
        ui.local_html:set_text(to_html_lines(last_local_msg))
        return
    end
    local removed = table.remove(conf.extra_songs, idx)
    save_conf(conf)
    open_page("local_extra")
    last_local_msg = "已删除补充单曲「" .. tostring((removed and (removed.title or removed.name)) or "") .. "」。"
    ui.local_html:set_text(to_html_lines(last_local_msg))
end

local function norm_dir_input(d)
    d = trim(d):gsub("/", "\\")
    d = d:gsub("^file:///+", "")
    d = d:gsub("%s+$", "")
    return d
end

function click_add_dir()
    if not dlg or not lib then return end
    local d = norm_dir_input(ui.dir_input:get_text())
    if d == "" or d == "D:\\Music" then
        last_local_msg = "请先输入本地音乐文件夹路径，例如 E:\\Music 或 D:\\歌曲（“D:\\Music”是占位提示，请改成你自己的文件夹）。"
        ui.local_html:set_text(to_html_lines(last_local_msg))
        return
    end
    if lib.dir_readable and not lib.dir_readable(d) then
        last_local_msg = "找不到该文件夹或无法读取（请检查路径是否拼写正确、文件夹是否存在）：\n" .. d
        ui.local_html:set_text(to_html_lines(last_local_msg))
        return
    end
    local conf = lib.load_conf()
    conf.local_dirs = conf.local_dirs or {}
    for _, old in ipairs(conf.local_dirs) do
        if old:lower() == d:lower() then
            last_local_msg = "该文件夹已经在列表里了：" .. d
            open_page("local_extra")
            ui.local_html:set_text(to_html_lines(last_local_msg))
            return
        end
    end
    conf.local_dirs[#conf.local_dirs + 1] = d
    local ok, err = save_conf(conf)
    lib.clear_local_cache()
    open_page("local_extra")
    last_local_msg = ok and ("✔ 已添加文件夹并清除扫描缓存：" .. d .. "\n请点「测试本地搜索」验证能否搜到里面的歌。") or ("保存失败：" .. tostring(err))
    ui.local_html:set_text(to_html_lines(last_local_msg))
end

function click_del_dir()
    if not dlg or not lib then return end
    local conf = lib.load_conf()
    local n = #(conf.local_dirs or {})
    local idx = get_list_selection_index(ui.dir_list, n)
    if not idx then
        last_local_msg = "请先在文件夹列表里点选要移除的一项。"
        ui.local_html:set_text(to_html_lines(last_local_msg))
        return
    end
    local removed = table.remove(conf.local_dirs, idx)
    save_conf(conf)
    lib.clear_local_cache()
    open_page("local_extra")
    last_local_msg = "已移除本地音乐文件夹：" .. tostring(removed)
    ui.local_html:set_text(to_html_lines(last_local_msg))
end

function click_clear_cache()
    if not lib then return end
    lib.clear_local_cache()
    last_local_msg = "已清除本地目录扫描缓存，下次搜索会重新扫描最新文件。"
    if ui.local_html then ui.local_html:set_text(to_html_lines(last_local_msg)) end
end

function click_test_local()
    if not lib then return end
    local conf = lib.load_conf()
    if #(conf.local_dirs or {}) == 0 then
        last_local_msg = "当前还没有添加任何本地音乐文件夹。"
        ui.local_html:set_text(to_html_lines(last_local_msg))
        return
    end
    local kw = trim(ui.dir_input:get_text())
    -- 如果输入框内容看起来像目录路径或默认示例，则直接验证目录里有什么歌
    if kw == "" or kw:match("^%a:[/\\]") then kw = "" end
    -- 当 kw 为空时传一个极短常见字符搜不到全部，因此直接调用 search_local_all 的公开替代：用关键词或按文件后缀扫描
    local kw_use = (kw ~= "") and kw or ""
    -- 通过搜索单个常见字符或直接扫描目录（取 search_multi 里 local 分支，空关键词返回全部本地文件）
    local ok, list = pcall(lib.search_multi, kw_use, "local", conf)
    if ok and type(list) == "table" then
        local lines = { "本地搜索（关键词：" .. (kw_use ~= "" and kw_use or "全部文件") .. "）共匹配到 " .. #list .. " 首本地/补充音乐：" }
        for i = 1, math.min(12, #list) do
            local s = list[i]
            lines[#lines + 1] = string.format("  %d. [%s] %s - %s", i, s.source_label or "", s.name or "", s.artist or "")
        end
        if #list > 12 then lines[#lines + 1] = "  …（其余请到“多来源音乐搜索”里查看播放）" end
        if #list == 0 then
            lines[#lines + 1] = "未搜到歌曲：请确认目录存在且里面有 mp3 / flac / wav / m4a / ogg 文件（支持子文件夹）。"
        end
        last_local_msg = table.concat(lines, "\n")
    else
        last_local_msg = "本地搜索测试出现异常：" .. tostring(list)
    end
    ui.local_html:set_text(to_html_lines(last_local_msg))
end

--------------------------------------------------------------------
-- 页面 4：导入 / 导出 / 订阅
--------------------------------------------------------------------
function build_io()
    dlg:add_label("配置文件支持导出成 JSON 备份/分享，也可从 URL 订阅别人维护的接口列表。", 1, 1, 10, 1)
    dlg:add_button("📤 导出配置到桌面文件", wrap_btn("click_export_conf", click_export_conf), 1, 2, 5, 1)
    dlg:add_button("打开配置所在目录", wrap_btn("click_open_cfg_dir", click_open_cfg_dir), 6, 2, 4, 1)
    dlg:add_button("关闭", wrap_btn("click_close_all", click_close_all), 10, 2, 1, 1)

    dlg:add_label("方式一：粘贴 JSON 文本导入（支持完整配置 JSON，或含 custom_apis / extra_songs 的 JSON）", 1, 3, 10, 1)
    ui.import_text = dlg:add_text_input("", 1, 4, 8, 1)
    dlg:add_button("导入文本", wrap_btn("click_import_text", click_import_text), 9, 4, 2, 1)

    dlg:add_label("方式二：从网络订阅地址拉取 JSON 接口配置", 1, 5, 10, 1)
    ui.sub_url = dlg:add_text_input("https://", 1, 6, 8, 1)
    dlg:add_button("拉取并导入", wrap_btn("click_import_url", click_import_url), 9, 6, 2, 1)

    dlg:add_label("提示：导入会自动按“接口 ID/名称”和“歌名+链接”合并去重，不会重复添加相同条目。", 1, 7, 10, 1)
    ui.io_html = dlg:add_html("导入结果会显示在这里。", 1, 8, 10, 4)

    dlg:add_button("恢复默认来源配置（清空自定义）", wrap_btn("click_reset_conf", click_reset_conf), 1, 12, 5, 1)
    dlg:add_button("← 返回总览", wrap_btn("click_go_home", click_go_home), 6, 12, 4, 1)
end

local function desktop_dir()
    local up = os.getenv("USERPROFILE")
    if up then return up .. "\\Desktop" end
    return lib.config_dir()
end

local function merge_conf_from_table(conf, j)
    local added_api, added_extra, added_dir = 0, 0, 0
    if type(j.play_sources) == "table" then conf.play_sources = j.play_sources end
    if type(j.lyric_sources) == "table" then conf.lyric_sources = j.lyric_sources end
    if type(j.custom_apis) == "table" then
        conf.custom_apis = conf.custom_apis or {}
        for _, a in ipairs(j.custom_apis) do
            if type(a) == "table" and (a.search_url or a.play_url) then
                local found = nil
                for _, old in ipairs(conf.custom_apis) do
                    if (a.id and tostring(old.id) == tostring(a.id)) or (a.name and old.name == a.name) then
                        found = old
                        break
                    end
                end
                if found then
                    for k, v in pairs(a) do found[k] = v end
                else
                    if not a.id or trim(tostring(a.id)) == "" then a.id = "u" .. tostring(os.time()):sub(-5) .. tostring(added_api + 1) end
                    conf.custom_apis[#conf.custom_apis + 1] = a
                    added_api = added_api + 1
                end
            end
        end
    end
    if type(j.extra_songs) == "table" then
        conf.extra_songs = conf.extra_songs or {}
        for _, s in ipairs(j.extra_songs) do
            if type(s) == "table" and (s.url or s.api_id) then
                local title = s.title or s.name or ""
                local dup = false
                for _, old in ipairs(conf.extra_songs) do
                    if (old.title or old.name) == title and old.url == s.url and title ~= "" then dup = true break end
                end
                if not dup then
                    conf.extra_songs[#conf.extra_songs + 1] = s
                    added_extra = added_extra + 1
                end
            end
        end
    end
    if type(j.local_dirs) == "table" then
        conf.local_dirs = conf.local_dirs or {}
        for _, d in ipairs(j.local_dirs) do
            if type(d) == "string" and trim(d) ~= "" then
                local dup = false
                for _, old in ipairs(conf.local_dirs) do if old:lower() == d:lower() then dup = true break end end
                if not dup then
                    conf.local_dirs[#conf.local_dirs + 1] = d
                    added_dir = added_dir + 1
                end
            end
        end
    end
    return added_api, added_extra, added_dir
end

local function do_import_json_text(txt, origin_label)
    if not txt or trim(txt) == "" then return false, "内容为空" end
    local ok, j = pcall(lib.json_decode, txt)
    if not ok or type(j) ~= "table" then
        -- 兼容用户粘贴的是单个接口对象而非数组包在 custom_apis 里
        return false, "JSON 解析失败：" .. tostring(j)
    end
    -- 若粘贴的是单个接口对象（有 search_url 字段），自动包装成 custom_apis
    if not j.custom_apis and not j.extra_songs and not j.local_dirs and not j.play_sources and (j.search_url or j.play_url) then
        j = { custom_apis = { j } }
    end
    local conf = lib.load_conf()
    local a, e, d = merge_conf_from_table(conf, j)
    local saved, err = save_conf(conf)
    lib.clear_local_cache()
    if not saved then return false, "保存失败：" .. tostring(err) end
    return true, string.format("✔ 已从%s成功导入/合并！\n新增自定义接口 %d 个（同名/同ID已自动更新）、新增补充单曲 %d 首、新增本地文件夹 %d 个。\n搜索配置与歌词源开关也已同步更新。", origin_label, a, e, d)
end

function click_export_conf()
    if not dlg or not lib then return end
    local conf = lib.load_conf()
    local fname = "VLC音乐来源配置-" .. os.date("%Y%m%d-%H%M") .. ".json"
    local path = desktop_dir() .. "\\" .. fname
    local ok_w, err = lib.write_file(path, lib.json_encode(conf))
    if not ok_w then
        path = lib.lua_dir() .. "\\" .. fname
        ok_w, err = lib.write_file(path, lib.json_encode(conf))
    end
    ui.io_html:set_text(to_html_lines(ok_w and ("✔ 已导出配置文件：\n" .. path .. "\n你可以把这个 JSON 文件发给别人，或以后导入还原。") or ("导出失败：" .. tostring(err))))
    pcall(function() dlg:update() end)
end

function click_import_text()
    if not dlg or not lib then return end
    local txt = trim(ui.import_text:get_text())
    local ok, msg = do_import_json_text(txt, "文本")
    ui.io_html:set_text(to_html_lines(msg))
    pcall(function() dlg:update() end)
end

function click_import_url()
    if not dlg or not lib then return end
    local url = trim(ui.sub_url:get_text())
    if url == "" or url == "https://" then
        ui.io_html:set_text("请先填入以 http:// 或 https:// 开头的 JSON 订阅地址")
        pcall(function() dlg:update() end)
        return
    end
    ui.io_html:set_text("正在从订阅地址拉取配置，请稍候…")
    pcall(function() dlg:update() end)
    local body, err = lib.http_get(url, 4 * 1024 * 1024)
    local msg = nil
    if not body then
        msg = "✘ 拉取失败：" .. tostring(err)
    else
        local ok, m = do_import_json_text(body, "订阅地址")
        msg = m
    end
    ui.io_html:set_text(to_html_lines(msg))
    pcall(function() dlg:update() end)
end

function click_reset_conf()
    if not lib or not dlg then return end
    local conf = lib.default_conf()
    local ok, err = save_conf(conf)
    lib.clear_local_cache()
    ui.io_html:set_text(to_html_lines(ok and "✔ 已恢复默认来源配置（自定义接口、补充单曲与本地目录已清空）。" or ("恢复失败：" .. tostring(err))))
    pcall(function() dlg:update() end)
end

--------------------------------------------------------------------
-- 通用导航与关闭
--------------------------------------------------------------------
function click_go_home() open_page("home") end
function click_go_builtin() open_page("builtin") end
function click_go_api() open_page("api") end
function click_go_local_extra() open_page("local_extra") end
function click_go_io() open_page("io") end

function click_open_cfg_dir()
    if not lib then return end
    local dir = lib.lua_dir()
    pcall(function()
        os.execute('explorer "' .. dir .. '"')
    end)
    if cur_page == "home" and ui.tip then
        ui.tip:set_text("已尝试打开目录：" .. dir .. "（配置文件名：netease_sources.json，可用记事本编辑）")
    end
end

function click_close_all()
    if dlg then
        local d = dlg
        dlg = nil
        pcall(d.delete, d)
    end
    vlc.deactivate()
end

function descriptor()
    return {
        title = "音乐来源管理",
        version = "1.0",
        author = "Doubao",
        shortdesc = "音乐来源管理（添加接口/补充音乐）",
        description = "专门添加和管理音乐来源的入口：开关内置源、添加与测试自定义搜索/播放接口、补充单曲、添加本地音乐文件夹、导入导出与订阅接口配置。",
        capabilities = {}
    }
end

function activate()
    cur_page = "home"
    editing_api_id = nil
    last_api_report = ""
    last_local_msg = ""
    if not lib then
        dlg = vlc.dialog("音乐来源管理")
        dlg:add_label("未找到 netease_lib.lua 模块，请运行完整安装脚本后再试。", 1, 1, 8, 1)
        dlg:add_button("关闭", wrap_btn("click_close_all", click_close_all), 1, 2, 2, 1)
        dlg:show()
        return
    end
    open_page("home")
end

function close()
    close_dlg_only()
    vlc.deactivate()
end

function deactivate()
    close_dlg_only()
end
