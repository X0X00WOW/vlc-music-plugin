# -*- coding: utf-8 -*-
"""
VLC 音乐聚合播放器 · 神经网络语音朗读微型本地服务
仅监听 127.0.0.1:18090，供本机播放器彩蛋「时光文心签」朗读使用。
特点：pythonw 无窗口常驻、内存+磁盘双层缓存、持久 asyncio 事件循环、并发限速保护。
"""
import os
import sys
import re
import json
import time
import hashlib
import asyncio
import threading
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
DEPS = os.path.join(HERE, "tts_deps")
if os.path.isdir(DEPS) and DEPS not in sys.path:
    sys.path.insert(0, DEPS)

CACHE_DIR = os.path.join(HERE, "tts_cache")
os.makedirs(CACHE_DIR, exist_ok=True)

ALLOWED_VOICES = {
    "zh-CN-XiaoxuanNeural",
    "zh-CN-XiaoxiaoNeural",
    "zh-CN-YunyangNeural",
    "zh-CN-YunxiNeural",
    "zh-CN-XiaoyiNeural",
    "zh-CN-XiaomengNeural",
    "zh-CN-YunjianNeural",
}

import edge_tts  # noqa: E402

_loop = asyncio.new_event_loop()
_sem = asyncio.Semaphore(2)  # created inside loop thread on first use? asyncio.Semaphore in py3.10+ binds lazily


def _run_loop():
    asyncio.set_event_loop(_loop)
    _loop.run_forever()


_loop_thread = threading.Thread(target=_run_loop, name="edge-tts-loop", daemon=True)
_loop_thread.start()

_mem_cache = {}
_mem_order = []
_cache_lock = threading.Lock()
_warm_lock = threading.Lock()
_warmed = False


def _is_mp3(b):
    if not b or len(b) < 800:
        return False
    return b[:3] == b"ID3" or (b[0] == 0xFF and (b[1] & 0xE0) == 0xE0)


def _cache_paths(key):
    h = hashlib.sha1(key.encode("utf-8")).hexdigest()
    return h, os.path.join(CACHE_DIR, h + ".mp3")


def _cache_get(key):
    with _cache_lock:
        if key in _mem_cache:
            return _mem_cache[key]
    _, fp = _cache_paths(key)
    try:
        if os.path.exists(fp):
            b = open(fp, "rb").read()
            if _is_mp3(b):
                with _cache_lock:
                    _mem_cache[key] = b
                    _mem_order.append(key)
                    if len(_mem_order) > 300:
                        old = _mem_order.pop(0)
                        _mem_cache.pop(old, None)
                return b
    except Exception:
        pass
    return None


def _cache_put(key, b):
    if not _is_mp3(b):
        return
    with _cache_lock:
        if key not in _mem_cache:
            _mem_order.append(key)
        _mem_cache[key] = b
        while len(_mem_order) > 300:
            old = _mem_order.pop(0)
            _mem_cache.pop(old, None)
    try:
        _, fp = _cache_paths(key)
        tmp = fp + ".tmp"
        with open(tmp, "wb") as f:
            f.write(b)
        os.replace(tmp, fp)
    except Exception:
        pass


async def _synth_once(text, voice, rate, pitch):
    comm = edge_tts.Communicate(text, voice=voice, rate=rate, pitch=pitch)
    chunks = []
    async for item in comm.stream():
        if item.get("type") == "audio":
            chunks.append(item["data"])
    data = b"".join(chunks)
    if not _is_mp3(data):
        raise RuntimeError("empty or non-mp3 stream")
    return data

async def _synth_async(text, voice, rate, pitch):
    async with _sem:
        for attempt in range(2):
            try:
                return await asyncio.wait_for(_synth_once(text, voice, rate, pitch), timeout=14)
            except Exception:
                if attempt == 1:
                    raise
                await asyncio.sleep(0.45)


