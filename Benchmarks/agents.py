"""How the benchmark hands a request to each agent, sees that the agent is done, and reads its answer.

`say` returns the time at which the request was sent. `done` returns the time at which the agent itself ended the
request, or None while it works. Times are seconds since 1970."""
import datetime
import json
import os
import re
import sqlite3
import time
from pathlib import Path

import desk

ENDS = ("answer", "done", "ask", "cancel")


class Agent:
    def say(self, text, first):
        raise NotImplementedError

    def done(self, sent):
        raise NotImplementedError

    def answer(self, sent):
        return ""

    def trace(self, sent):
        """Requests to the model and other counts from the agent's own log, when it keeps one."""
        return {}

    def end(self):
        pass


def sent_at(result):
    """The time that `ax press` and `ax submit` print."""
    if result.returncode:
        raise RuntimeError(result.stdout.strip() or result.stderr.strip())
    return float(result.stdout.split()[-1])


class OpenVoiceCursor(Agent):
    """Typed into Home, as a person would, and into the capsule once a session runs. Reads the session recording, so
    "Record sessions" has to be on in Settings."""
    name = "ovc"
    recordings = Path.home() / "Library/Logs/Open Voice Cursor/recordings"

    def __init__(self):
        self.pid = desk.pid("/OpenVoiceCursorApp")
        if not self.pid:
            raise SystemExit("Open Voice Cursor does not run")
        self.bundle = desk.run("ps", "-o", "comm=", "-p", self.pid).stdout.split("/Contents/")[0]

    def say(self, text, first):
        if not first:
            desk.ax(self.pid, "press", "Type a request")
            time.sleep(0.4)
            return sent_at(desk.ax(self.pid, "submit", text, "Type a request"))
        desk.run("open", self.bundle)
        time.sleep(1)
        desk.ax(self.pid, "press", "Home")
        filled = desk.ax(self.pid, "fill", text)
        if filled.returncode:
            raise RuntimeError(filled.stdout)
        return sent_at(desk.ax(self.pid, "press", "Send"))

    def rows(self, sent):
        out = []
        for path in self.recordings.glob("*/events.jsonl"):
            if path.stat().st_mtime < sent:
                continue
            for row in desk.rows(path):
                row["at"] = datetime.datetime.fromisoformat(row["wall"].replace("Z", "+00:00")).timestamp()
                if row["at"] >= sent:
                    out.append(row)
        return out

    def last(self, sent):
        """The event that ended the request, with the words of the step that did it."""
        words = ""
        for row in self.rows(sent):
            if row["event"] == "paused":
                return dict(row, words="paused")
            if row["event"] == "do":
                words = row["step"]
            # The engine can turn an answer down, for one that was written before its picture. The task then goes on.
            if row["event"] == "did" and row.get("step") in ENDS and "not carried out" not in row.get("receipt", ""):
                return dict(row, words=words)
        return None

    def done(self, sent):
        row = self.last(sent)
        return row and row["at"]

    def answer(self, sent):
        return (self.last(sent) or {}).get("words", "")

    def trace(self, sent):
        kinds = [row["event"] for row in self.rows(sent)]
        return {"requests": kinds.count("plan"), "faults": kinds.count("fault"), "bad": kinds.count("badline")}

    def end(self):
        """The capsule's one button stops a running task first and then ends the session. Nothing may run on into the
        next attempt, so this makes sure."""
        for _ in range(8):
            shown = desk.ax(self.pid, "tree").stdout
            button = next((name for name in ("Stop task", "End session") if f"AXButton\t{name}" in shown), None)
            if not button:
                time.sleep(1)
                return
            desk.ax(self.pid, "press", button)
            time.sleep(0.7)
        raise SystemExit("the session of Open Voice Cursor does not end")


class Skydive(Agent):
    """OpenAI's Skydive, typed into its composer. Its own task list says when a request began and ended.
    It answers in a bubble at the pointer that cannot be read from outside, so questions need a look at the screenshot."""
    name = "skydive"

    def __init__(self):
        self.pid = desk.pid("/Skydive")
        if not self.pid:
            raise SystemExit("Skydive does not run")
        folder = Path.home() / "Library/Application Support/com.openai.sky.dive/Tasks"
        self.store = max(folder.glob("*/primary.sqlite3"), key=lambda path: path.stat().st_mtime)
        desk.ax(self.pid, "menu", "Stop Voice")

    def say(self, text, first):
        if first and "AXTextArea" not in desk.ax(self.pid, "tree").stdout:
            desk.ax(self.pid, "menu", "Show Composer")
            time.sleep(1)
        return sent_at(desk.ax(self.pid, "submit", text))

    def tasks(self, sent):
        base = sqlite3.connect(f"file:{self.store}?mode=ro", uri=True)
        try:
            found = [json.loads(row[0]) for row in base.execute("select record from tasks")]
        finally:
            base.close()
        return [task for task in found if task["created"] >= sent - 0.5]

    def done(self, sent):
        mine = self.tasks(sent)
        if mine and all("deactivated" in task for task in mine):
            return max(task["deactivated"] for task in mine)
        return None

    def trace(self, sent):
        return {"states": [f"{task.get('state')} {task.get('reason', '')}".strip() for task in self.tasks(sent)]}

    def end(self):
        desk.ax(self.pid, "menu", "Stop Skydive and Hide Composer")
        time.sleep(1.5)


class Traced(Agent):
    """An app that takes a request from a file and appends its events to a JSON Lines file. Set BENCH_REQUEST and
    BENCH_TRACE to the two paths. VoiceCursor's development build works this way."""
    name = "traced"

    def __init__(self):
        self.request, self.log = Path(os.environ["BENCH_REQUEST"]), Path(os.environ["BENCH_TRACE"])
        self.pid = int(re.sub(r"\D", "", self.log.stem) or 0)
        self.text = ""

    def say(self, text, first):
        self.text = text
        sent = time.time()
        self.request.write_text(text)
        return sent

    def rows(self):
        rows = desk.rows(self.log)
        start = max((i for i, row in enumerate(rows) if row["kind"] == "instructed" and row.get("text") == self.text), default=len(rows))
        return rows[start:]

    def last(self):
        return next((row for row in self.rows() if row["kind"] in ("ended", "paused", "stopped", "interrupted")), None)

    def done(self, sent):
        row = self.last()
        return row and sent + float(row["t"]) - float(self.rows()[0]["t"])

    def answer(self, sent):
        row = self.last() or {}
        return row.get("answer", "") or row.get("kind", "")

    def trace(self, sent):
        kinds = [row["kind"] for row in self.rows()]
        return {"requests": kinds.count("plan"), "faults": kinds.count("fault"), "bad": kinds.count("badline")}

    def end(self):
        self.request.write_text("@end")
        time.sleep(3)


ALL = {agent.name: agent for agent in (OpenVoiceCursor, Skydive, Traced)}
