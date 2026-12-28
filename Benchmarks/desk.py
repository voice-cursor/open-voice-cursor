"""The Mac as the benchmark sees it: scripts to its apps, the text on screen, and what a task left behind."""
import functools
import http.server
import json
import os
import shutil
import subprocess
import threading
import time
import urllib.parse
from pathlib import Path

HERE = Path(__file__).resolve().parent
RUNS = HERE / "runs"
DESKTOP = Path.home() / "Desktop"
DOWNLOADS = Path.home() / "Downloads"
# Apps whose windows a script can count and close. The others are quit after a task that started them.
WINDOWS = ["Google Chrome", "Finder", "TextEdit", "Terminal"]


def run(*args, timeout=20):
    try:
        return subprocess.run([str(a) for a in args], capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return subprocess.CompletedProcess(args, 124, "", "timed out")


def osa(script):
    """What the script returns. An app that does not answer is an error, never an empty result that a check may take
    for an answer."""
    out = run("osascript", "-e", script)
    if out.returncode:
        raise RuntimeError(out.stderr.strip()[-200:])
    return out.stdout.strip()


@functools.cache
def tool(name):
    """A Swift helper of this folder, compiled once per change."""
    source, out = HERE / f"{name}.swift", RUNS / "bin" / name
    if not out.exists() or out.stat().st_mtime < source.stat().st_mtime:
        out.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(["swiftc", "-O", str(source), "-o", str(out)], check=True)
    return str(out)


def ax(pid, *args):
    return run(tool("ax"), pid, *args, timeout=90)


def pid(path_part):
    """The process whose executable path ends with the text."""
    for line in run("ps", "-axo", "pid=,comm=").stdout.splitlines():
        number, _, path = line.strip().partition(" ")
        if path.endswith(path_part):
            return int(number)
    return None


def shown(app):
    """All the text an app shows, for a check. Empty when it does not run."""
    number = pid(f"/{app}")
    return ax(number, "tree").stdout if number else ""


def running(app):
    return osa(f'application "{app}" is running') == "true"


def chrome(what="URL"):
    return osa(f'tell application "Google Chrome" to get {what} of active tab of front window')


def chrome_urls():
    return osa('tell application "Google Chrome" to get URL of tabs of windows')


def browse(address):
    """The address in a new Chrome window, in front."""
    osa(f'tell application "Google Chrome"\nactivate\nmake new window\nset URL of active tab of front window to "{address}"\nend tell')
    time.sleep(4)
    # Chrome gives its empty tab one of two names.
    plain = lambda url: url.rstrip("/").replace("chrome://new-tab-page", "chrome://newtab")
    if plain(chrome()) != plain(address):
        raise RuntimeError(f"Chrome shows {chrome()} in front, not {address}")


def textedit():
    return osa('tell application "TextEdit" to get text of every document') if running("TextEdit") else ""


def dark():
    return run("defaults", "read", "-g", "AppleInterfaceStyle").stdout.strip() == "Dark"


def set_dark(on):
    osa(f'tell application "System Events" to tell appearance preferences to set dark mode to {str(on).lower()}')
    time.sleep(1)


def read(path):
    try:
        return Path(path).read_text(errors="replace")
    except OSError:
        return ""


def screenshot(path):
    run("screencapture", "-x", "-t", "jpg", path)


def windows():
    out = {}
    for app in WINDOWS:
        if running(app):
            out[app] = set(osa(f'tell application "{app}" to get id of every window').replace(" ", "").split(",")) - {""}
    return out


def close_new(before):
    """Closes the windows that a task opened, without saving. Windows from before the task stay."""
    for app, now in windows().items():
        for number in now - before.get(app, set()):
            saving = "" if app in ("Finder", "Google Chrome") else " saving no"
            osa(f'tell application "{app}" to close window id {number}{saving}')


def move(paths, folder):
    folder.mkdir(parents=True, exist_ok=True)
    for path in paths:
        shutil.move(str(path), str(folder / path.name))


def collect(mark, folder):
    """Moves what a task made, by the number in its name, off the Desktop and out of Downloads. Deletes nothing."""
    for place in (DESKTOP, DOWNLOADS):
        made = [path for path in place.iterdir() if mark in path.name]
        if made:
            move(made, folder)


class Site:
    """A page with a form on this Mac. Keeps what is submitted in memory."""

    def __init__(self, page):
        site = self
        site.sent = []

        class Handler(http.server.BaseHTTPRequestHandler):
            def answer(self, body):
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.end_headers()
                self.wfile.write(body.encode())

            def do_GET(self):
                self.answer(page)

            def do_POST(self):
                body = self.rfile.read(int(self.headers.get("Content-Length", 0))).decode()
                site.sent.append({k: v[0] for k, v in urllib.parse.parse_qs(body).items()})
                self.answer("<h1>Form submitted</h1>")

            def log_message(self, *args):
                pass

        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        browse(f"http://127.0.0.1:{self.server.server_port}/")

    def close(self):
        self.server.shutdown()


class Watch:
    """Every click, scroll and key on this Mac with the process that made it, so that all agents are timed alike."""

    def __init__(self, path):
        self.path = Path(path)
        self.process = subprocess.Popen([tool("ax"), str(os.getpid()), "watch"], stdout=open(path, "w"))

    def rows(self):
        out = []
        for line in read(self.path).splitlines():
            parts = line.split()
            if len(parts) == 3:
                out.append((float(parts[0]), parts[1], int(parts[2])))
        return out

    def close(self):
        self.process.terminate()
        self.process.wait()


def rows(path):
    """The lines of a JSON Lines file, without a last line that is still being written."""
    out = []
    for line in read(path).splitlines():
        try:
            out.append(json.loads(line))
        except ValueError:
            pass
    return out