def _warm_connections():
    global _warmed
    with _warm_lock:
        if _warmed:
            return
        try:
            # 提前把晓晓音色连接打通一次（结果写入缓存也无妨），后续用户首次朗读更快
            fut = asyncio.run_coroutine_threadsafe(
                _synth_async("欢迎来到时光电台。", "zh-CN-XiaoxiaoNeural", "-6%", "+0Hz"), _loop
            )
            fut.result(timeout=20)
            _warmed = True
        except Exception:
            pass


_HOST_PROC_CACHE = {"t": 0, "pids": []}
_HOST_PROC_LOCK = threading.Lock()
_LAUNCH_MUTEX = threading.Lock()


def _music_host_pids():
    """纯 ctypes 快照查询 MusicScreen.exe 进程 PID（不启动 tasklist 等任何子进程）。"""
    now = time.time()
    with _HOST_PROC_LOCK:
        if now - _HOST_PROC_CACHE["t"] < 1.5:
            return list(_HOST_PROC_CACHE["pids"])
    pids = []
    try:
        import ctypes
        from ctypes import wintypes
        k32 = ctypes.windll.kernel32
        TH32CS_SNAPPROCESS = 0x00000002

        class PROCESSENTRY32(ctypes.Structure):
            _fields_ = [
                ("dwSize", wintypes.DWORD),
                ("cntUsage", wintypes.DWORD),
                ("th32ProcessID", wintypes.DWORD),
                ("th32DefaultHeapID", ctypes.c_void_p),
                ("th32ModuleID", wintypes.DWORD),
                ("cntThreads", wintypes.DWORD),
                ("th32ParentProcessID", wintypes.DWORD),
                ("pcPriClassBase", ctypes.c_long),
                ("dwFlags", wintypes.DWORD),
                ("szExeFile", ctypes.c_char * 260),
            ]

        snap = k32.CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0)
        if snap and snap != ctypes.c_void_p(-1).value:
            pe = PROCESSENTRY32()
            pe.dwSize = ctypes.sizeof(PROCESSENTRY32)
            k32.Process32First.argtypes = [ctypes.c_void_p, ctypes.POINTER(PROCESSENTRY32)]
            k32.Process32Next.argtypes = [ctypes.c_void_p, ctypes.POINTER(PROCESSENTRY32)]
            ok = k32.Process32First(snap, ctypes.byref(pe))
            while ok:
                try:
                    name = pe.szExeFile.decode("mbcs", errors="ignore").lower()
                except Exception:
                    name = ""
                if name == "musics screen.exe".replace(" ", "") or name == "musics creen.exe":
                    pass
                if name == "musicscreen.exe":
                    pids.append(int(pe.th32ProcessID))
                ok = k32.Process32Next(snap, ctypes.byref(pe))
            k32.CloseHandle(ctypes.c_void_p(snap))
    except Exception:
        pass
    with _HOST_PROC_LOCK:
        _HOST_PROC_CACHE["t"] = now
        _HOST_PROC_CACHE["pids"] = list(pids)
    return pids


def _launch_music_host_async():
    """后台线程无窗口拉起 MusicScreen.exe /open；已在跑则不重复启动。"""
    import subprocess as _sp

    def _worker():
        with _LAUNCH_MUTEX:
            try:
                with _HOST_PROC_LOCK:
                    _HOST_PROC_CACHE["t"] = 0  # 强制刷新缓存
                if _music_host_pids():
                    return
                exe = os.path.join(HERE, "MusicScreen.exe")
                if not os.path.isfile(exe):
                    return
                env = dict(os.environ)
                env["WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS"] = "--remote-debugging-port=9223"
                CREATE_NO_WINDOW = 0x08000000
                DETACHED_PROCESS = 0x00000008
                _sp.Popen(
                    [exe, "/open"],
                    cwd=HERE,
                    env=env,
                    stdin=_sp.DEVNULL,
                    stdout=_sp.DEVNULL,
                    stderr=_sp.DEVNULL,
                    close_fds=True,
                    creationflags=CREATE_NO_WINDOW | DETACHED_PROCESS,
                )
            except Exception:
                pass

    threading.Thread(target=_worker, name="music-host-launch", daemon=True).start()


class TTSHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        pass  # 静默日志，避免向何处输出句柄

    def _send_bytes(self, status, ctype, data):
        try:
            self.send_response(status)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Methods", "GET, OPTIONS")
            self.send_header("Access-Control-Allow-Headers", "*")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Connection", "close")
            self.end_headers()
            self.close_connection = True
            if self.command != "HEAD":
                self.wfile.write(data)
                self.wfile.flush()
        except Exception:
            self.close_connection = True

    def do_OPTIONS(self):
        self._send_bytes(200, "text/plain", b"")

    def do_GET(self):
        try:
            parsed = urllib.parse.urlsplit(self.path)
            path = parsed.path
            qs = urllib.parse.parse_qs(parsed.query)

            if path == "/launch_host":
                already = bool(_music_host_pids())
                if not already:
                    _launch_music_host_async()
                body = json.dumps({"ok": True, "already_running": already}).encode("utf-8")
                self._send_bytes(200, "application/json; charset=utf-8", body)
                return

            if path == "/ping":
                body = json.dumps({"ok": True, "engine": "edge-neural", "warmed": _warmed}).encode("utf-8")
                self._send_bytes(200, "application/json; charset=utf-8", body)
                return

            if path != "/tts":
                self._send_bytes(404, "application/json", b'{"ok":false,"msg":"not found"}')
                return

            voice = (qs.get("voice", ["zh-CN-XiaoxiaoNeural"])[0] or "").strip()
            if voice not in ALLOWED_VOICES:
                voice = "zh-CN-XiaoxiaoNeural"
            rate = (qs.get("rate", ["0%"])[0] or "0%").strip()
            if not re.match(r"^[+-]\d{1,2}%$", rate):
                rate = "0%"
            pitch = (qs.get("pitch", ["+0Hz"])[0] or "+0Hz").strip()
            if not re.match(r"^[+-]\d{1,2}Hz$", pitch):
                pitch = "+0Hz"
            text = (qs.get("text", [""])[0] or "").strip()
            if not text:
                self._send_bytes(400, "application/json", b'{"ok":false,"msg":"empty text"}')
                return
            if len(text) > 200:
                text = text[:200]

            key = f"{voice}|{rate}|{pitch}|{text}"
            cached = _cache_get(key)
            if cached is not None:
                self._send_bytes(200, "audio/mpeg", cached)
                return

            # 首次若尚未预热，尝试快速合成（后台预热不阻塞）
            fut = asyncio.run_coroutine_threadsafe(_synth_async(text, voice, rate, pitch), _loop)
            data = fut.result(timeout=15)
            _cache_put(key, data)
            self._send_bytes(200, "audio/mpeg", data)
        except Exception as e:
            msg = str(e).replace('"', "'")[:160]
            body = ('{"ok":false,"msg":"' + msg + '"}').encode("utf-8", errors="replace")
            try:
                self._send_bytes(502, "application/json; charset=utf-8", body)
            except Exception:
                pass


def main():
    # 清理 7 天前的磁盘缓存文件，避免无限增长
    try:
        now = time.time()
        for fn in os.listdir(CACHE_DIR):
            fp = os.path.join(CACHE_DIR, fn)
            if os.path.isfile(fp) and now - os.path.getmtime(fp) > 7 * 86400:
                os.remove(fp)
    except Exception:
        pass

    # 后台线程预热神经语音连接
    threading.Thread(target=_warm_connections, daemon=True).start()

    srv = ThreadingHTTPServer(("127.0.0.1", 18090), TTSHandler)
    srv.daemon_threads = True
    srv.serve_forever()


if __name__ == "__main__":
    main()
