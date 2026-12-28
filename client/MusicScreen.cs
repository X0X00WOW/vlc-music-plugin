using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Linq;
using System.Net;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace MusicPluginScreen
{
    public class ScreenForm : Form
    {
        private WebView2 webView;
        private Panel overlayPanel;
        private Label lblTitle, lblSub;
        private Button btnRetry;
        private string httpPass = "vlcMusicAgg2026";
        private int httpPort = 18089;
        private string vlcExePath = @"D:\VLC\vlc.exe";
        private bool loadingBackend = false;
        private bool pageLoadedOk = false;
        private readonly string logPath;
        private readonly string userDataDir;

        private IntPtr _vlcHwnd = IntPtr.Zero;
        private bool _embedded = false;
        private bool _embedShown = false;
        public static bool StartShown = true;
        private System.Windows.Forms.Timer _embedTimer;
        private int _lastW = -1, _lastH = -1, _lastTop = -1;
        private DateTime _lastCmdCheck = DateTime.MinValue, _lastBeat = DateTime.MinValue;
        private static string LuaDir { get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "vlc", "lua"); } }
        private static string CmdPath { get { return Path.Combine(LuaDir, "music_screen_cmd.txt"); } }
        private static string StatePath { get { return Path.Combine(LuaDir, "music_screen_state.txt"); } }

        private const int GWL_STYLE = -16;
        private const int GWL_EXSTYLE = -20;
        private const int WS_CHILD = 0x40000000;
        private const int WS_POPUP = unchecked((int)0x80000000);
        private const int WS_CAPTION = 0x00C00000;
        private const int WS_THICKFRAME = 0x00040000;
        private const int WS_VISIBLE = 0x10000000;
        private const int WS_EX_APPWINDOW = 0x00040000;
        private const int WS_EX_TOOLWINDOW = 0x00000080;
        private static readonly IntPtr HWND_TOP = IntPtr.Zero;
        private const uint SWP_NOACTIVATE = 0x0010;
        private const uint SWP_NOMOVE = 0x0002;
        private const uint SWP_NOSIZE = 0x0001;
        private const uint SWP_SHOWWINDOW = 0x0040;
        private const int SW_HIDE = 0;
        private const int SW_SHOW = 5;
        private const int SW_RESTORE = 9;
        public const int WM_APP_TOGGLE = 0x8001;
        public const int WM_APP_SHOW = 0x8002;
        public const int WM_APP_HIDE = 0x8003;
        public const int WM_APP_COLLAPSE = 0x8004;
        public const int WM_APP_EXIT = 0x8005;
        private const int WM_HOTKEY = 0x0312;
        private const int MOD_ALT = 0x0001, MOD_CONTROL = 0x0002, MOD_SHIFT = 0x0004, MOD_WIN = 0x0008, MOD_NOREPEAT = 0x4000;
        private const int HOTKEY_ID_TOGGLE = 0x4D55;   // 展开/收起共用同一个快捷键切换
        private const int HOTKEY_ID_ENTER = 0x4D56;    // 进入/唤回
        private const int HOTKEY_ID_COLLAPSE = 0x4D57; // 仅收起（音乐继续）
        private const int HOTKEY_ID_EXIT = 0x4D58;     // 彻底退出（收起+暂停+去对号）
        [DllImport("user32.dll")] private static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);
        [DllImport("user32.dll")] private static extern bool UnregisterHotKey(IntPtr hWnd, int id);

        private bool _closing = false;
        private readonly object _stateLock = new object();
        private DateTime _lastExtWake = DateTime.MinValue;
        private HotkeyMap _hk = new HotkeyMap();
        private Dictionary<string, string> _lastHkStatus = new Dictionary<string, string>();

        private class HotkeyMap
        {
            public string toggle = "Ctrl+Alt+M";
            public string enter = "Ctrl+Alt+O";
            public string collapse = "Ctrl+Alt+H";
            public string exit = "Ctrl+Alt+X";
            public HotkeyMap Clone() { return new HotkeyMap { toggle = toggle, enter = enter, collapse = collapse, exit = exit }; }
        }
        private static string HotkeysPath { get { return Path.Combine(LuaDir, "music_hotkeys.json"); } }
        private static string HotkeyStatusPath { get { return Path.Combine(LuaDir, "music_hotkeys_status.json"); } }

        [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hWnd);
        [DllImport("user32.dll")] private static extern bool ShowWindowAsync(IntPtr hWnd, int nCmdShow);
        [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")] private static extern IntPtr SetWLP64(IntPtr hWnd, int nIndex, IntPtr dwNewLong);
        [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] private static extern IntPtr GetWLP64(IntPtr hWnd, int nIndex);
        private static IntPtr SetWLP(IntPtr hWnd, int idx, IntPtr val) { return IntPtr.Size == 8 ? SetWLP64(hWnd, idx, val) : SetWLP32(hWnd, idx, val); }
        [DllImport("user32.dll", EntryPoint = "SetWindowLongW")] private static extern IntPtr SetWLP32(IntPtr hWnd, int nIndex, IntPtr dwNewLong);
        private static IntPtr GetWLP(IntPtr hWnd, int idx) { return IntPtr.Size == 8 ? GetWLP64(hWnd, idx) : new IntPtr(GetWLP32(hWnd, idx)); }
        [DllImport("user32.dll", EntryPoint = "GetWindowLongW")] private static extern int GetWLP32(IntPtr hWnd, int nIndex);

        [DllImport("user32.dll")] private static extern IntPtr SetParent(IntPtr hWndChild, IntPtr hWndNewParent);
        [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
        [DllImport("user32.dll")] private static extern bool MoveWindow(IntPtr hWnd, int X, int Y, int nWidth, int nHeight, bool bRepaint);
        [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
        [DllImport("user32.dll")] private static extern bool GetClientRect(IntPtr hWnd, out RECT lpRect);
        [DllImport("user32.dll")] private static extern bool IsWindow(IntPtr hWnd);
        [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr hWnd);
        [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hWnd);
        [DllImport("user32.dll")] private static extern uint GetDpiForWindow(IntPtr hWnd);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
        [DllImport("user32.dll")] private static extern int GetWindowTextLength(IntPtr hWnd);
        [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);

        [StructLayout(LayoutKind.Sequential)]
        private struct RECT { public int Left, Top, Right, Bottom; }

        [ComImport, Guid("56FDF342-FD6D-11d0-958A-006097C9A090"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface ITaskbarList
        {
            int HrInit(); int AddTab(IntPtr hwnd); int DeleteTab(IntPtr hwnd); int ActivateTab(IntPtr hwnd); int SetActiveAlt(IntPtr hwnd);
        }
        [ComImport, Guid("56FDF344-FD6D-11d0-958A-006097C9A090")]
        private class TaskbarList { }

        public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
        [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowsProc cb, IntPtr lParam);

        public ScreenForm()
        {
            Text = "音乐聚合播放器";
            FormBorderStyle = FormBorderStyle.None;
            StartPosition = FormStartPosition.Manual;
            Location = new Point(0, 0);
            Size = new Size(900, 640);
            ShowInTaskbar = false;
            MinimumSize = new Size(1, 1);
            BackColor = Color.FromArgb(11, 11, 18);

            string appdata = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
            logPath = Path.Combine(appdata, "vlc", "lua", "http", "music", "client", "screen.log");
            userDataDir = Path.Combine(appdata, "vlc", "lua", "http", "music", "client", "wv2data");
            try { Directory.CreateDirectory(Path.GetDirectoryName(logPath)); } catch { }
            ReadVlcConfig();

            overlayPanel = new Panel { Dock = DockStyle.Fill, BackColor = Color.FromArgb(15, 22, 51) };
            overlayPanel.Paint += (s, e) =>
            {
                try
                {
                    using (var br = new LinearGradientBrush(overlayPanel.ClientRectangle, Color.FromArgb(30, 45, 105), Color.FromArgb(11, 11, 18), 55f))
                        e.Graphics.FillRectangle(br, overlayPanel.ClientRectangle);
                }
                catch { }
            };

            lblTitle = new Label
            {
                Text = "♫  音乐聚合播放器",
                Font = new Font("Microsoft YaHei UI", 22F, FontStyle.Bold),
                ForeColor = Color.White,
                AutoSize = false,
                Size = new Size(520, 50),
                TextAlign = ContentAlignment.MiddleCenter,
                BackColor = Color.Transparent
            };
            lblSub = new Label
            {
                Text = "正在连接 VLC 音乐服务…",
                Font = new Font("Microsoft YaHei UI", 11F, FontStyle.Regular),
                ForeColor = Color.FromArgb(200, 214, 255),
                AutoSize = false,
                Size = new Size(560, 30),
                TextAlign = ContentAlignment.MiddleCenter,
                BackColor = Color.Transparent
            };
            btnRetry = new Button
            {
                Text = "重新连接",
                Font = new Font("Microsoft YaHei UI", 10F),
                Size = new Size(130, 36),
                BackColor = Color.FromArgb(62, 99, 216),
                ForeColor = Color.White,
                FlatStyle = FlatStyle.Flat,
                Visible = false
            };
            overlayPanel.Resize += (s, e) =>
            {
                int cx = overlayPanel.ClientSize.Width / 2, cy = overlayPanel.ClientSize.Height / 2;
                lblTitle.Location = new Point(cx - lblTitle.Width / 2, cy - 90);
                lblSub.Location = new Point(cx - lblSub.Width / 2, cy - 20);
                btnRetry.Location = new Point(cx - btnRetry.Width / 2, cy + 35);
            };
            overlayPanel.Controls.Add(lblTitle);
            overlayPanel.Controls.Add(lblSub);
            overlayPanel.Controls.Add(btnRetry);
            Controls.Add(overlayPanel);

            webView = new WebView2();
            webView.Dock = DockStyle.Fill;
            webView.BackColor = Color.FromArgb(11, 11, 18);
            Controls.Add(webView);
            overlayPanel.BringToFront();
            btnRetry.Click += async (s, e) => { btnRetry.Visible = false; await ConnectAndLoadAsync(); };
            // 初始化由 StartEmbeddedInit 显式驱动，避免 async void Load 与 WinForms 自动 Show 竞态
        }

        [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern bool SetProcessDpiAwarenessContext(IntPtr value);
        [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern bool SetProcessDPIAware();
        public static void EnableHighDpi()
        {
            try { if (SetProcessDpiAwarenessContext(new IntPtr(-4))) return; } catch { }
            try { SetProcessDPIAware(); } catch { }
        }

        private void Log(string msg)
        {
            try { File.AppendAllText(logPath, DateTime.Now.ToString("HH:mm:ss.fff") + " " + msg + "\r\n", Encoding.UTF8); } catch { }
        }

        private void SetSub(string text)
        {
            try { if (InvokeRequired) BeginInvoke(new Action(() => { lblSub.Text = text; })); else lblSub.Text = text; } catch { }
        }

        private void ReadVlcConfig()
        {
            try
            {
                string rc = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "vlc", "vlcrc");
                if (File.Exists(rc))
                {
                    foreach (var raw in File.ReadAllLines(rc))
                    {
                        string t = raw.Trim();
                        if (t.StartsWith("http-password=")) { string v = t.Substring(14).Trim().Trim('"'); if (v != "" && v != "false") httpPass = v; }
                        else if (t.StartsWith("http-port=")) { int p; if (int.TryParse(t.Substring(10).Trim(), out p) && p > 1024) httpPort = p; }
                    }
                }
            }
            catch { }
            if (!File.Exists(vlcExePath))
            {
                string pf = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
                string pf86 = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86);
                foreach (var c in new[] { pf + @"\VideoLAN\VLC\vlc.exe", pf86 + @"\VideoLAN\VLC\vlc.exe" })
                    if (File.Exists(c)) { vlcExePath = c; break; }
            }
        }

        private async Task<bool> PingAsync(int ms)
        {
            try
            {
                var req = (HttpWebRequest)WebRequest.Create("http://127.0.0.1:" + httpPort + "/requests/status.json");
                req.Headers.Add("Authorization", "Basic " + Convert.ToBase64String(Encoding.ASCII.GetBytes(":" + httpPass)));
                req.Timeout = ms; req.ReadWriteTimeout = ms;
                using (var resp = (HttpWebResponse)await req.GetResponseAsync()) return resp.StatusCode == HttpStatusCode.OK;
            }
            catch { return false; }
        }

        // ---------------- 后台同步 HTTP（仅在 Task.Run 中调用，绝不卡 UI 线程） ----------------
        private string HttpGetText(string url, int timeoutMs)
        {
            try
            {
                var req = (HttpWebRequest)WebRequest.Create(url);
                req.Headers.Add("Authorization", "Basic " + Convert.ToBase64String(Encoding.ASCII.GetBytes(":" + httpPass)));
                req.Timeout = timeoutMs; req.ReadWriteTimeout = timeoutMs;
                using (var resp = (HttpWebResponse)req.GetResponse())
                using (var sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
                    return sr.ReadToEnd() ?? "";
            }
            catch { return ""; }
        }
        private static string ExtractJsonStr(string json, string key)
        {
            if (string.IsNullOrEmpty(json)) return "";
            string needle = "\"" + key + "\":\"";
            int i = json.IndexOf(needle, StringComparison.Ordinal);
            if (i < 0) return "";
            i += needle.Length;
            int j = json.IndexOf('"', i);
            return j > i ? json.Substring(i, j - i) : "";
        }
        private string VlcHttpCmd(string cmd)
        {
            string u = "http://127.0.0.1:" + httpPort + "/requests/status.json" + (string.IsNullOrEmpty(cmd) ? "" : "?command=" + cmd);
            return ExtractJsonStr(HttpGetText(u, 900), "state");
        }
        private string GetVlcState() { return VlcHttpCmd(""); }
        private string PostVlc(string cmd) { return VlcHttpCmd(cmd); }
        private void RequestExtWake()
        {
            var now = DateTime.UtcNow;
            if ((now - _lastExtWake).TotalMilliseconds < 350) return;
            _lastExtWake = now;
            Task.Run(() =>
            {
                try
                {
                    Thread.Sleep(90); // 等状态文件落盘、扩展命令入队
                    HttpGetText("http://127.0.0.1:" + httpPort + "/music/api.json?action=ext_wake&_=" + DateTimeOffset.UtcNow.ToUnixTimeMilliseconds(), 1300);
                }
                catch { }
            });
        }
        private void ActivateVlcSafe()
        {
            try { Program.ActivateVlc(); } catch { }
        }

        // ---------------- 全局热键：解析、校验、注册、持久化、回传前端 ----------------
        private static readonly Dictionary<string, uint> SpecialVk = new Dictionary<string, uint>(StringComparer.OrdinalIgnoreCase)
        {
            { "Space", 0x20 }, { "Enter", 0x0D }, { "Return", 0x0D }, { "Tab", 0x09 },
            { "Up", 0x26 }, { "ArrowUp", 0x26 }, { "Down", 0x28 }, { "ArrowDown", 0x28 },
            { "Left", 0x25 }, { "ArrowLeft", 0x25 }, { "Right", 0x27 }, { "ArrowRight", 0x27 },
            { "Home", 0x24 }, { "End", 0x23 }, { "PageUp", 0x21 }, { "PageDown", 0x22 },
            { "Insert", 0x2D }, { "Delete", 0x2E },
            { "Backquote", 0xC0 }, { "`", 0xC0 }, { "Minus", 0xBD }, { "-", 0xBD }, { "Equal", 0xBB }, { "=", 0xBB },
            { "BracketLeft", 0xDB }, { "[", 0xDB }, { "BracketRight", 0xDD }, { "]", 0xDD },
            { "Backslash", 0xDC }, { "\\", 0xDC }, { "Semicolon", 0xBA }, { ";", 0xBA }, { "Quote", 0xDE }, { "'", 0xDE },
            { "Comma", 0xBC }, { ",", 0xBC }, { "Period", 0xBE }, { ".", 0xBE }, { "Slash", 0xBF }, { "/", 0xBF },
            { "MediaPlayPause", 0xB3 }, { "MediaNextTrack", 0xB0 }, { "MediaPrevTrack", 0xB1 }, { "MediaStop", 0xB2 }
        };
        private static string CanonKeyName(string k)
        {
            if (string.IsNullOrEmpty(k)) return k;
            if (k.Length == 1) return k.ToUpperInvariant();
            if (k.StartsWith("F", StringComparison.OrdinalIgnoreCase)) return "F" + k.Substring(1);
            if (k.StartsWith("Numpad", StringComparison.OrdinalIgnoreCase)) return "Numpad" + k.Substring(6);
            if (SpecialVk.ContainsKey(k)) return k; // 保持字典里的标准大小写由后续规范化处理
            // 统一特殊键大小写与显示名
            foreach (var kv in SpecialVk) if (kv.Key.Equals(k, StringComparison.OrdinalIgnoreCase)) return kv.Key;
            return k;
        }
        private static bool ParseHotkey(string s, out uint mods, out uint vk, out string norm)
        {
            mods = 0; vk = 0; norm = "";
            if (string.IsNullOrWhiteSpace(s)) return false;
            var parts = s.Split(new[] { '+' }, StringSplitOptions.RemoveEmptyEntries);
            var toks = new List<string>();
            foreach (var p in parts) { string t = p.Trim(); if (t.Length > 0) toks.Add(t); }
            if (toks.Count == 0) return false;
            bool ctrl = false, alt = false, shift = false, win = false;
            for (int i = 0; i < toks.Count - 1; i++)
            {
                string t = toks[i];
                if (t.Equals("Ctrl", StringComparison.OrdinalIgnoreCase) || t.Equals("Control", StringComparison.OrdinalIgnoreCase)) ctrl = true;
                else if (t.Equals("Alt", StringComparison.OrdinalIgnoreCase)) alt = true;
                else if (t.Equals("Shift", StringComparison.OrdinalIgnoreCase)) shift = true;
                else if (t.Equals("Win", StringComparison.OrdinalIgnoreCase) || t.Equals("Meta", StringComparison.OrdinalIgnoreCase) || t.Equals("Super", StringComparison.OrdinalIgnoreCase)) win = true;
                else return false;
            }
            string keyTok = toks[toks.Count - 1];
            string kn = CanonKeyName(keyTok);
            if (kn.Equals("Escape", StringComparison.OrdinalIgnoreCase) || kn.Equals("Esc", StringComparison.OrdinalIgnoreCase)) return false; // 全局绝不占用 Esc
            if (kn.Length == 1 && ((kn[0] >= 'A' && kn[0] <= 'Z') || (kn[0] >= 'a' && kn[0] <= 'z')))
            {
                kn = kn.ToUpperInvariant(); vk = (uint)kn[0];
            }
            else if (kn.Length == 1 && kn[0] >= '0' && kn[0] <= '9') vk = (uint)kn[0];
            else if (kn.StartsWith("F", StringComparison.OrdinalIgnoreCase) && kn.Length >= 2 && kn.Length <= 3)
            {
                int fn; if (!int.TryParse(kn.Substring(1), out fn) || fn < 1 || fn > 24) return false;
                vk = (uint)(0x70 + fn - 1); kn = "F" + fn;
            }
            else if (kn.StartsWith("Numpad", StringComparison.OrdinalIgnoreCase))
            {
                string d = kn.Substring(6); if (d.Length != 1 || d[0] < '0' || d[0] > '9') return false;
                vk = (uint)(0x60 + (d[0] - '0')); kn = "Numpad" + d;
            }
            else
            {
                bool found = false;
                foreach (var kv in SpecialVk) if (kv.Key.Equals(kn, StringComparison.OrdinalIgnoreCase)) { vk = kv.Value; kn = CanonSpecialDisplay(kv.Key); found = true; break; }
                if (!found) return false;
            }
            // 全局快捷键安全限制：必须有修饰键（F1-F24 和多媒体键除外），且禁 Alt+F4
            bool isF = (kn.Length >= 2 && kn[0] == 'F' && kn[1] >= '0' && kn[1] <= '9') || (vk >= 0xB0 && vk <= 0xB3);
            if (!ctrl && !alt && !shift && !win && !isF) return false;
            if (alt && !ctrl && !win && kn == "F4") return false;

            if (ctrl) mods |= MOD_CONTROL;
            if (alt) mods |= MOD_ALT;
            if (shift) mods |= MOD_SHIFT;
            if (win) mods |= MOD_WIN;
            var nameParts = new List<string>();
            if (ctrl) nameParts.Add("Ctrl"); if (alt) nameParts.Add("Alt"); if (shift) nameParts.Add("Shift"); if (win) nameParts.Add("Win");
            nameParts.Add(kn);
            norm = string.Join("+", nameParts);
            return true;
        }
        private static string CanonSpecialDisplay(string key)
        {
            switch (key)
            {
                case "Space": return "Space";
                case "Return": return "Enter";
                case "ArrowUp": return "Up";
                case "ArrowDown": return "Down";
                case "ArrowLeft": return "Left";
                case "ArrowRight": return "Right";
                case "`": return "Backquote";
                case "-": return "Minus";
                case "=": return "Equal";
                case "[": return "BracketLeft";
                case "]": return "BracketRight";
                case "\\": return "Backslash";
                case ";": return "Semicolon";
                case "'": return "Quote";
                case ",": return "Comma";
                case ".": return "Period";
                case "/": return "Slash";
                default: return key;
            }
        }
        private Dictionary<string, string> GetHkDict(HotkeyMap m)
        {
            return new Dictionary<string, string> { { "toggle", m.toggle }, { "enter", m.enter }, { "collapse", m.collapse }, { "exit", m.exit } };
        }
        private void LoadHotkeysFromDisk()
        {
            try
            {
                if (!File.Exists(HotkeysPath)) return;
                string txt = File.ReadAllText(HotkeysPath, Encoding.UTF8);
                var d = new JavaScriptSerializer().Deserialize<Dictionary<string, object>>(txt);
                if (d == null) return;
                string s;
                if (d.ContainsKey("toggle") && d["toggle"] != null) { s = d["toggle"].ToString(); uint m, v; string n = ""; if (string.IsNullOrWhiteSpace(s) || ParseHotkey(s, out m, out v, out n)) _hk.toggle = string.IsNullOrWhiteSpace(s) ? "" : n; }
                if (d.ContainsKey("enter") && d["enter"] != null) { s = d["enter"].ToString(); uint m, v; string n = ""; if (string.IsNullOrWhiteSpace(s) || ParseHotkey(s, out m, out v, out n)) _hk.enter = string.IsNullOrWhiteSpace(s) ? "" : n; }
                if (d.ContainsKey("collapse") && d["collapse"] != null) { s = d["collapse"].ToString(); uint m, v; string n = ""; if (string.IsNullOrWhiteSpace(s) || ParseHotkey(s, out m, out v, out n)) _hk.collapse = string.IsNullOrWhiteSpace(s) ? "" : n; }
                if (d.ContainsKey("exit") && d["exit"] != null) { s = d["exit"].ToString(); uint m, v; string n = ""; if (string.IsNullOrWhiteSpace(s) || ParseHotkey(s, out m, out v, out n)) _hk.exit = string.IsNullOrWhiteSpace(s) ? "" : n; }
            }
            catch (Exception ex) { Log("读取全局热键配置失败: " + ex.Message); }
        }
        private void SaveHotkeysToDisk()
        {
            try
            {
                string tmp = HotkeysPath + ".tmp";
                File.WriteAllText(tmp, new JavaScriptSerializer().Serialize(GetHkDict(_hk)), Encoding.UTF8);
                File.Copy(tmp, HotkeysPath, true);
                File.Delete(tmp);
            }
            catch (Exception ex) { Log("保存全局热键失败: " + ex.Message); }
        }
        private void RegisterSingleHotkey(int id, string hk, string keyName, Dictionary<string, string> st)
        {
            UnregisterHotKey(Handle, id);
            if (string.IsNullOrWhiteSpace(hk)) { st[keyName] = "disabled"; return; }
            uint mods, vk; string norm;
            if (!ParseHotkey(hk, out mods, out vk, out norm)) { st[keyName] = "invalid"; return; }
            bool ok = RegisterHotKey(Handle, id, mods | MOD_NOREPEAT, vk);
            st[keyName] = ok ? "ok" : "conflict";
            Log("全局热键 " + keyName + " (" + norm + ") 注册: " + st[keyName]);
        }
        private void UnregisterAllHotkeys()
        {
            try
            {
                if (Handle == IntPtr.Zero) return;
                UnregisterHotKey(Handle, HOTKEY_ID_TOGGLE);
                UnregisterHotKey(Handle, HOTKEY_ID_ENTER);
                UnregisterHotKey(Handle, HOTKEY_ID_COLLAPSE);
                UnregisterHotKey(Handle, HOTKEY_ID_EXIT);
            }
            catch { }
        }
        private void ApplyAndReportHotkeys(bool isInit) { ApplyAndReportHotkeys(isInit, null); }
        private void ApplyAndReportHotkeys(bool isInit, Dictionary<string, string> rejected)
        {
            if (InvokeRequired) { BeginInvoke(new Action(() => ApplyAndReportHotkeys(isInit, rejected))); return; }
            var st = new Dictionary<string, string>();
            RegisterSingleHotkey(HOTKEY_ID_TOGGLE, _hk.toggle, "toggle", st);
            RegisterSingleHotkey(HOTKEY_ID_ENTER, _hk.enter, "enter", st);
            RegisterSingleHotkey(HOTKEY_ID_COLLAPSE, _hk.collapse, "collapse", st);
            RegisterSingleHotkey(HOTKEY_ID_EXIT, _hk.exit, "exit", st);
            if (rejected != null)
                foreach (var kv in rejected) st[kv.Key] = kv.Value;
            _lastHkStatus = st;
            try
            {
                string jsonS = new JavaScriptSerializer().Serialize(st);
                File.WriteAllText(HotkeyStatusPath + ".tmp", jsonS, Encoding.UTF8);
                File.Copy(HotkeyStatusPath + ".tmp", HotkeyStatusPath, true);
                File.Delete(HotkeyStatusPath + ".tmp");
            }
            catch { }
            PushHotkeyState(isInit);
        }
        private void PushHotkeyState(bool isInit)
        {
            try
            {
                if (webView == null || webView.CoreWebView2 == null) return;
                var payload = new Dictionary<string, object>
                {
                    { "type", isInit ? "hotkeysInit" : "hotkeyStatus" },
                    { "map", GetHkDict(_hk) },
                    { "status", _lastHkStatus }
                };
                string s = new JavaScriptSerializer().Serialize(payload);
                webView.CoreWebView2.PostWebMessageAsString(s);
            }
            catch (Exception ex) { Log("推送热键状态失败: " + ex.Message); }
        }
        private void HandleHotkeysWebMessage(Dictionary<string, object> msg)
        {
            try
            {
                if (!msg.ContainsKey("map") || msg["map"] == null) return;
                var map = msg["map"] as Dictionary<string, object>;
                if (map == null) return;
                HotkeyMap cand = _hk.Clone();
                Func<string, string, string> pick = (k, cur) => map.ContainsKey(k) && map[k] != null ? map[k].ToString().Trim() : cur;
                cand.toggle = pick("toggle", cand.toggle);
                cand.enter = pick("enter", cand.enter);
                cand.collapse = pick("collapse", cand.collapse);
                cand.exit = pick("exit", cand.exit);

                // 先规范化并检查合法性；不合法的保留旧值并返回对应错误码
                var rejected = new Dictionary<string, string>();
                Func<string, string, string> normOne = (raw, key) => {
                    if (string.IsNullOrWhiteSpace(raw)) return "";
                    uint m, v; string n;
                    if (!ParseHotkey(raw, out m, out v, out n)) { rejected[key] = "invalid"; return raw; }
                    return n;
                };
                string nToggle = normOne(cand.toggle, "toggle");
                string nEnter = normOne(cand.enter, "enter");
                string nCollapse = normOne(cand.collapse, "collapse");
                string nExit = normOne(cand.exit, "exit");

                // 去重（与未修改的其它键也要比对）
                var seen = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                Action<string, string> mark = (key, val) => {
                    if (string.IsNullOrWhiteSpace(val) || rejected.ContainsKey(key)) return;
                    if (seen.ContainsKey(val.ToUpperInvariant()))
                    {
                        rejected[key] = "duplicate";
                    }
                    else seen[val.ToUpperInvariant()] = key;
                };
                mark("toggle", nToggle); mark("enter", nEnter); mark("collapse", nCollapse); mark("exit", nExit);

                // 有冲突/不合法的键保留原值，仅应用合法键
                HotkeyMap applied = _hk.Clone();
                if (!rejected.ContainsKey("toggle")) applied.toggle = nToggle;
                if (!rejected.ContainsKey("enter")) applied.enter = nEnter;
                if (!rejected.ContainsKey("collapse")) applied.collapse = nCollapse;
                if (!rejected.ContainsKey("exit")) applied.exit = nExit;

                _hk = applied;
                SaveHotkeysToDisk();
                ApplyAndReportHotkeys(false, rejected);
            }
            catch (Exception ex) { Log("处理热键配置消息异常: " + ex.Message); }
        }

        private static IntPtr FindVlcMainWindow()
        {
            IntPtr found = IntPtr.Zero;
            EnumWindows((h, l) =>
            {
                if (!IsWindowVisible(h) || GetWindowTextLength(h) == 0) return true;
                var sb = new StringBuilder(256);
                GetWindowText(h, sb, 256);
                if (sb.ToString().EndsWith("VLC media player")) { found = h; return false; }
                return true;
            }, IntPtr.Zero);
            return found;
        }

        private void EmbedIntoVlc()
        {
            if (_embedded) return;
            _vlcHwnd = FindVlcMainWindow();
            if (_vlcHwnd == IntPtr.Zero) { Log("未找到 VLC 主窗口，稍后重试嵌入"); return; }

            try
            {
                // 仅当 VLC 窗口完全不在任何显示器可视范围内时才拉回屏幕（绝不擅自改变用户正常的窗口尺寸/位置）
                RECT wr; GetWindowRect(_vlcHwnd, out wr);
                if (IsIconic(_vlcHwnd)) ShowWindowAsync(_vlcHwnd, 9); // SW_RESTORE
                bool anyVisible = false;
                foreach (var scr in Screen.AllScreens)
                {
                    var r = scr.WorkingArea;
                    int ix = Math.Min(wr.Right, r.Right) - Math.Max(wr.Left, r.Left);
                    int iy = Math.Min(wr.Bottom, r.Bottom) - Math.Max(wr.Top, r.Top);
                    if (ix > 80 && iy > 60) { anyVisible = true; break; }
                }
                if (!anyVisible)
                {
                    var r0 = Screen.PrimaryScreen.WorkingArea;
                    int nw = Math.Min(wr.Right - wr.Left, r0.Width - 40);
                    int nh = Math.Min(wr.Bottom - wr.Top, r0.Height - 40);
                    int nx = r0.Left + Math.Max(0, (r0.Width - nw) / 2);
                    int ny = r0.Top + Math.Max(0, (r0.Height - nh) / 2);
                    MoveWindow(_vlcHwnd, nx, ny, nw, nh, true);
                    Log("VLC 窗口完全在屏幕外，已拉回工作区");
                }

                SetWLP(Handle, -8, IntPtr.Zero); // 清空 Owner，避免任何属主绑定逻辑
                SetParent(Handle, _vlcHwnd);     // 变成 VLC 主窗口的子窗口

                long st = GetWLP(Handle, GWL_STYLE).ToInt64();
                st &= ~(long)WS_POPUP;
                st &= ~(long)WS_CAPTION;
                st &= ~(long)WS_THICKFRAME;
                st |= (long)WS_CHILD;
                st &= ~(long)WS_VISIBLE;
                SetWLP(Handle, GWL_STYLE, new IntPtr(st));

                long ex = GetWLP(Handle, GWL_EXSTYLE).ToInt64();
                ex &= ~(long)WS_EX_APPWINDOW;
                ex &= ~(long)WS_EX_TOOLWINDOW;
                SetWLP(Handle, GWL_EXSTYLE, new IntPtr(ex));

                try { var tb = (ITaskbarList)new TaskbarList(); tb.HrInit(); tb.DeleteTab(Handle); } catch { }

                _embedded = true;
                try { File.Delete(CmdPath); } catch { }
                _embedTimer = new System.Windows.Forms.Timer();
                _embedTimer.Interval = 25;
                _embedTimer.Tick += (s, e) => { WatchVlcLifecycle(); EnforceVisibility(); SyncEmbedBounds(); PollCmdFile(); };
                _embedTimer.Start();
                _embedShown = StartShown;
                SyncEmbedBounds(true);
                base.SetVisibleCore(_embedShown);
                if (_embedShown) { ShowWindow(Handle, SW_SHOW); SyncEmbedBounds(true); }
                else ShowWindow(Handle, SW_HIDE);
                WriteState();
                LoadHotkeysFromDisk();
                ApplyAndReportHotkeys(true);
                Log("已成功嵌入 VLC 主窗口客户区 (SetParent OK)，初始" + (_embedShown ? "展开" : "收起"));
            }
            catch (Exception ex) { Log("嵌入 VLC 异常: " + ex.Message); }
        }

        [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern bool ClientToScreen(IntPtr hWnd, ref POINT lpPoint);
        [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
        private struct POINT { public int X, Y; }

        private void SyncEmbedBounds(bool force)
        {
            if (!_embedded || _closing || IsDisposed) return;
            if (!_embedShown) return; // 收起状态下只做尺寸跟随记录，绝不显示窗口
            if (!IsWindow(_vlcHwnd)) return;
            if (IsIconic(_vlcHwnd) || !IsWindowVisible(_vlcHwnd)) return;

            RECT cr; GetClientRect(_vlcHwnd, out cr);
            int cw = cr.Right - cr.Left, ch = cr.Bottom - cr.Top;
            if (cw < 100 || ch < 100) return;
            uint dpi = 96;
            try { dpi = GetDpiForWindow(_vlcHwnd); } catch { }
            if (dpi == 0) dpi = 96;
            // 菜单栏在 96 DPI 下占客户区顶部 0..21 像素（精确像素扫描得出），22px 完整露出「媒体…帮助」菜单栏
            int topOffset = (int)Math.Round(dpi * 22.0 / 96.0);
            int nh = Math.Max(80, ch - topOffset);

            if (force || _lastW != cw || _lastH != nh || _lastTop != topOffset || ClientSize.Width != cw || ClientSize.Height != nh)
            {
                _lastW = cw; _lastH = nh; _lastTop = topOffset;
                try
                {
                    SuspendLayout();
                    // 用 WinForms 属性同步 HWND 与内部 ClientSize/Size 缓存，避免两者不一致导致 Dock 错位
                    Location = new Point(0, topOffset);
                    Size = new Size(cw, nh);
                    ClientSize = new Size(cw, nh); // 对 FormBorderStyle.None 直接令客户区=窗口尺寸
                }
                finally { ResumeLayout(true); }
                try { webView.Bounds = new Rectangle(0, 0, ClientSize.Width, ClientSize.Height); } catch { }
                try { overlayPanel.Bounds = new Rectangle(0, 0, ClientSize.Width, ClientSize.Height); } catch { }
                try { SetWindowPos(Handle, HWND_TOP, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE); } catch { }
            }
        }

        private DateTime _lastVlcScan = DateTime.MinValue;
        private void WatchVlcLifecycle()
        {
            try
            {
                if (_closing || IsDisposed || !IsHandleCreated) return;
                if (_embedded && !IsWindow(_vlcHwnd))
                {
                    // 原 VLC 已关闭：转为后台隐藏驻留，保留全局热键，绝不退出或弹窗
                    _embedShown = false;
                    try { base.SetVisibleCore(false); } catch { }
                    try { ShowWindow(Handle, SW_HIDE); } catch { }
                    try { SetParent(Handle, IntPtr.Zero); } catch { }
                    _embedded = false;
                    _vlcHwnd = IntPtr.Zero;
                    WriteState();
                    Log("原 VLC 已关闭，宿主转入后台隐藏驻留并保留全局热键");
                }
                if (!_embedded)
                {
                    if ((DateTime.UtcNow - _lastVlcScan).TotalMilliseconds < 2000) return;
                    _lastVlcScan = DateTime.UtcNow;
                    IntPtr vw = FindVlcMainWindow();
                    if (vw != IntPtr.Zero)
                    {
                        _embedShown = false;
                        EmbedIntoVlc();
                        _embedShown = false;
                        try { base.SetVisibleCore(false); ShowWindow(Handle, SW_HIDE); } catch { }
                        WriteState();
                        Log("检测到新的 VLC 主窗口，已自动后台隐藏内嵌（不弹窗）");
                    }
                }
            }
            catch (Exception ex) { Log("WatchVlcLifecycle 异常: " + ex.Message); }
        }

        private DateTime _lastVisEnforce = DateTime.MinValue;
        private void EnforceVisibility()
        {
            if (!_embedded || _closing || IsDisposed || !IsHandleCreated) return;
            if ((DateTime.UtcNow - _lastVisEnforce).TotalMilliseconds < 120) return;
            _lastVisEnforce = DateTime.UtcNow;
            try
            {
                bool winVis = IsWindowVisible(Handle);
                if (winVis != _embedShown)
                {
                    if (_embedShown) { SyncEmbedBounds(true); base.SetVisibleCore(true); ShowWindow(Handle, SW_SHOW); }
                    else { base.SetVisibleCore(false); ShowWindow(Handle, SW_HIDE); }
                    WriteState();
                }
            }
            catch { }
        }

        protected override void SetVisibleCore(bool value)
        {
            // 统一显隐闸门：只有 _embedShown==true 且已嵌入时才允许显示；拦截 WinForms / async Load 的一切自动 Show
            if (!value || _closing || !_embedded || !_embedShown)
            {
                base.SetVisibleCore(false);
                if (IsHandleCreated) ShowWindow(Handle, SW_HIDE);
                return;
            }
            base.SetVisibleCore(true);
        }

        public void StartEmbeddedInit()
        {
            if (_initStarted) return;
            _initStarted = true;
            // 确保 Handle 在 UI 线程创建后同步启动嵌入与 WebView2 初始化
            var h = this.Handle; // 强制在 UI 线程创建句柄
            System.Threading.Tasks.Task _bootTask = ScreenForm_LoadAsync();
        }

        private bool _initStarted = false;

        private async Task ScreenForm_LoadAsync()
        {
            await ScreenForm_LoadCore();
        }

        private void SyncEmbedBounds() { SyncEmbedBounds(false); }

        private void WriteState()
        {
            try
            {
                lock (_stateLock)
                {
                    string tmp = StatePath + "." + Process.GetCurrentProcess().Id + ".tmp";
                    File.WriteAllText(tmp, (_embedShown ? "1" : "0") + "|" + DateTimeOffset.UtcNow.ToUnixTimeSeconds());
                    File.Copy(tmp, StatePath, true);
                    File.Delete(tmp);
                }
            }
            catch { }
        }

        private void PollCmdFile()
        {
            if (_closing) return;
            var now = DateTime.UtcNow;
            if ((now - _lastBeat).TotalMilliseconds >= 900) { _lastBeat = now; WriteState(); }
            if ((now - _lastCmdCheck).TotalMilliseconds < 80) return;
            _lastCmdCheck = now;
            try
            {
                if (!File.Exists(CmdPath)) return;
                string raw = null;
                try { raw = File.ReadAllText(CmdPath); } catch { return; }
                string c = (raw ?? "").Trim().ToLowerInvariant();
                if (c.Length == 0) return; // 空内容说明可能正在写入，下轮再读，绝不误删
                try { File.Delete(CmdPath); } catch { }
                DispatchCommand(c);
            }
            catch (Exception ex) { Log("PollCmdFile 异常: " + ex.Message); }
        }

        private void DispatchCommand(string c)
        {
            if (c == "open" || c == "enter") EnterPlayer();
            else if (c == "show") ShowEmbed();
            else if (c == "hide" || c == "collapse" || c == "close") CollapsePlayer();
            else if (c == "exit") ExitPlayer();
            else if (c == "toggle") TogglePlayScreen();
        }

        private async Task ScreenForm_LoadCore()
        {
            Log("=== ScreenForm Init (VLC Embedded Mode) ===");
            // 最多等 8 秒找到 VLC 主窗口并嵌入
            var swWait = Stopwatch.StartNew();
            while (FindVlcMainWindow() == IntPtr.Zero && swWait.Elapsed.TotalSeconds < 8)
                await Task.Delay(300);
            EmbedIntoVlc();

            try
            {
                var env = await CoreWebView2Environment.CreateAsync(null, userDataDir);
                await webView.EnsureCoreWebView2Async(env);
                webView.CoreWebView2.Settings.IsStatusBarEnabled = false;
                webView.CoreWebView2.BasicAuthenticationRequested += (s, ev) => { ev.Response.UserName = ""; ev.Response.Password = httpPass; };
                webView.CoreWebView2.NewWindowRequested += (s, ev) => { ev.Handled = true; };
                webView.CoreWebView2.WebMessageReceived += (s, ev) =>
                {
                    try {
                        string wm = "";
                        try { wm = ev.TryGetWebMessageAsString() ?? ""; } catch { }
                        if (string.IsNullOrWhiteSpace(wm)) return;
                        string t = wm.Trim();
                        if (t.StartsWith("{")) {
                            try {
                                var dict = new JavaScriptSerializer().Deserialize<Dictionary<string, object>>(t);
                                if (dict != null && dict.ContainsKey("type") && dict["type"] != null) {
                                    string mt = dict["type"].ToString();
                                    if (mt == "hotkeys" || mt == "set_hotkeys") { BeginInvoke(new Action(() => HandleHotkeysWebMessage(dict))); return; }
                                    if (mt == "get_hotkeys") { BeginInvoke(new Action(() => { PushHotkeyState(true); })); return; }
                                    if (mt == "close_embed") { BeginInvoke(new Action(() => ExitPlayer())); return; }
                                    if (mt == "hide_embed" || mt == "collapse_embed") { BeginInvoke(new Action(() => CollapsePlayer())); return; }
                                    if (mt == "toggle_embed") { BeginInvoke(new Action(() => TogglePlayScreen())); return; }
                                    if (mt == "enter_embed") { BeginInvoke(new Action(() => EnterPlayer())); return; }
                                }
                            } catch (Exception ex) { Log("WebMessage JSON 处理异常: " + ex.Message); }
                            return;
                        }
                        if (t == "close_embed") BeginInvoke(new Action(() => ExitPlayer()));
                        else if (t == "hide_embed" || t == "collapse_embed") BeginInvoke(new Action(() => CollapsePlayer()));
                        else if (t == "toggle_embed") BeginInvoke(new Action(() => TogglePlayScreen()));
                        else if (t == "enter_embed") BeginInvoke(new Action(() => EnterPlayer()));
                    } catch { }
                };
                webView.CoreWebView2.NavigationCompleted += (s, ev) =>
                {
                    if (ev.IsSuccess && webView.CoreWebView2.Source != null && webView.CoreWebView2.Source.ToString().Contains("/music/"))
                    {
                        pageLoadedOk = true;
                        try { Invoke(new Action(() => { overlayPanel.Visible = false; webView.Bounds = new Rectangle(0, 0, ClientSize.Width, ClientSize.Height); webView.BringToFront(); })); } catch { }
                        try { Task.Delay(600).ContinueWith(_ => { try { BeginInvoke(new Action(() => PushHotkeyState(true))); } catch { } }); } catch { }
                    }
                    else if (!pageLoadedOk && ev.WebErrorStatus != CoreWebView2WebErrorStatus.ValidAuthenticationCredentialsRequired)
                    {
                        Task.Delay(2000).ContinueWith(_ => {
                            if (pageLoadedOk) return;
                            try { BeginInvoke(new Action(async () => { if (!pageLoadedOk) await ConnectAndLoadAsync(); })); } catch { }
                        });
                    }
                };
                await ConnectAndLoadAsync();
            }
            catch (Exception ex) { Log("WebView2 异常: " + ex.Message); SetSub("播放屏初始化失败：" + ex.Message); btnRetry.Visible = true; }
        }

        private async Task ConnectAndLoadAsync()
        {
            if (loadingBackend) return;
            loadingBackend = true;
            try
            {
                overlayPanel.Visible = true; overlayPanel.BringToFront();
                bool ok = await PingAsync(1500);
                if (!ok)
                {
                    SetSub("正在后台启动 VLC 音乐服务，请稍候…");
                    if (!Process.GetProcessesByName("vlc").Any() && File.Exists(vlcExePath))
                    {
                        try { Process.Start(new ProcessStartInfo(vlcExePath, "--no-video-title-show") { UseShellExecute = true, WindowStyle = ProcessWindowStyle.Minimized }); } catch { }
                    }
                    var sw = Stopwatch.StartNew();
                    while (sw.Elapsed.TotalSeconds < 20) { await Task.Delay(600); if (await PingAsync(1200)) { ok = true; break; } }
                }
                if (ok)
                {
                    overlayPanel.Visible = false;
                    webView.CoreWebView2.Navigate("http://127.0.0.1:" + httpPort + "/music/?desktop=1");
                }
                else { SetSub("VLC 音乐服务尚未响应，请确认 VLC 已正常启动后点击重新连接。"); btnRetry.Visible = true; }
            }
            finally { loadingBackend = false; }
        }

        public void HideEmbed()
        {
            try
            {
                _embedShown = false;
                base.SetVisibleCore(false);
                if (Handle != IntPtr.Zero) ShowWindow(Handle, SW_HIDE);
                WriteState();
            }
            catch (Exception ex) { Log("HideEmbed 异常: " + ex.Message); }
        }

        public void ShowEmbed()
        {
            try
            {
                if (!_embedded || !IsWindow(_vlcHwnd))
                {
                    _vlcHwnd = FindVlcMainWindow();
                    if (_vlcHwnd != IntPtr.Zero) EmbedIntoVlc();
                }
                if (_vlcHwnd != IntPtr.Zero)
                {
                    if (IsIconic(_vlcHwnd)) ShowWindowAsync(_vlcHwnd, SW_RESTORE);
                    if (!IsWindowVisible(_vlcHwnd)) ShowWindowAsync(_vlcHwnd, SW_SHOW);
                }
                _lastW = -1; _lastH = -1; _lastTop = -1;
                _embedShown = true;
                SyncEmbedBounds(true);
                base.SetVisibleCore(true);
                ShowWindow(Handle, SW_SHOW);
                SyncEmbedBounds(true);
                WriteState();
            }
            catch (Exception ex) { Log("ShowEmbed 异常: " + ex.Message); }
        }

        public void ToggleEmbed() { TogglePlayScreen(); }

        // 收起：只藏播放屏回 VLC 原界面，音乐完全继续播放不受影响；同时唤醒扩展取消菜单对号（避免对号在窗不在）
        public void CollapsePlayer()
        {
            HideEmbed();
            RequestExtWake();
            Log("已收起播放屏（音乐继续，回 VLC 原界面）");
        }
        // 彻底退出（长按 Esc / exit 命令 / Ctrl+Alt+X）：收起播放屏 + 幂等暂停音乐 + 取消菜单对号 + 焦点回 VLC 主页
        public void ExitPlayer()
        {
            HideEmbed();
            RequestExtWake();
            Task.Run(() => { try { VlcHttpCmd("pl_forcepause"); } catch { } });
            ActivateVlcSafe();
            Log("彻底退出播放屏：已收起并暂停，取消菜单对号，回到 VLC 主界面");
        }
        // 进入/唤回：展开播放屏 + 若处于暂停则幂等续播 + 置前 VLC
        public void EnterPlayer()
        {
            ShowEmbed();
            ActivateVlcSafe();
            Task.Run(() => { try { VlcHttpCmd("pl_forceresume"); } catch { } });
            Log("进入/唤回播放屏：已展开并按需续播");
        }
        // 展开/收起共用同一个快捷键：按一下收起、再按一下展开
        public void TogglePlayScreen()
        {
            if (_embedShown) CollapsePlayer(); else EnterPlayer();
        }
        public void ToggleFull() { TogglePlayScreen(); }

        protected override void WndProc(ref Message m)
        {
            if (m.Msg == WM_HOTKEY)
            {
                int id = m.WParam.ToInt32();
                if (id == HOTKEY_ID_TOGGLE) { TogglePlayScreen(); return; }
                if (id == HOTKEY_ID_ENTER) { EnterPlayer(); return; }
                if (id == HOTKEY_ID_COLLAPSE) { CollapsePlayer(); return; }
                if (id == HOTKEY_ID_EXIT) { ExitPlayer(); return; }
            }
            if (m.Msg == WM_APP_TOGGLE) { TogglePlayScreen(); return; }
            if (m.Msg == WM_APP_SHOW) { EnterPlayer(); return; }
            if (m.Msg == WM_APP_HIDE) { CollapsePlayer(); return; }
            if (m.Msg == WM_APP_COLLAPSE) { CollapsePlayer(); return; }
            if (m.Msg == WM_APP_EXIT) { ExitPlayer(); return; }
            base.WndProc(ref m);
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            _closing = true;
            try { UnregisterAllHotkeys(); } catch { }
            try { if (_embedTimer != null) { _embedTimer.Stop(); _embedTimer.Dispose(); _embedTimer = null; } } catch { }
            base.OnFormClosing(e);
        }

        protected override void OnClosed(EventArgs e)
        {
            try { UnregisterAllHotkeys(); } catch { }
            Log("窗体已真正关闭退出");
            base.OnClosed(e);
        }
    }

    public class ScreenAppContext : ApplicationContext
    {
        private ScreenForm _form;
        public ScreenAppContext(ScreenForm f)
        {
            _form = f;
            // 不赋给 base.MainForm，因此消息循环绝不会自动调用 f.Show()
            _form.Disposed += (s, e) => { try { ExitThread(); } catch { } };
            _form.StartEmbeddedInit(); // 立即开始嵌入与 WebView2 初始化（内部用 BeginInvoke 保证在消息循环中执行）
        }
    }

    public class Program
    {
        [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr l);
        [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr p, EnumProc cb, IntPtr l);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
        [DllImport("user32.dll")] static extern int GetWindowTextLength(IntPtr h);
        [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
        [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);
        [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
        [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr h, int c);
        [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
        delegate bool EnumProc(IntPtr h, IntPtr l);

        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);

        private static IntPtr FindEmbedWindow(int targetPid)
        {
            IntPtr found = IntPtr.Zero;
            EnumWindows((top, l) =>
            {
                uint pid;
                GetWindowThreadProcessId(top, out pid);
                // 顶层窗口可能是 VLC 主窗口（PID 不同），不能按 PID 过滤；只按标题+子窗口 PID 匹配
                var sb = new StringBuilder(256); GetWindowText(top, sb, 256);
                if (sb.ToString() == "音乐聚合播放器") { found = top; return false; }
                EnumChildWindows(top, (child, l2) =>
                {
                    uint cpid;
                    GetWindowThreadProcessId(child, out cpid);
                    if (targetPid > 0 && cpid != (uint)targetPid) return true;
                    var sb2 = new StringBuilder(256); GetWindowText(child, sb2, 256);
                    if (sb2.ToString() == "音乐聚合播放器") { found = child; return false; }
                    return true;
                }, IntPtr.Zero);
                return found == IntPtr.Zero;
            }, IntPtr.Zero);
            return found;
        }

        internal static void ActivateVlc()
        {
            IntPtr vlc = IntPtr.Zero;
            EnumWindows((h, l) =>
            {
                var sb = new StringBuilder(256); GetWindowText(h, sb, 256);
                if (IsWindowVisible(h) && sb.ToString().EndsWith("VLC media player")) { vlc = h; return false; }
                return true;
            }, IntPtr.Zero);
            if (vlc != IntPtr.Zero)
            {
                if (IsIconic(vlc)) ShowWindowAsync(vlc, 9);
                SetForegroundWindow(vlc);
            }
        }

        [STAThread]
        public static void Main(string[] args)
        {
            ScreenForm.EnableHighDpi();
            bool isClose = args != null && args.Any(a => a == "/close" || a == "/hide");
            bool isOpen = args != null && args.Any(a => a == "/open" || a == "/enter");
            bool isCollapse = args != null && args.Any(a => a == "/collapse");
            bool isExit = args != null && args.Any(a => a == "/exit");
            bool isHidden = args != null && args.Any(a => a == "/hidden");
            string errLog = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "vlc", "lua", "http", "music", "client", "screen_error.log");
            Action<string> writeErr = (txt) => { try { File.AppendAllText(errLog, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss.fff ") + txt + "\r\n", Encoding.UTF8); } catch { } };

            bool createdNew;
            using (Mutex mutex = new Mutex(true, @"Local\MusicPluginScreen_UniqueMutex", out createdNew))
            {
                try
                {
                    var others = Process.GetProcessesByName("MusicScreen").Where(p => p.Id != Process.GetCurrentProcess().Id).ToList();
                    if (others.Count > 0 || !createdNew)
                    {
                        if (isHidden) return;
                        int targetPid = others.Count > 0 ? others[0].Id : -1;
                        IntPtr hw = targetPid > 0 ? FindEmbedWindow(targetPid) : FindEmbedWindow(-1);
                        for (int i = 0; i < 20 && hw == IntPtr.Zero && targetPid > 0; i++)
                        {
                            Thread.Sleep(100);
                            hw = FindEmbedWindow(targetPid);
                        }
                        if (hw != IntPtr.Zero)
                        {
                            if (isClose) PostMessage(hw, ScreenForm.WM_APP_HIDE, IntPtr.Zero, IntPtr.Zero);
                            else if (isOpen) PostMessage(hw, ScreenForm.WM_APP_SHOW, IntPtr.Zero, IntPtr.Zero);
                            else if (isCollapse) PostMessage(hw, ScreenForm.WM_APP_COLLAPSE, IntPtr.Zero, IntPtr.Zero);
                            else if (isExit) PostMessage(hw, ScreenForm.WM_APP_EXIT, IntPtr.Zero, IntPtr.Zero);
                            else PostMessage(hw, ScreenForm.WM_APP_TOGGLE, IntPtr.Zero, IntPtr.Zero);
                        }
                        if (isOpen) ActivateVlc();
                        return;
                    }

                    if ((isClose || isCollapse || isExit) && !isHidden) return;

                    Application.EnableVisualStyles();
                    Application.SetCompatibleTextRenderingDefault(false);
                    ScreenForm.StartShown = !isHidden; // 首次启动默认展开；/hidden 后台驻留收全局热键不弹界面
                    Application.ThreadException += (s, e) => writeErr("UI 线程异常: " + e.Exception.ToString());
                    AppDomain.CurrentDomain.UnhandledException += (s, e) => writeErr("未捕获异常: " + (e.ExceptionObject != null ? e.ExceptionObject.ToString() : "unknown"));
                    var sf = new ScreenForm();
                    Application.Run(new ScreenAppContext(sf));
                }
                catch (Exception ex)
                {
                    writeErr("Main 异常: " + ex.ToString());
                }
                finally
                {
                    try { if (createdNew) mutex.ReleaseMutex(); } catch { }
                    Environment.Exit(0);
                }
            }
        }
    }
}
