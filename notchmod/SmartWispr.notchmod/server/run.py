#!/usr/bin/env python3
"""SmartWispr for SmartNotch: an HTTP + server-sent events bridge to the SmartWispr engine.

The engine is the SmartWispr app itself, started with --notchmod-engine. It speaks one command per line on
stdin and one JSON event per line on stdout. Settings and history are shared with the SmartWispr app.
"""

import argparse
import base64
import json
import mimetypes
import os
import queue
import signal
import subprocess
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

SERVER_DIR = os.path.dirname(os.path.abspath(__file__))
ENGINE_BIN = os.path.join(SERVER_DIR, "smartwispr-engine")

# SmartNotch shows choice options exactly as written, so they're readable labels mapped to engine values here.
MODEL_IDS = {
    "Apple On-Device": "apple",
    "NVIDIA Parakeet v3": "parakeetV3",
    "NVIDIA Parakeet Ultra": "parakeetUltra",
    "Parakeet Redux (macOS 15+)": "parakeetRedux",
    "Phonon-2 · English (macOS 15+)": "phonon2",
    "Phonon-2.5 (macOS 15+)": "phonon25",
    "Bark 3 Clean · English (macOS 15+)": "bark3Clean",
    "Bark 3 Verbatim · English (macOS 15+)": "bark3",
}
LANGUAGES = {
    "English (US)": "en-US", "English (India)": "en-IN", "English (UK)": "en-GB", "Hindi": "hi-IN",
    "Spanish": "es-ES", "French": "fr-FR", "German": "de-DE", "Japanese": "ja-JP",
}
CLEANUP = {"Off": "off", "Light": "light", "Smart": "smart"}
SILENCE = {"Never": "0", "2 seconds": "2", "4 seconds": "4", "8 seconds": "8"}


def mapped(table):
    # Accepts the label or the raw value (older settings files and the card send raw values).
    return lambda v: table.get(str(v), str(v))


def b64(value):
    return base64.b64encode(str(value or "").encode("utf-8")).decode("ascii")


# Mod setting -> (engine command, how to turn the value into its argument).
ENGINE_COMMANDS = {
    "speechModel": ("engine", mapped(MODEL_IDS)),
    "language": ("lang", mapped(LANGUAGES)),
    "microphone": ("micname", lambda v: str(v or "").strip()),
    "micDevice": ("mic", str),
    "autoPaste": ("autopaste", "bool"),
    "cleanupMode": ("cleanup", mapped(CLEANUP)),
    "voiceCommands": ("commands", "bool"),
    "customWords": ("words", b64),
    "perAppStyle": ("perapp", "bool"),
    "learnCorrections": ("learn", "bool"),
    "restoreClipboard": ("restoreclip", "bool"),
    "duckAudio": ("duck", "bool"),
    "silenceTimeout": ("silence", mapped(SILENCE)),
    "soundCues": ("sounds", "bool"),
    "keepHistory": ("keephistory", "bool"),
    "globalHotkeys": ("hotkeys", "bool"),
}

DEFAULT_SETTINGS = {
    "speechModel": "Apple On-Device",
    "language": "English (US)",
    "microphone": "",
    "micDevice": "",
    "autoPaste": True,
    "cleanupMode": "Light",
    "voiceCommands": True,
    "customWords": "",
    "perAppStyle": True,
    "learnCorrections": True,
    "restoreClipboard": True,
    "duckAudio": False,
    "silenceTimeout": "4 seconds",
    "soundCues": False,
    "keepHistory": True,
    "globalHotkeys": True,
    "showLiveWaveform": True,
}


def as_bool(value):
    if isinstance(value, str):
        return value.lower() in ("1", "true", "yes", "on")
    return bool(value)


