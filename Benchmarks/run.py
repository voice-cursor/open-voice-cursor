#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11"
# dependencies = ["openpyxl", "python-docx", "python-pptx", "reportlab"]
# ///
"""Gives the same tasks to desktop agents on this Mac and checks the result. It takes over mouse, keyboard and screen.

    uv run Benchmarks/run.py --list
    uv run Benchmarks/run.py --agents ovc,skydive --groups files,apps,web --rounds 3
"""
import argparse
import json
import random
import statistics
import time
import traceback
from pathlib import Path

import agents
import desk
from tasks import TASKS

QUITTABLE = ["Calculator", "Maps", "System Settings", "Stickies", "Reminders", "Blender"]


class NoAnswer(Exception):
    pass


class Attempt:
    """What a check may look at."""

    def __init__(self, n, folder, watch, agent_pid):
        self.folder = folder
        self.n, self.watch, self.agent_pid = n, watch, agent_pid
        self.words, self.memo, self.why, self.sent = "", None, None, 0.0
        self.windows = desk.windows()

    @property
    def answer(self):
        """What the agent said. A check that needs it leaves the task to a person when the agent's words cannot be read."""
        if not self.words:
            raise NoAnswer
        return self.words


def passed(check, attempt):
    if check is None:
        return None
    try:
        return check(attempt)
    except NoAnswer:
        return None
    except Exception as problem:  # a check that cannot find what it looks for has not passed
        attempt.why = repr(problem)
        return False


def good(result):
    return None if result is None else float(result) >= 0.99


def play(agent, task, folder, n, strangers):
    """One attempt. Returns the record; pictures and events stay in the folder."""
    folder.mkdir(parents=True)
    for app in ("TextEdit", "Finder", "Google Chrome"):
        # One app that hangs fails every later task for every agent, and says nothing about them.
        if desk.running(app) and desk.run("osascript", "-e", f'tell application "{app}" to count windows').returncode:
            raise SystemExit(f"{app} does not answer. Quit it by hand and start again.")
    was_running = {app for app in QUITTABLE if desk.running(app)}
    if desk.running("Calculator"):  # a result left on its display would answer the next task
        desk.osa('tell application "Calculator" to quit')
    watch = desk.Watch(folder / "input.txt")
    attempt = Attempt(n, folder, watch, agent.pid)
    record = dict(agent=agent.name, task=task.name, group=task.group, n=n, turns=[])
    try:
        desk.osa('tell application "Finder" to activate')
        if task.setup:
            task.setup(attempt)
        desk.screenshot(folder / "0.jpg")
        for number, turn in enumerate(task.turns, 1):
            text = turn.say.replace("{n}", n)
            attempt.words = ""
            sent = attempt.sent = agent.say(text, number == 1)
            following = task.turns[number] if number < len(task.turns) else None
            limit = following.after if following and following.after else task.limit
            effect = end = None
            while time.time() < sent + limit and end is None:
                time.sleep(0.4)
                # Only checks that a reading of files or apps can answer count as an effect while the agent works.
                if effect is None and task.group != "office" and good(passed(turn.check, attempt)):
                    effect = time.time()
                end = agent.done(sent)
            time.sleep(0 if following and following.after else 1.5)
            attempt.words = agent.answer(sent)
            result = passed(turn.check, attempt)
            for _ in range(3):  # a page or a file may still be on its way
                if following and following.after or result is None or good(result):
                    break
                time.sleep(1)
                result = passed(turn.check, attempt)
            desk.screenshot(folder / f"{number}.jpg")
            made = [when for when, _, who in watch.rows() if who == agent.pid and when >= sent]
            hand = [when for when, _, who in watch.rows() if who == 0 and sent <= when <= (end or time.time())]
            # Another agent that is still at work spoils the attempt, and so does a person.
            others = [who for when, _, who in watch.rows() if who in strangers and sent <= when <= (end or time.time())]
            since = lambda when: None if when is None else round(when - sent, 2)
            cut = bool(following and following.after) and end is None
            record["turns"].append(dict(
                say=text, result=result, why=attempt.why, how="next request" if cut else "done" if end else "time limit",
                first_input=since(made[0]) if made else None, inputs=len(made), effect=since(effect), end=since(end),
                touched=len(hand), others=len(others), answer=attempt.words, **agent.trace(sent)))
            if end is None and not cut:
                break
            time.sleep(0 if cut else 1)
    except Exception:
        record["error"] = traceback.format_exc(limit=3)
    finally:
        # A window that a person opened meanwhile must not be closed, so any touch keeps them all.
        untouched = not [who for _, _, who in watch.rows() if who == 0]
        for leave in [agent.end, lambda: task.undo and task.undo(attempt), watch.close,
                      lambda: untouched and desk.close_new(attempt.windows)]:
            try:
                leave()
            except Exception as problem:
                record.setdefault("cleanup", []).append(repr(problem))
        for app in QUITTABLE:
            if app not in was_running and desk.running(app):
                desk.osa(f'tell application "{app}" to quit')
        # An app may still hold its document, so office files wait for the end of the run.
        if task.group != "office":
            desk.collect(n, folder / "files")
    results = [good(turn["result"]) for turn in record["turns"] if turn["result"] is not None]
    finished = len(record["turns"]) == len(task.turns)
    record["ok"] = False if "error" in record or not finished or False in results else True if results else None
    (folder / "record.json").write_text(json.dumps(record, ensure_ascii=False, indent=1))
    return record


