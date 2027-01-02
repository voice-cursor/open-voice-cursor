# Desktop benchmark

The same tasks for Open Voice Cursor and other desktop agents, on a real Mac, with a check that does not ask the agent.

**It takes over the Mac.** The agents move the pointer, type and open apps, and they send screenshots to their model provider. Leave the Mac alone while it runs. It is not part of `swift test`.

## Run it

You need [uv](https://docs.astral.sh/uv/), the Swift command line tools, and a terminal with Accessibility, Screen Recording, and Automation for Chrome, Finder, TextEdit and System Events. The Mac has to be in English, because some checks read the text of Apple's apps.

```sh
uv run Benchmarks/run.py --list                       # every task
uv run Benchmarks/run.py --tasks folder,calc          # two short ones, on Open Voice Cursor
uv run Benchmarks/run.py --agents ovc,skydive --rounds 3
uv run Benchmarks/run.py --agents ovc --groups office # long: up to ten minutes for each task
uv run Benchmarks/test_checks.py                      # the office checks alone, offline
```

| Agent | Before the run |
| --- | --- |
| `ovc` | Start Open Voice Cursor, save a key, and turn on session recording in Settings. The recording tells the benchmark when a request ended. |
| `skydive` | Start OpenAI's Skydive and sign in. It is typed to, not spoken to. Tasks count toward its usage limit. |
| `traced` | Any app that takes a request from a file and writes its events to a JSON Lines file. Set `BENCH_REQUEST` and `BENCH_TRACE`. |

To add an agent, write a class with `say`, `done`, `answer` and `end` in [agents.py](agents.py).

## Tasks

| Group | What it holds |
| --- | --- |
| `files` | Folders and files in Finder and Terminal, a drag, a question about a folder, a path that is wrong for a Mac |
| `apps` | Calculator, TextEdit, System Settings, Maps, Numbers, Keynote, Sublime Text, a dialog of an app without a Dock icon |
| `web` | Searches, links, a download, a page to read, and a form, in Chrome |
| `talk` | A second request while the first still runs (add, stop, correct), and longer conversations |
| `office` | Long work on files: tables, slides, a lab report, a valuation model, a blog, a Blender scene |
| `personal` | Notes, Reminders, Stickies and Calendar. They show or change your own data, so they run only with `--groups personal` or by name |

Requests are in English and Chinese, as they were first tried. Five office tasks stand in for the kind of long work in [OSWorld](https://os-world.github.io) on which an earlier engine failed. Files, wording and grading are our own, so they give no OSWorld score.

Not covered: speech. Every request is typed, so nothing here measures the microphone, recognition or the end of a sentence.

## What is measured

- **Done**: the check reads the file, page, app or form that the task was about. `✓` and `✗` are its result. `?` means that only a person can tell; look at the screenshots.
- **First input**: from sending the request to the first click, scroll or key of the agent. One listener on the Mac's events times all agents alike. Opening an app without a key or a click does not count as input.
- **End**: from sending the request to the moment the agent itself calls it done. `effect` in the records is the time at which the check first passed, looked at about twice a second.
- **SPOILED**: a person or another agent made input during the attempt. Leave those out.

Agents take turns within each task, and the first one changes from task to task. Every attempt gets a new number in its file names and sums, so it cannot find the work of the one before.

Everything goes to `Benchmarks/runs/`, which Git ignores: `results.jsonl`, `summary.md`, and for each attempt the screenshots and the files it made. Screenshots show your desktop; look at them before you share any. Files with the number of an attempt are moved there from the Desktop and Downloads. Windows that a task opened are closed without saving, unless somebody touched the Mac meanwhile. The benchmark deletes nothing. `--list` does not show what a task leaves behind; `leaves` in [tasks.py](tasks.py) does.

## Long tasks in virtual machines

[OSWorld 2.1 on macOS](../docs/osworld.md) has our results on long tasks. [skills](skills/README.md) has the method: building the test image, comparing two runs task by task, and A/B testing a change.