class Bridge:
    def __init__(self):
        self.settings_file = os.environ.get("NOTCHMOD_SETTINGS_FILE", "")
        self.lock = threading.Lock()
        self.subscribers = []
        self.settings = dict(DEFAULT_SETTINGS)
        self.changed = set()  # settings the user set in SmartNotch or the card
        self.live = {
            "state": "idle", "error": "", "activeApp": "", "handsFree": False,
            "confirmed": "", "provisional": "", "words": 0, "wpm": 0, "duration": 0.0,
            "rms": 0.0, "bands": [0.06] * 16, "lastFinal": None,
        }
        self.engine_info = {"accessibility": True, "speechAuth": "unknown", "version": "", "hotkey": None}
        self.history = []
        self.history_total = 0
        self.words_today = 0
        self.markdown = ""
        self.devices = []
        self.models = {"models": [], "selected": "apple", "status": "idle", "progress": 0}
        self.proc = None
        self.proc_lock = threading.RLock()
        self._load_settings_file()
        self._start_engine()

    # Settings

    def _load_settings_file(self):
        if not self.settings_file or not os.path.isfile(self.settings_file):
            return
        try:
            with open(self.settings_file, "r", encoding="utf-8") as fh:
                raw = json.load(fh)
            values = raw.get("values", raw) if isinstance(raw, dict) else {}
            for key in DEFAULT_SETTINGS:
                if isinstance(values, dict) and values.get(key) is not None:
                    self.settings[key] = values[key]
                    self.changed.add(key)
        except Exception:
            pass

    def _push_settings(self, keys):
        for key in keys:
            if key not in ENGINE_COMMANDS:
                continue
            name, kind = ENGINE_COMMANDS[key]
            value = self.settings.get(key)
            arg = ("1" if as_bool(value) else "0") if kind == "bool" else kind(value)
            self.send(f"{name}:{arg}")

    def update_settings(self, patch):
        keys = []
        with self.lock:
            for key, value in (patch or {}).items():
                if key in DEFAULT_SETTINGS:
                    self.settings[key] = value
                    self.changed.add(key)
                    keys.append(key)
        self._push_settings(keys)
        self.broadcast({"type": "settings", "settings": dict(self.settings)})

    # Engine process

    def _start_engine(self):
        if not os.path.isfile(ENGINE_BIN):
            self.live["state"] = "error"
            self.live["error"] = "The SmartWispr engine is missing from this mod. Reinstall SmartWispr.notchmod."
            return
        self.proc = subprocess.Popen(
            [ENGINE_BIN, "--notchmod-engine"],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, bufsize=1,
        )
        threading.Thread(target=self._read_engine, args=(self.proc,), daemon=True).start()
        # The mod keeps its own settings, so all of them are sent (a card-picked mic only if one was picked).
        keys = [k for k in ENGINE_COMMANDS if k != "micDevice" or "micDevice" in self.changed]
        self._push_settings(keys)

    def send(self, command):
        with self.proc_lock:
            if not self.proc or self.proc.poll() is not None:
                self._start_engine()
            try:
                self.proc.stdin.write(command + "\n")
                self.proc.stdin.flush()
            except Exception:
                pass

    def _read_engine(self, proc):
        for line in proc.stdout:
            line = line.strip()
            if not line:
                continue
            try:
                event = json.loads(line)
            except Exception:
                continue
            self._handle(event)

    def _handle(self, event):
        kind = event.get("type")
        with self.lock:
            live = self.live
            if kind == "ready":
                self.engine_info.update({k: event.get(k) for k in ("accessibility", "speechAuth", "version")})
            elif kind == "hotkey":
                self.engine_info["hotkey"] = event
            elif kind == "status":
                live["state"] = event.get("state", "idle")
                live["error"] = event.get("message", "") if live["state"] == "error" else ""
                if live["state"] == "listening":
                    live.update(confirmed="", provisional="", words=0, wpm=0, duration=0.0,
                                activeApp=event.get("app", ""), handsFree=bool(event.get("handsFree")))
                elif live["state"] == "idle":
                    live.update(rms=0.0, bands=[0.06] * 16)
            elif kind == "levels":
                live["rms"] = float(event.get("rms", 0.0))
                if isinstance(event.get("bands"), list):
                    live["bands"] = event["bands"]
                live["duration"] = float(event.get("duration", live["duration"]))
            elif kind == "partial":
                for key in ("confirmed", "provisional", "words", "wpm", "duration"):
                    if key in event:
                        live[key] = event[key]
            elif kind == "final":
                live.update(confirmed=event.get("text", ""), provisional="", words=event.get("words", 0),
                            wpm=event.get("wpm", 0), duration=event.get("duration", 0.0), lastFinal=event)
            elif kind == "history":
                self.history = event.get("items", [])
                self.history_total = event.get("total", len(self.history))
                self.words_today = event.get("wordsToday", 0)
                self.markdown = event.get("markdown", "")
            elif kind == "devices":
                self.devices = event.get("devices", [])
            elif kind == "models":
                self.models = {k: event.get(k) for k in ("models", "selected", "status", "progress")}
        if kind == "history":
            # The card gets the list without the Markdown export, which it asks for on demand.
            event = {k: v for k, v in event.items() if k != "markdown"}
        self.broadcast(event)

    # Server-sent events

    def broadcast(self, event):
        payload = f"data: {json.dumps(event)}\n\n"
        with self.lock:
            subscribers = list(self.subscribers)
        for q in subscribers:
            try:
                q.put_nowait(payload)
            except queue.Full:
                self.unsubscribe(q)

    def subscribe(self):
        q = queue.Queue(maxsize=256)
        with self.lock:
            self.subscribers.append(q)
        return q

    def unsubscribe(self, q):
        with self.lock:
            if q in self.subscribers:
                self.subscribers.remove(q)

    def reload_settings(self):
        """SmartNotch writes its settings file when you change a setting; apply what changed."""
        before = dict(self.settings)
        self._load_settings_file()
        changed = [k for k in DEFAULT_SETTINGS if self.settings.get(k) != before.get(k)]
        if changed:
            self._push_settings(changed)
            self.broadcast({"type": "settings", "settings": dict(self.settings)})

    def snapshot(self):
        with self.lock:
            return {
                **self.live,
                **self.engine_info,
                "settings": dict(self.settings),
                "history": self.history,
                "historyTotal": self.history_total,
                "wordsToday": self.words_today,
                "devices": self.devices,
                "models": self.models,
            }

    # Actions

    def toggle(self):
        if self.live["state"] in ("listening", "transcribing"):
            self.send("stop")
            return "stopping"
        self.send("start")
        return "starting"

    def paste(self, text, press_return=False):
        encoded = base64.b64encode(text.encode("utf-8")).decode("ascii")
        self.send(("paste_enter:" if press_return else "paste:") + encoded)

    def copy(self, text):
        self.send("copy:" + base64.b64encode(text.encode("utf-8")).decode("ascii"))

    def shutdown(self):
        try:
            self.send("quit")
            time.sleep(0.2)
            if self.proc and self.proc.poll() is None:
                self.proc.terminate()
        except Exception:
            pass


