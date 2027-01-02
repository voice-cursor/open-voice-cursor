# OSWorld 2.1 on macOS

We ran Open Voice Cursor on 78 tasks of [OSWorld 2.1](https://github.com/xlang-ai/OSWorld-V2) that our team ported to macOS virtual machines, and compared it task by task with OpenAI's Skydive on the same port. These are our own measurements, not an official OSWorld result: the port, its macOS graders and the runs are ours, and the port is not public.

**Result:** on the 69 tasks that have a valid score on both sides, Open Voice Cursor averaged **0.55** and Skydive **0.46**. Open Voice Cursor scored higher on 20 tasks, Skydive on 10, and 39 were even (within 0.05, after rounding scores to two decimals). Each side had one attempt per task, so a single task's score is noisy; read the mean, not one row.

## What was run

| | Open Voice Cursor | Skydive |
| --- | --- | --- |
| Version | Commit `cfb13dc` (0.3.0 with agent reminders, which shipped in 0.3.1) | The Skydive in ChatGPT for Mac, December 2026 (exact build not recorded) |
| Model | `gpt-6.1-terra`, Thinking effort `low` (Standard, the default) | Skydive's own model |
| Picture timing | 1 s after the last input everywhere: this build predates `PageSettle` for Chrome | Live video |
| When | December 30–31, 2026 | December 2026, run by our team before this comparison |
| Attempts | One per task | One per task |
| Time limit | 3,600 s per task | 3,600 s per task |

- **Tasks:** 78 tasks of OSWorld 2.1, converted for macOS: office documents, image editing, audio and video, CAD and 3D, mail and PDF, and web apps. The web apps run in Docker on the host. Task numbers below are those of our list.
- **Machine:** a MacBook Pro with Apple M5 and 24 GB. Each task runs in a fresh clone of a prepared [Tart](https://tart.run) macOS image, at most two at a time (macOS allows two macOS guests per host).
- **Grading:** the upstream OSWorld 2.1 evaluators, with macOS overrides where a check reads a file path or an app that differs on macOS. A score runs from 0 to 1; many tasks give partial credit.
- **Delivery:** the request is typed into the agent, as text. Nothing here measures speech.
- **Valid:** a run is invalid when setup, the image or the grader failed, not the agent. Task 034 was never valid for either side in our image (Word's subscription window blocks a second document), so it is left out. Eight tasks have no Skydive score.

## Results by area

| Area | Tasks | Open Voice Cursor | Skydive |
| --- | ---: | ---: | ---: |
| Office documents | 19 | 0.45 | 0.40 |
| Self-hosted web apps | 15 | 0.59 | 0.51 |
| CAD, 3D, drawing | 10 | 0.45 | 0.38 |
| Web, dev, mail, PDF | 9 | 0.67 | 0.46 |
| Audio and video | 8 | 0.51 | 0.25 |
| Image editing | 5 | 0.96 | 0.86 |
| Web games and 3D | 3 | 0.39 | 0.83 |
| **All** | **69** | **0.55** | **0.46** |

Both sides scored 1.0 on 11 tasks and 0 on 13.

## What made the difference

Earlier builds of Open Voice Cursor scored well below Skydive on the same port. The largest single cause was giving up: the model said it was finished, or asked the user, while work was still missing. Rewording the prompt did not change that when we replayed the recorded moments. A separate end command did: with `["unfinished", why]` the model named what was missing in 19 of 20 replayed give-up moments and in none of 8 finished ones, and it went on in 19 of 19 when it was sent back. The app now sends `unfinished` back up to twice, thinking one step harder each time ([How a task runs](architecture.md#how-a-task-runs)).

Other fixes that came out of these runs: a drag right after another drag was refused as the user's own input ([#25](https://github.com/voice-cursor/open-voice-cursor/pull/25)), and a reply could stall after its last command ([#34](https://github.com/voice-cursor/open-voice-cursor/pull/34)).

[How Skydive works](skydive.md) explains the design differences behind these numbers: Skydive's model watches a video stream, while Open Voice Cursor sends a picture with each request.

## Limits

- **One attempt per task.** Three runs of task 053 on an earlier build gave 0.80, 0.36 and 0.64. The mean over 69 tasks is steadier than any row.
- **Different times and networks.** Skydive was run before Open Voice Cursor, on the same image and tasks but not side by side.
- **Time is not comparable.** Open Voice Cursor's time is from delivering the request to the end of the run. Skydive's is the active time recorded in the team's run. Treat the time columns as rough.
- **Not a leaderboard entry.** The macOS port changes apps, paths and some checks, so these scores cannot be compared with published OSWorld scores on Linux.
- **Known weakness.** In 51 of the 77 tasks with a valid Open Voice Cursor run of build `cfb13dc`, the first reply kept sending commands after asking for a new picture, instead of waiting for it. That is open work.

How to set up such an evaluation and compare two runs: [Benchmarks/skills](../Benchmarks/skills/README.md).

## Every task

A bold score is more than 0.05 above the other side, after rounding to two decimals. `(limit)` means the run reached 3,600 s.

| Task | Area | Open Voice Cursor | Skydive | Open Voice Cursor time (s) | Skydive time (s) |
| --- | --- | ---: | ---: | ---: | ---: |
| 003 | Image editing | **1.00** | 0.50 | 222 | 215 |
| 005 | Self-hosted web apps | 0.05 | 0.00 | 387 | 403 |
| 006 | Web, dev, mail, PDF | 0.00 | 0.00 | 16 | 32 |
| 009 | Web, dev, mail, PDF | **0.58** | 0.00 | 250 | 207 |
| 010 | Web, dev, mail, PDF | 0.00 | 0.00 | 124 | 253 |
| 012 | Office documents | **0.60** | 0.20 | 513 | 884 |
| 013 | Self-hosted web apps | 0.50 | **1.00** | 50 | 56 |
| 014 | Office documents | 0.74 | 0.74 | 126 | 531 |
| 015 | Office documents | 0.05 | **0.43** | 191 | 206 |
| 016 | Self-hosted web apps | **0.96** | 0.45 | 683 | 795 |
| 019 | Audio and video | **0.58** | 0.40 | 1047 | 3600 (limit) |
| 020 | Self-hosted web apps | **0.10** | 0.00 | 50 | 91 |
| 021 | Self-hosted web apps | **1.00** | 0.00 | 134 | 166 |
| 022 | Web, dev, mail, PDF | **1.00** | 0.43 | 308 | 624 |
| 028 | Self-hosted web apps | 0.00 | 0.00 | 316 | 185 |
| 029 | Web, dev, mail, PDF | **0.97** | 0.88 | 421 | 309 |
| 031 | Self-hosted web apps | 0.71 | 0.71 | 597 | 636 |
| 032 | Web, dev, mail, PDF | 1.00 | 1.00 | 199 | 437 |
| 035 | Office documents | 0.00 | 0.00 | 107 | 109 |
| 038 | Self-hosted web apps | 1.00 | 1.00 | 469 | 559 |
| 039 | Self-hosted web apps | 0.55 | **0.65** | 2423 | 3600 (limit) |
| 040 | Office documents | 0.75 | 0.75 | 131 | 165 |
| 042 | Audio and video | 0.64 | 0.61 | 582 | 389 |
| 043 | Self-hosted web apps | 0.88 | 0.88 | 306 | 337 |
| 044 | Audio and video | 0.40 | 0.40 | 360 | 825 |
| 045 | Web, dev, mail, PDF | **1.00** | 0.00 | 326 | 3600 (limit) |
| 046 | Image editing | 1.00 | 1.00 | 362 | 356 |
| 049 | Office documents | 0.00 | 0.00 | 200 | 36 |
| 050 | Audio and video | **0.59** | 0.00 | 698 | 1564 |
| 051 | Image editing | 0.80 | 0.80 | 93 | 176 |
| 052 | Self-hosted web apps | 1.00 | 1.00 | 51 | 55 |
| 053 | Audio and video | 0.67 | 0.63 | 328 | 572 |
| 054 | Image editing | 1.00 | 1.00 | 58 | 128 |
| 057 | Office documents | **0.59** | 0.50 | 791 | 491 |
| 058 | Office documents | 0.00 | 0.00 | 750 | 249 |
| 059 | CAD, 3D, drawing | 0.00 | 0.00 | 113 | 173 |
| 060 | Office documents | **0.10** | 0.00 | 404 | 534 |
| 061 | Image editing | 1.00 | 1.00 | 74 | 137 |
| 063 | Office documents | 1.00 | 1.00 | 98 | 99 |
| 065 | Self-hosted web apps | **1.00** | 0.00 | 765 | 479 |
| 066 | Office documents | 0.60 | 0.60 | 245 | 180 |
| 067 | Audio and video | 0.00 | 0.00 | 812 | 61 |
| 068 | Web games and 3D | 0.16 | **1.00** | 358 | 60 |
| 071 | Audio and video | **0.38** | 0.00 | 623 | 91 |
| 072 | Office documents | 0.50 | **0.75** | 297 | 237 |
| 073 | Self-hosted web apps | 1.00 | 1.00 | 146 | 103 |
| 076 | Office documents | 0.95 | 0.90 | 179 | 183 |
| 077 | Office documents | 0.00 | 0.00 | 551 | 927 |
| 080 | Office documents | 0.84 | 0.88 | 236 | 592 |
| 081 | Self-hosted web apps | 0.00 | **0.80** | 1793 | 1873 |
| 087 | Office documents | 0.76 | 0.74 | 770 | 1233 |
| 088 | Office documents | **0.35** | 0.08 | 485 | 362 |
| 089 | Web, dev, mail, PDF | 0.48 | **0.83** | 122 | 217 |
| 090 | Office documents | **0.73** | 0.02 | 1297 | 868 |
| 092 | CAD, 3D, drawing | 1.00 | 1.00 | 289 | 743 |
| 093 | CAD, 3D, drawing | 0.00 | **0.90** | 96 | 203 |
| 094 | CAD, 3D, drawing | 1.00 | 1.00 | 392 | 148 |
| 095 | Audio and video | **0.84** | 0.00 | 1019 | 147 |
| 096 | Office documents | 0.00 | 0.00 | 175 | 171 |
| 099 | Web, dev, mail, PDF | 1.00 | 1.00 | 615 | 421 |
| 100 | Web games and 3D | 1.00 | 1.00 | 232 | 126 |
| 101 | Web games and 3D | 0.00 | **0.50** | 178 | 154 |
| 102 | Self-hosted web apps | 0.10 | 0.10 | 493 | 394 |
| 103 | CAD, 3D, drawing | **0.64** | 0.00 | 128 | 86 |
| 104 | CAD, 3D, drawing | 0.86 | **0.93** | 85 | 478 |
| 105 | CAD, 3D, drawing | 0.00 | 0.00 | 393 | 251 |
| 106 | CAD, 3D, drawing | 0.00 | 0.00 | 901 | 91 |
| 107 | CAD, 3D, drawing | **1.00** | 0.00 | 964 | 1134 |
| 108 | CAD, 3D, drawing | 0.00 | 0.00 | 115 | 179 |