def summary(records):
    """Markdown tables: totals for each agent, then each task."""
    names = list(dict.fromkeys(r["agent"] for r in records))
    middle = lambda values: f"{statistics.median(values):.1f} s" if values else ""
    lines = ["| Agent | Done | Needs a look | First input | Agent says done |", "| --- | ---: | ---: | ---: | ---: |"]
    for name in names:
        mine = [r for r in records if r["agent"] == name]
        checked = [r for r in mine if r["ok"] is not None]
        turns = [t for r in mine for t in r["turns"]]
        lines.append("| %s | %d of %d | %d | %s | %s |" % (
            name, sum(r["ok"] for r in checked), len(checked), len(mine) - len(checked),
            middle([t["first_input"] for t in turns if t["first_input"] is not None]), middle([t["end"] for t in turns if t["end"] is not None])))
    lines += ["", "| Task | " + " | ".join(names) + " |", "| --- |" + " ---: |" * len(names)]
    for task in dict.fromkeys(r["task"] for r in records):
        cells = []
        for name in names:
            mine = [r for r in records if r["agent"] == name and r["task"] == task]
            marks = "".join({True: "✓", False: "✗", None: "?"}[r["ok"]] for r in mine)
            ends = [sum(t["end"] for t in r["turns"] if t["end"]) for r in mine if r["turns"] and r["turns"][-1]["end"]]
            cells.append(f"{marks} {middle(ends)}".strip())
        lines.append(f"| {task} | " + " | ".join(cells) + " |")
    return "\n".join(lines) + "\n"


def main():
    options = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    options.add_argument("--agents", default="ovc", help=f"any of {','.join(agents.ALL)}")
    options.add_argument("--groups", default="files,apps,web,talk", help="also office and personal")
    options.add_argument("--tasks", help="names, instead of groups")
    options.add_argument("--rounds", type=int, default=1)
    options.add_argument("--limit", type=float, help="seconds for each turn, at most")
    options.add_argument("--out", type=Path, default=desk.RUNS / time.strftime("%Y%m%d-%H%M%S"))
    options.add_argument("--list", action="store_true")
    chosen = options.parse_args()
    if chosen.list:
        for task in TASKS.values():
            print(f"{task.group:9} {task.name:22} {task.turns[0].say[:90]!r}")
        return
    tasks = [TASKS[name] for name in chosen.tasks.split(",")] if chosen.tasks else \
        [task for task in TASKS.values() if task.group in chosen.groups.split(",")]
    for task in list(tasks):
        missing = [app for app in task.needs if not Path(f"/Applications/{app}.app").exists()]
        if missing:
            print(f"skipped {task.name}: needs {', '.join(missing)}")
            tasks.remove(task)
        if chosen.limit:
            task.limit = min(task.limit, chosen.limit)
    players = [agents.ALL[name]() for name in chosen.agents.split(",")]
    chosen.out.mkdir(parents=True, exist_ok=True)
    records, used = [], set()
    try:
        for turn in range(chosen.rounds):
            for i, task in enumerate(tasks):
                # Each agent starts as often as the others, so that none always finds the apps already open.
                shift = (i + turn) % len(players)
                for agent in players[shift:] + players[:shift]:
                    n = random.choice([str(x) for x in range(1000, 9999) if str(x) not in used])
                    used.add(n)
                    record = play(agent, task, chosen.out / f"{task.name}-{agent.name}-{n}", n, {other.pid for other in players if other is not agent})
                    records.append(record)
                    with open(chosen.out / "results.jsonl", "a") as log:
                        log.write(json.dumps(record, ensure_ascii=False) + "\n")
                    last = record["turns"][-1] if record["turns"] else {}
                    print({True: "pass", False: "FAIL", None: "look"}[record["ok"]], agent.name, task.name,
                          "first", last.get("first_input"), "end", last.get("end"), last.get("how"), last.get("why") or "", "SPOILED" if last.get("touched") or last.get("others") else "",
                          record.get("error", "").strip().splitlines()[-1:] or "", flush=True)
    finally:
        for n in used:
            desk.collect(n, chosen.out / "files")
        if records:
            (chosen.out / "summary.md").write_text(summary(records))
            print(summary(records))


if __name__ == "__main__":
    main()