def make_handler(bridge, web_dir):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def _json(self, obj, code=200):
            body = json.dumps(obj).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

        def _body(self):
            length = int(self.headers.get("Content-Length") or 0)
            if length <= 0:
                return {}
            try:
                return json.loads(self.rfile.read(length).decode("utf-8"))
            except Exception:
                return {}

        def _last_text(self):
            return bridge.history[0]["text"] if bridge.history else ""

        def do_GET(self):
            path = urllib.parse.urlparse(self.path).path
            if path == "/healthz":
                return self._json({"ok": True, "service": "smartwispr", "state": bridge.live["state"]})
            if path == "/api/state":
                return self._json(bridge.snapshot())
            if path == "/api/toggle":
                return self._json({"ok": True, "action": bridge.toggle()})
            if path == "/api/copy-last":
                text = self._last_text()
                if text:
                    bridge.copy(text)
                return self._json({"ok": bool(text), "text": text})
            if path == "/api/paste-last":
                text = self._last_text()
                if text:
                    bridge.paste(text)
                return self._json({"ok": bool(text)})
            if path == "/api/export":
                body = (bridge.markdown or "# SmartWispr dictations\n").encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "text/markdown; charset=utf-8")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
            if path == "/api/events":
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream; charset=utf-8")
                self.send_header("Cache-Control", "no-cache")
                self.send_header("Connection", "keep-alive")
                self.end_headers()
                q = bridge.subscribe()
                try:
                    first = {"type": "snapshot", "snapshot": bridge.snapshot()}
                    self.wfile.write(f"data: {json.dumps(first)}\n\n".encode("utf-8"))
                    self.wfile.flush()
                    while True:
                        try:
                            self.wfile.write(q.get(timeout=15).encode("utf-8"))
                        except queue.Empty:
                            self.wfile.write(b": keepalive\n\n")
                        self.wfile.flush()
                except Exception:
                    pass
                finally:
                    bridge.unsubscribe(q)
                return
            self._static(path)

        def _static(self, path):
            rel = path.lstrip("/") or "index.html"
            root = os.path.realpath(web_dir)
            target = os.path.realpath(os.path.join(root, rel))
            if not target.startswith(root + os.sep) or not os.path.isfile(target):
                target = os.path.join(root, "index.html")
            mime, _ = mimetypes.guess_type(target)
            with open(target, "rb") as fh:
                data = fh.read()
            self.send_response(200)
            self.send_header("Content-Type", (mime or "application/octet-stream") + "; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(data)

        def do_POST(self):
            path = urllib.parse.urlparse(self.path).path
            body = self._body()
            text = str(body.get("text") or "").strip() if isinstance(body, dict) else ""
            simple = {"/api/start": "start", "/api/stop": "stop", "/api/cancel": "cancel",
                      "/api/clear-history": "clear_history", "/api/devices": "devices", "/api/models": "models"}
            if path in simple:
                bridge.send(simple[path])
                return self._json({"ok": True})
            if path == "/api/toggle":
                return self._json({"ok": True, "action": bridge.toggle()})
            if path == "/api/paste":
                if text:
                    bridge.paste(text, press_return=bool(body.get("sendReturn")))
                return self._json({"ok": bool(text)})
            if path == "/api/copy":
                if text:
                    bridge.copy(text)
                return self._json({"ok": bool(text)})
            if path == "/api/settings":
                bridge.update_settings(body if isinstance(body, dict) else {})
                return self._json({"ok": True, "settings": bridge.settings})
            if path == "/api/download":
                bridge.send("download:" + str(body.get("model", "")))
                return self._json({"ok": True})
            if path == "/api/copy-last":
                last = self._last_text()
                if last:
                    bridge.copy(last)
                return self._json({"ok": bool(last), "text": last})
            self._json({"ok": False, "error": "Not found"}, code=404)

        def do_DELETE(self):
            path = urllib.parse.urlparse(self.path).path
            if path.startswith("/api/history/"):
                bridge.send("delete:" + path[len("/api/history/"):])
                return self._json({"ok": True})
            self._json({"ok": False}, code=404)

    return Handler


def watch_settings(bridge):
    path = bridge.settings_file
    last = None
    while path:
        try:
            mtime = os.path.getmtime(path)
            if last is not None and mtime != last:
                bridge.reload_settings()
            last = mtime
        except OSError:
            pass
        time.sleep(1)


def watch_parent(bridge, server):
    ppid = os.environ.get("NOTCHMOD_PARENT_PID", "")
    if not ppid.isdigit():
        return
    while True:
        time.sleep(3)
        try:
            os.kill(int(ppid), 0)
        except OSError:
            bridge.shutdown()
            server.shutdown()
            os._exit(0)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--data", type=str, default="")
    parser.add_argument("--web", type=str, required=True)
    args = parser.parse_args()

    bridge = Bridge()
    server = ThreadingHTTPServer(("127.0.0.1", args.port), make_handler(bridge, args.web))

    def stop(*_):
        bridge.shutdown()
        os._exit(0)

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    threading.Thread(target=watch_parent, args=(bridge, server), daemon=True).start()
    threading.Thread(target=watch_settings, args=(bridge,), daemon=True).start()
    server.serve_forever()


if __name__ == "__main__":
    main()
