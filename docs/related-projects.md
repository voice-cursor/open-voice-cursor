# Related open-source projects

This page surveys 32 open-source projects that, like Open Voice Cursor, try to do what OpenAI's Skydive does: an agent that sees the screen and works the computer in real time, often by voice. We read them between 2027-01-01 and 2027-01-02. We found them by searching GitHub for Skydive alternatives and real-time computer use, and in the [awesome-skydive-alternatives](https://github.com/manuelpaulo/awesome-skydive-alternatives) list, and picked them by stars and by distinct technique. For each project we say what it does, what it reports, and what we would take from it or measure. [How Skydive works](skydive.md) covers Skydive itself.

> **How to read this page.** This is our reading of each project's source code and documentation at the commit and date listed, without running it. For this survey we did not build, install or run any of these projects. (Separately, [arena.md](arena.md) has our own runs of Freefall and OpenSky on three simulated tasks, and of NanoSkydive on one.) Numbers a project publishes are given as "they report", with the conditions they state; they are not our measurements. These projects change quickly, so parts of this page will go out of date. Each project's source code and documentation are the authority. If we got something wrong, please open an issue or a pull request.

Star counts, where we have them, are given with the date and the place we read them. Licenses are as stated in each repository.

## Open Voice Cursor, for reference

- The model writes one command per line, and each line runs as soon as it arrives, while the rest of the reply is still being written.
- Pictures come from a 30 fps ScreenCaptureKit stream. In Chrome the picture is taken when the page has settled (`PageSettle`), which cut 27% off the time of 11 short web tasks against a fixed 1 s wait (sum of per-task medians over three runs; a twelfth task that waits for a video to play is left out, and with it the cut is 10%), with every run passing. Elsewhere the picture is taken 1 s after the last input.
- Synthetic events are marked, and the user's own click, scroll or key drops the rest of the reply.
- The model can end with `unfinished`, and the task is then sent back up to twice.
- Coding work is handed to Codex or Claude Code.
- On 69 OSWorld 2.1 tasks on macOS virtual machines, Open Voice Cursor scored 0.55 and OpenAI Skydive 0.46, one attempt each. [OSWorld notes](osworld.md)

## What we found across projects

- **Pictures, not video, for most.** Most projects on cloud models send the model one screenshot per step, as Open Voice Cursor does, often with an accessibility (AX) element list beside it. Many keep a ScreenCaptureKit stream running only to tell when the screen changes. The ones that send the model frames while it works are SkydiveLight (frames appended to a running request on a self-hosted server), FlashCUA (video deltas to its own server) and the realtime-model modes of OpenSky, open-skydive, StarDive, icode-dive and others (about 1–2 fps).
- **Sub-300 ms steps come from self-hosted, tuned models.** FlashCUA reports about 100 ms per step on a B300 GPU; OpenSkydive (approximatelabs) reports 112–130 ms per model call on an RTX PRO 6000; SkydiveLight reports that adding a frame to a running request took time to first token from 124.5 to 88.5 ms on H200s. Projects on cloud models report from about 0.8 s (MiniSkydive, first action, DeepSeek API) to several seconds per step.
- **Many wait for the screen to settle instead of a fixed delay.** Thresholds we found: NanoSkydive polls every 40 ms, up to 0.6 s; skyfall waits for 80 ms of AX quiet, at most 0.6 s, 1.5 s without notifications; Wingsuit wants 2 still frames 60 ms apart, at most 0.8 s; benson returns 160 ms after the last change or 0.65 s with no change, at most 1.5 s; icode-dive polls every 100 ms and wants 100 ms still, at most 1.2 s; kalino wants 0.15 s still, stops waiting after 0.4 s with no change, at most 1.5 s; Versailles 100 ms quiet, at most 450 ms; BUA Dive waits 75 ms for a change to start and up to 135 ms for it to stop; Freefall, open-skydive and StarDive take the first changed frame, at most 1.5 s; AmphionLive and Jiwa check at 80/160/260 ms and 120/180/260 ms; SkydiveLight takes the first frame 25 ms after input starts. None of them publishes an A/B against a fixed wait.
- **Several check that the picture is still current before acting.** StarDive compares a 64×64 patch around the target, icode-dive a thumbnail (over 1% different is refused), SkyDuplex takes a new picture 17 ms after an action is decoded and before it runs, Valen-Skydive drops a plan if the screen changes while it is written, AmphionLive and TipTour look again before each action, and NOCA binds each action to an observation id. Skydive itself ties every command to the capture time of its frame. Apart from that last one, these compare the target area before acting, which Open Voice Cursor's rules rule out today ([AGENTS.md](../AGENTS.md): no target check before a click).
- **Several have a second model check `done`.** benson (a fresh model that sees only the request, the steps and the screen), Mars-CRM OpenSkydive (a blind judge), Dive Makeup (a reflector), Freefall and open-skydive (a fast decider on the settled frame), MiniSkydive (a thinking pass after every burst), SkyCUA (slow path confirms), NOCA (an assessor that needs cited evidence) and NanoSkydive (an instruction model).
- **Running commands while the reply streams is split.** About a dozen run each command as soon as it is complete: NanoSkydive, Freefall, open-skydive, StarDive, Versailles, BUA Dive, Doppio, benson, MiniSkydive, FlashCUA, SkydiveLight and Mars-CRM OpenSkydive. Others wait for the whole reply or take one action per model call.
- **Many put AX first.** Versailles, BUA Dive, Wingsuit, voicedive, skyfall, localdive, Mars-CRM OpenSkydive, openSkydive (ThinkFlowLab) and Doppio mostly click AX elements by id or press them with `AXPress`, with pixel clicks as the fallback.
- **Few act without the real pointer.** Mars-CRM OpenSkydive posts window-targeted events to the target process, including through private SkyLight calls for Chromium and Electron. Freefall, open-skydive and StarDive have a background mode built on AX and `CGEventPostToPid`, and say where it fails (Chromium pages, file panels, scrolling).
- **About half mark their synthetic events.** Those that do (Freefall, BUA Dive, kalino, benson, skyfall, Versailles, Dive Makeup, MiniSkydive, FlashCUA and others) use `eventSourceUserData`, as Open Voice Cursor does. The others tell their own input from the user's by pointer position, idle time or HID event counters.
- **Published comparisons with Skydive.** MiniSkydive's Skydive-Arena (13 games, 0–1000 each, higher is better: Skydive 814.7, MiniSkydive 453.0), Mars-CRM OpenSkydive's 10 everyday tasks (Skydive 9/10, theirs 7/10), kalino's SkyBench form (both 3/3; Skydive 24 s, kalino 68 s) and FlashCUA's CUA-Speedrun OSWorld-50 table (Skydive 88.3% with a 7.98 s median, FlashCUA 75.8% with 6.36 s). We found no long-task benchmark on macOS.

## Ideas we plan to test in Open Voice Cursor

In order of expected value. None of these is measured in Open Voice Cursor yet.

1. **Frame time on commands.** [#37](https://github.com/voice-cursor/open-voice-cursor/issues/37) Stamp each reply with the capture time of the picture it was based on, and refuse a command when the user's input came after it. Skydive does this (skydive-sdk, jarvis-arc); FlashCUA tells the model how long after the last action each picture was taken; Doppio and MiniSkydive require the picture to be newer than the input.
2. **A fresh model checks before `done`.** [#38](https://github.com/voice-cursor/open-voice-cursor/issues/38) benson, Mars-CRM OpenSkydive, Dive Makeup, open-skydive, Freefall and MiniSkydive.
3. **Take the picture when the screen settles.** [#39](https://github.com/voice-cursor/open-voice-cursor/issues/39) Outside Chrome, instead of a fixed 1 s. NanoSkydive, skyfall, Wingsuit, benson, icode-dive, kalino, StarDive, AmphionLive and others; thresholds above.
4. **Check the picture is still current before acting.** StarDive, icode-dive, SkyDuplex, Valen-Skydive, AmphionLive, TipTour. Comparing the target area before a click conflicts with the rule in [AGENTS.md](../AGENTS.md) that the engine checks no target, so this needs a decision on that rule first; [#37](https://github.com/voice-cursor/open-voice-cursor/issues/37) covers the part that does not.
5. **Tell the model when nothing changed.** [#40](https://github.com/voice-cursor/open-voice-cursor/issues/40) Jiwa and OpenSky compare pixels near the click and say "no visible change, do not repeat"; voicedive, AmphionLive and StarDive do similar.
6. **Background input.** [#42](https://github.com/voice-cursor/open-voice-cursor/issues/42) Act without moving the user's pointer: Mars-CRM OpenSkydive (window-targeted events and SkyLight), Freefall, open-skydive and StarDive (AX and `CGEventPostToPid`). This changes how Open Voice Cursor sends input, so it needs a design first.
7. **A local model picks from AX candidates.** localdive, skyfall, voicedive and Doppio have a small model choose a numbered element instead of writing an action. They report this on tasks of one to three steps.
8. **Act while the user is still speaking.** kalino runs easy-to-undo steps from partial speech; BUA Dive cancels queued actions and replans when the user corrects themselves; MiniSkydive and SkydiveLight feed partial transcripts to the model. Open Voice Cursor already starts on clear words while the user speaks; kalino's fixed list of step kinds that may run early is the kind of rule AGENTS.md leaves out.
9. **Draw the cursor or the last click into the picture.** OpenSkydive (approximatelabs) draws the cursor; MiniSkydive and Dive Makeup draw a red cross at the last click; Skydive composites the cursor into its video.

## Summary

| Project | Platform | Perception | Model | How actions run | Voice |
| --- | --- | --- | --- | --- | --- |
| DeskDive | macOS, Windows, Linux | Picture per turn, AX tree | Any API model; realtime models in duplex mode | After the whole reply | Duplex mode with OpenAI Realtime or Gemini Live |
| Freefall | macOS, Windows, Linux | One picture per turn, AX table | Planner plus a fast decider | Each line as it arrives | Push-to-talk STT; Live preview |
| OpenSky | macOS, Windows, Linux | Picture after each action; ≤1 fps frames with Gemini Live; AX hints | Gemini Live, OpenAI Realtime, ChatGPT via Codex, others | One checked tool call (≤8 steps) at a time | Local Whisper or realtime model; text replies |
| Versailles | macOS, Windows, Linux | 768 px picture per step, AX tree | Decision model plus text planner | Each line as it arrives; `AXPress` first | Local STT, wake word |
| BUA Dive | Windows, macOS, Linux | AX/UIA tree, picture on demand | Codex, Claude and other CLIs, or API keys | Each JSON step as it closes | Local ASR, steers on partial speech |
| open-skydive | macOS, Windows, Linux | One picture per turn, AX table | Planner plus a fast decider | Each line as it arrives | Push-to-talk; Live mode |
| kalino | macOS, Linux, Windows | Picture on demand, AX list | ChatGPT, Claude, DeepSeek, Gemini, self-hosted Qwen4 | After the whole reply by default | Local ASR, acts on partial speech |
| Jiwa | Windows, macOS | Picture per model turn; Gemini Live frames | OpenAI Realtime or Gemini Live | One tool call (≤8 steps) at a time | Realtime model; wake word on Windows |
| Doppio | macOS | 20 fps window capture, picture per call, AX | Jev decision model plus `gpt-6.1-terra` | Each JSON action as it parses | Self-hosted ASR and TTS |
| icode-dive | macOS, Windows, Linux | Active-window picture per step, AX ids | MiniMax M4 and others; realtime models | After the whole reply; batches of 1–8 | Push-to-talk and TTS; realtime mode |
| benson | macOS, Windows, Linux | 2–12 fps ring buffer, picture per turn, AX ids, Chrome extension | One cloud model plus Jev | Each JSON action as it closes | Local STT and TTS |
| voicedive | macOS | AX and OCR candidates, picture rarely | Decision model plus `qwen3.8-flash` | One choice per step; slow-brain lines as they arrive | macOS speech recognition and TTS |
| Wingsuit | macOS | AX list and Chrome DOM text, marked screenshot | Claude Haiku 5.5 and others | After the whole message; `AXPress` | Local push-to-talk; ElevenLabs optional |
| OpenSkydive (Mars-CRM) | macOS, Windows | Window picture, AX tree; live video optional | Own hosted models, DeepSeek, Qwen4, Gemini Live, external agents | Each tool call as it completes; background input | ASR plus intent check; Gemini Live optional |
| TipTour | macOS | Local detector, OCR and AX target list | Gemini Live, GPT-Realtime, Jev, ChatGPT via Codex | One action per utterance | Realtime model or local STT |
| StarDive | macOS, Windows | One picture per turn, AX table; 2 fps in Live | Doubao Seed and others; realtime Seed or Qwen Omni | Each line as it arrives; Live batches ≤12 | Realtime model, local ASR |
| openSkydive (ThinkFlowLab) | macOS, Windows, Linux | AX text, picture on demand | Any; default Qwen4-35B-A3B via OpenRouter | One tool call per step; `run_plan` for several | Separate "ear" and "brain" |
| NanoSkydive | macOS, Linux | Picture per look | Two `gpt-6.1-terra` roles | Each line as it arrives | None |
| Valen-Skydive | macOS, Windows, Linux | Picture per step, AX ids, OCR | `gpt-6.1-terra` plus Valen-2B/4B | First action before the reply ends; one UI action per turn | Local ASR |
| Dive Makeup | macOS, Windows, Linux | Picture per step, AX marks | Any | After the whole reply; 1–4 actions | STT to text task |
| FlashCUA | Mac client, GPU server | Video deltas, ~10 Hz | Qwen4-35B-A3B on B300, self-hosted | Each event as it decodes | Server or macOS ASR |
| SkyCUA | Linux with CUDA | Picture per step | SkyCUA-27B/9B, fast and slow paths | One action per forward pass | None |
| OpenSkydive (approximatelabs) | Linux GPU server, Mac client | Picture per step with cursor drawn | OpenSkydive-9B plus a slow planner | 200 ms action chunks | Push-to-talk Whisper |
| SkyDuplex | macOS (llama.cpp) or GPU server | Picture per tick, 2 fps | SkyDuplex-Qwen3.5-4B | One action per tick | Push-to-talk cloud ASR |
| SkydiveLight | Self-hosted server, Mac and Windows client | WebRTC video; 2 Hz frames appended while generating | DeepSeek-V4.1-Flash or Qwen4-35B-A3B on patched vLLM | Each call as its bracket closes | Server ASR, partial speech |
| localdive | macOS, Windows, Linux | Picture and AX per step | Local Qwen 3.5 plus Deixis grounding | One choice per step | Local STT and TTS |
| skyfall | macOS | AX tree, picture on demand | Fine-tuned Gemma 4 E2B on device | Scored choice; 1–3 actions | Local ASR, optional TTS |
| NOCA | Host plus VM or machine target | Picture after each batch, AX | Any OpenAI-compatible; Claude Opus 5.5 in their runs | Tool calls, up to 20 actions | None |
| MiniSkydive | macOS, Windows, Linux, Android | Change-gated pictures, 1–5 per call | DeepSeek-V4.1-Flash, act then check | Each line as it decodes | Local VAD and ASR, partial speech |
| AmphionLive | macOS (Chrome) plus CUDA server | Voice path: AX only; optional picture loop | VoiceControl-9B full-duplex; Qwen3-VL-4B | One named tool call | Full-duplex speech model |
| skydive-sdk | Windows | Skydive's own video | Skydive's model; local agent: any | Skydive's commands | Skydive's microphone track |
| jarvis-arc | Linux (Hyprland) | H.264 video to Skydive's service | Skydive's model | Skydive's commands | Skydive's microphone track |

## Desktop agents on cloud models

### DeskDive

[lymvista/DeskDive](https://github.com/lymvista/DeskDive) · read at `f503491` (2027-01-01, v0.6.0-rc1) · 7,672 stars (GitHub search, 2027-01-02) · MIT OR Apache-2.0

- **Approach.** A Rust desktop agent with a turn loop, a duplex voice mode and an MCP server. `deskdive connect` adds it as a computer-use MCP server to Claude Code, Codex and other hosts.
- **Screen.** A 30 fps `SCStream`; the turn loop sends a picture at full resolution, JPEG quality 80 and lower above 768 KB. A 64×36 luma grid and dHash detect change. Actions carry an observation id and are refused if their basis is stale.
- **Model loop.** SSE is streamed, but actions run after the whole turn. A turn with no tool call ends the task; `max_turns` defaults to 4.
- **Actions.** CGEvent to the HID tap, each event tagged with `EVENT_SOURCE_USER_DATA`. An MCP `desktop_act` workflow runs up to 12 steps with checkpoint pictures and a foreground-window check between steps.
- **Voice.** Duplex mode sends a frame every 500 ms to OpenAI Realtime or Gemini Live, with barge-in, local VAD and echo cancellation.
- **They report** capture, pointer and stop timings from v0.1.0 micro-benchmarks: raw X11 capture (5.74 ms), pointer moves on Xvfb without a model (49 ms a step), and a pointer-model step on an RTX 4090. No task success rates.
- **For us.** The guarded multi-step workflow with checkpoint pictures, and the stale-basis envelope, are worth comparing with streaming lines when the foreground window changes mid-reply.

### Freefall

[walidboulanouar/freefall](https://github.com/walidboulanouar/freefall) · read at `fa158a3` (2026-12-30, v0.6.0) · 49,098 stars (GitHub search, 2027-01-02) · MIT

- **Approach.** A Python "brain" with a Swift client. A planner writes a line DSL close to Open Voice Cursor's; a separate decider answers narrow typed questions (`step_done`, `risk`, `needs_replan`, `page_loading`).
- **Screen.** `SCStream` at up to 4 fps with a 256×160 luma change gate; each turn gets one picture plus an AX element table sent as a diff. After an action it waits for a reaction (up to 1.5 s), then 0.3 s of quiet, up to 1 s more while loading.
- **Model loop.** Default planner `gpt-6.1-terra` via OpenRouter; many providers, including Codex CLI as a locked-down model channel. Each line runs as it is written; `StreamGuard` deduplicates by offset and stops if a reconnected stream disagrees with lines already run. Defaults: 6 lines a turn, 6 turns, 120 s.
- **Actions.** Drive mode posts to the HID tap; Background mode tries AX first (`AXPress`, focus, select, set value) and then `CGEventPostToPid` with the target window number, and refuses Chromium page clicks and file panels it cannot reach. Events are tagged; user input interrupts and work resumes after 1.5 s idle.
- **Done.** After `done`, the decider checks `step_done` on a frame newer than the last input; an early `step_done` runs in parallel with the next planner turn.
- **Voice.** Push-to-talk with cloud or local STT, early transcription, and a Live preview on Gemini Live.
- **They report** 87% on 10 fixture tasks × 3 runs for `gpt-6-luna` and `claude-haiku-5.5`, 3.4–3.8 s median per task (`BENCHMARKS.md`), and decider latency of 105–177 ms p50 on text-only probes.
- **For us.** The decider checking `done` on a fresh frame, the settle rule, and `StreamGuard`. Open Voice Cursor runs longer tasks by design and has no background mode.

### OpenSky

[saadkamal/opensky](https://github.com/saadkamal/opensky) · read at `5a99f75` (2026-12-30) · 10,397 stars (GitHub search, 2027-01-02) · MIT

- **Approach.** An Electron app where one model calls a `desktop` tool with 1–8 steps. Each step carries an `effect` label (none, pay, delete, send, …) that drives approval.
- **Screen.** With Gemini Live it streams JPEG frames at up to 1 fps when pixels change, and after each action sends a full picture as an ordered user turn, because images inside tool results are reduced. OpenAI Realtime gets at most the first and last picture of each utterance; Codex and other paths take a picture per step.
- **Model loop.** Gemini Live (default), OpenAI Realtime, ChatGPT via Codex, OpenRouter, local Ollama. A batch ends before its second click that depends on the screen; a task pauses after 20 rounds. The first complete, checked call starts before the response ends.
- **Actions.** Coordinates on a 0–1000 grid, AX hints with ids (`click_control`), `AXPress` where it works, and zoomed close-ups. After each step it waits 55 ms and tells the model whether pixels near the click changed ("No visible change near the click…").
- **Voice.** Local Whisper with a 260 ms end of speech, or realtime models; replies are shown as text.
- **They report** 1.31 s median from end of speech to the first checked action with Gemini 4 Live, 10/10 on a recipe demo, and 23/23 everyday tasks in 16 stand-in apps with ChatGPT Astra (median about 12 s a task).
- **For us.** The no-change feedback near the click, and not resending an unchanged picture. Open Voice Cursor streams lines instead of one screen-dependent click per batch.

### Versailles

[Grasel-Labs/Versailles](https://github.com/Grasel-Labs/Versailles) · read at `2fd8933` (2026-12-30) · Apache-2.0

- **Approach.** A Swift app (with Windows and Linux layers) with three routes: a local grammar for simple commands, a batched decision model (TypeSafe Jev by default) that classifies and picks AX elements, and a text planner that writes one command per line.
- **Screen.** `SCStream` at 15 fps when active, used locally to detect settling: 100 ms quiet after a change, 200 ms after a launch, at most 450 ms, plus AX notifications. Each planner step gets one 768 px JPEG and a trimmed AX tree; element refs expire with each new observation.
- **Model loop.** Lines run as they stream; `done` or `ask` cancels the stream. Limits of 12 steps and 90 s per round. They tried requesting the next round before the screen settled and turned it off: in 12 device trials the window changed afterwards each time.
- **Actions.** `AXPress` first; if it times out they do not add a real click ("a real click could press it twice"). Mouse clicks hit-test the target first. Synthetic input is recognised by three checks: tag, non-HID source, own PID.
- **Voice.** Local STT, wake word with a 25 s follow-up window, system TTS.
- **They report** component benchmarks: decision model latency about 176 ms p50, and planner-quality scenes on drawn interfaces.
- **For us.** The three-way check for synthetic events, and their finding that a request sent before the screen settled saw the window change afterwards in 12 of 12 device trials.

### BUA Dive

[AliSharjeell/BUADive](https://github.com/AliSharjeell/BUADive) · read at `8fda1d1` (2027-01-02) · 1,468 stars (awesome list, 2027-01-01) · MIT

- **Approach.** A Rust agent, Windows first, that reads the UIA/AX tree as a compact list with short ids and attaches a screenshot only when needed.
- **Screen.** Single screenshots at 96p–720p (240p default). A 96×54 grayscale diff waits for a change to start (75 ms) and then up to 135 ms for it to stop; 750 + 380 ms after opening an app or URL.
- **Model loop.** Uses the user's Codex, Claude or other CLIs (or API keys). JSON `steps`; each step runs when its object closes. Escalates to a stronger model after two stuck turns.
- **Actions.** UIA Invoke or `AXPress` by id, pixel fallback. Events are tagged and untagged input triggers takeover; a "Keep my mouse free" option acts through AX only.
- **Voice.** Local ASR. About every three new words the whole sentence so far goes to the running task; a correction bumps an intent generation, invalidates queued actions, cancels the request in flight (up to 800 ms) and replans.
- **They report** warm turns of 2.1–4.4 s for a 5-step plan on Windows (`MODELS.md`).
- **For us.** The correction pipeline with generation numbers, and the onset-then-settle diff for pictures outside Chrome.

### open-skydive

[Anil-matcha/open-skydive](https://github.com/Anil-matcha/open-skydive) · read at `6bfd3c2` (2026-12-28) · 5,107 stars (GitHub search, 2027-01-02) · MIT

- **Approach.** A line-DSL planner, a fast decider, a Swift client and a Python brain.
- **Screen.** 4 fps `SCStream` with a 96×60 change gate; one picture per turn plus an AX table. `_settle` waits for the first changed frame after the action, at most 1.5 s. During streaming it checks every 0.1 s for large changes it did not cause and asks the decider whether to replan.
- **Model loop.** Default planner `gemini-3.1-flash-lite` via OpenRouter, decider `gpt-6-luna`; Claude Code and Codex can serve as locked-down model channels. Lines run as they arrive; 6 lines a turn, 6 turns, 120 s. Each turn carries text history, not earlier pictures.
- **Actions and done.** Drive, Background (AX, then `CGEventPostToPid`) and dry-run modes, tagged events. After `done` the decider checks the settled frame; below 0.5 the task continues.
- **Voice.** Push-to-talk; Live mode with Gemini Live or OpenAI Realtime hands larger tasks to the planner.
- **They report** per-stage timing in replays, no published figures.
- **For us.** The replan watch during streaming, and the `done` check.

### kalino

[anycua/kalino](https://github.com/anycua/kalino) · read at `407f256` (2027-01-02) · 378 stars (awesome list, 2027-01-01) · Apache-2.0

- **Approach.** A Rust core with Swift (Mac) and other agents. A pure state machine plans from partial speech and runs steps that are cheap to undo before the user finishes.
- **Screen.** A 60 fps `SCStream` records dirty rects only; the latest frame is copied when needed. Settled means 0.15 s without change, giving up after 0.4 s with none, at most 1.5 s. In "look" mode the model sees a picture 50 ms after a change, and the plan is dropped if the screen changes again.
- **Model loop.** ChatGPT (Responses over WebSocket), Claude (computer toolset), DeepSeek, Gemini, or self-hosted Qwen4. Actions come in one `act` call; streaming actions exist but are off by default, so a reply is read in full and then run.
- **Actions.** Pixel coordinates with the intended element's name; a click that misses snaps to a nearby AX element with that name, pressed with `AXPress`. Events are tagged.
- **Voice.** Local Qwen3-ASR-0.6B with AEC3, so the microphone can stay open. `activate_app`, `press` and `select` may run from partial speech; typing and clicks wait for the final text. Replies are text.
- **They report** "last word to action" of 1.5 s with self-hosted Qwen4-35B-A3B FP8 on an H200 and 2.4–4.8 s with cloud models (docs table), and SkyBench (one job-application form): Kalino with Claude Opus 5.6 3/3 in 68 s, OpenAI Skydive 3/3 in 24 s.
- **For us.** Acting on partial speech by undo cost with a generation gate, settle from dirty rects, and snapping clicks to named AX elements.

### Jiwa

[AryaBandhu/jiwa](https://github.com/AryaBandhu/jiwa) · read at `ce31c17` (2026-12-24) · 545 stars (GitHub search, 2027-01-02) · MIT

- **Approach.** An Electron app, Windows first. One realtime model listens, sees pictures and calls a `desktop` tool with up to 8 steps.
- **Screen.** OpenAI Realtime gets one picture per model turn; while the user speaks a picture is taken every 350 ms and the last one is reused if it is under 500 ms old. Gemini Live gets JPEG frames every second when they change.
- **Actions.** 0–1000 coordinates plus a target name, retargeted to the AX element's center. After each action it compares pixels around the click, retries at 120/180/260 ms, and tells the model "No visible change… Do not repeat" if nothing moved.
- **Voice.** OpenAI Realtime (270 ms end of speech) or Gemini Live; "Hey Jiwa" on Windows through `System.Speech` grammar; Hinglish support.
- **They report** 76.9–82.0% intent-classifier accuracy (`ml/README.md`); no task benchmark.
- **For us.** The local pixel check after clicks, and pre-taking pictures while the user speaks.

### Doppio

[bigai-nlco/Doppio](https://github.com/bigai-nlco/Doppio) · read at `ee9cc03` (2027-01-02) · 143 stars (awesome list, 2027-01-01) · MIT

- **Approach.** Swift plus Python. A decision model (Jev 1.14) picks from a finite set of options and abstains below 0.82; hard cases go to `gpt-6.1-terra`. Their docs say it "does not provide a continuous end-to-end audio/video model".
- **Screen.** 20 fps window capture; each model call sends a picture over HTTP. Pictures and input share one clock, and only a different picture captured after the input counts as the input's result.
- **Model loop.** A JSON `ActionSequence`; each action is sent as soon as it parses. Up to 36 steps. Partial speech is used to precompute intent, never to start desktop actions.
- **Actions.** AX first (`press` by id), pixel clicks and crops as fallback; keyboard events posted to the target PID and tagged; a gate checks consent, window, target and protected fields before every input. Unknown delivery results are never replayed.
- **Voice.** Self-hosted Qwen3-ASR and Qwen3-TTS; playback pauses and dispatch freezes when the user starts to speak.
- **They report**, with real recordings and providers, a median of 4.6–5.1 s from end of speech to first action (p95 7.8 s on 116 mail turns, failures included), 76–81% of it in model decisions (`docs/interaction-plan.md`).
- **For us.** The capture-after-input rule, and their way of reporting latency, with failures counted and p50 and p95 apart.

### icode-dive

[icodehq/icode-dive](https://github.com/icodehq/icode-dive) · read at `5122085` (2027-01-01) · 627 stars (GitHub search, 2027-01-02) · Apache-2.0

- **Approach.** Go plus Electron; a turn-based tool-calling loop with a harness around it (stale checks, verification, loop guard, approvals, local logs), and a realtime mode.
- **Screen.** On macOS, a `screencapture` of the active window per step, scaled to 1280. After an action: 150 ms, then a look every 100 ms; once changed, 100 ms more; at most 1.2 s (2.5 s for apps and URLs).
- **Before acting.** A new picture is compared with the one the model saw (window id, position, DPI, grayscale thumbnail, 1% threshold); if they differ the action is refused with "stale observation, call observe again".
- **Model loop.** MiniMax M4 by default, others supported; standard tool calls run after the whole reply; an `act` tool batches 1–8 steps; 24 steps a turn. The same action twice with no screen change is refused.
- **Voice.** Push-to-talk ASR and TTS; realtime mode with Qwen-Omni or Gemini Live.
- **They report** 44/48 (Qwen) and 42/48 (Gemini) on 16 tasks in a headless fixture desktop.
- **For us.** The adaptive wait. Its thumbnail check before acting is a target check, which AGENTS.md rules out today.

### benson

[kenveroworks/benson](https://github.com/kenveroworks/benson) · read at `2e81af5` (2027-01-02) · 446 stars (GitHub search, 2027-01-02) · MIT

- **Approach.** A Swift app (and .NET for Windows and Linux) where one cloud model, DeepSeek V4.1 Flash recommended, must call an `execute_batch` tool; each action runs as soon as its JSON closes.
- **Screen.** A persistent `SCStream` ring at 2 fps, 12 fps while acting; frame hashes, dirty rects and idle status detect change. Settle returns 160 ms after the last change or after 0.65 s with none, at most 1.5 s; in Chrome the extension reports when the page is still.
- **Grounding.** Up to about 140 numbered AX elements, `press` by visible name, `ax_set_value`, OCR clicks, set-of-marks, zoom, and DOM through its Chrome extension.
- **Done.** `EndCheck`: after the user is told the task is done, a fresh model that sees only the request, the steps and the screen reviews it. A code comment reports that of 45 tasks that ended wrongly, the original conversation caught 9 and the fresh model more than half.
- **Actions and voice.** Tagged events, pause on the user's mouse; local STT and TTS with barge-in; prompt caching on OpenAI and Anthropic.
- **They report** per-stage timings in local logs; no public benchmark.
- **For us.** `EndCheck` is the clearest design for a fresh-model check before `done`; the settle rule is a candidate for pictures outside Chrome.

### voicedive

[KinGao294/voicedive](https://github.com/KinGao294/voicedive) · read at `4691afb` (2027-01-02) · 499 stars (GitHub search, 2027-01-02) · PolyForm Noncommercial 1.0

- **Approach.** A Swift app that turns the screen into a list of candidate actions from the AX tree, with OCR when there are few controls. A fast decision model picks one number per step; a slower LLM writes a line DSL when it cannot.
- **Screen.** A 10 fps stream is hashed in 32×20 blocks to detect change and is not sent to the model. After a click or key it waits for the screen version to change, at most 1 s; no change means the step did not take. A cropped window picture is sent only in a few cases.
- **Model loop.** Up to 60 candidates, shuffled by seed, with risky, finished and single scores; requests are hedged across two network routes and a second model. Up to 12 steps; the slow brain (`qwen3.8-flash`) runs each line as it arrives.
- **Actions.** Clicks at AX frame centers, pointer moved visibly, tagged events, `AXPress` for toggles.
- **Voice.** macOS `SpeechAnalyzer` with echo cancellation; the fast brain is asked 0.12 s into a pause and the slow brain at 0.45 s, discarded if the user goes on.
- **They report** about 0.5 s per click in the README; a script compares decision models on 48 Chinese commands.
- **For us.** The step that counts "no change" as failure, and speculative calls during pauses. The license does not allow reuse of the code in an MIT project.

### Wingsuit

[loperdev/wingsuit](https://github.com/loperdev/wingsuit) · read at `df6657e` (2026-12-17) · 586 stars (GitHub search, 2027-01-02) · MIT

- **Approach.** A Swift app whose main input is text: a numbered AX control list and, in Chrome, page text from its extension. Screenshots with AX numbers drawn on them are added when there are few named controls.
- **Model loop.** Claude Haiku 5.5 with Claude's computer toolset by default; a main agent hands multi-step work to a second "hands" agent with fewer tools. Tool calls run after the whole message; prompt caching on. 30 and 20 steps.
- **Screen.** After a click, a 192×124 picture every 60 ms until two in a row are still, at most 0.8 s; AX path at most 0.4 s.
- **Actions.** `AXPress` and friends without moving the pointer; coordinate clicks wait for the user's hand to stop, move the pointer, click, and put pointer and front app back.
- **Voice.** Local push-to-talk; ElevenLabs realtime STT and TTS through a Pipecat sidecar when configured.
- **They report** a five-task timing table across three models, which the README says is not a benchmark.
- **For us.** The two-still-frames settle, and AX numbers drawn on the screenshot.

### OpenSkydive (Mars-CRM-Agent)

[Mars-CRM-Agent/OpenSkydive](https://github.com/Mars-CRM-Agent/OpenSkydive) · read at `3408b01` (2027-01-02) · 424 stars (GitHub search, 2027-01-02) · MIT

- **Approach.** An MCP service with `observe` and `act`; one `act` runs a whole plan and waits locally on conditions (`ax_contains`, `ax_absent`, `screen_changed`, `vision`). A built-in planner can be replaced by an external agent such as Claude Code.
- **Background input.** For AppKit apps, window-targeted `NSEvent`s posted with `postToPid` (window-number fields and a y-coordinate fix). For Chromium and Electron, private SkyLight calls (`SLEventPostToPid`, an "application activated" record, a primer click). `AXPress` as the fallback. They document the limits: scroll events posted to a process are dropped, inactive text views and PencilKit do not respond, some editors need a brief foreground switch.
- **Screen.** Single-window screenshots; AX tree with indexes; optional live video (≤1 fps to the model) with Gemini Live or Doubao realtime. An action on an older capture id fails.
- **Done.** Before answering, changed apps must have been observed again; then a blind request with no tools compares the request with the before and after state.
- **Voice.** ASR, an intent check, then a task or steer; optional Gemini Live.
- **They report** 7/10 on their 10 everyday tasks, against 9/10 for Skydive in the ChatGPT app and 1/10 for Freefall (README; they note it is not a speed comparison), and 35/35 background runs with the pointer never moved by software.
- **For us.** The most complete background-input work on macOS, and the judge before `done`.

### TipTour

[milind-soni/tiptour-macos](https://github.com/milind-soni/tiptour-macos) · read at `f2740fc` (2026-12-15) · 791 stars (GitHub search, 2027-01-02)

- **Approach.** A voice remote for one action per sentence. While the user speaks, a local YOLO detector, OCR and the AX tree list the targets on screen.
- **Model loop.** Gemini Live (default) or GPT-Realtime calls `submit_workflow_plan` with exactly one step, or Jev or ChatGPT (through Codex) picks from up to 160 labelled targets without a picture.
- **Before acting.** Checks that the app is still in front and the target is still there in a new detection (IoU ≥ 0.6, same label).
- **Actions.** Through the trycua/cua Rust driver, downloaded at build time; typing through AX, then the clipboard. A teaching mode only points and waits for the user's click.
- **They report** no benchmark.
- **For us.** Starting perception when the user starts speaking, and the teaching mode, which relates to pointing while speaking. Its target-continuity check is a target check, which AGENTS.md rules out today.

### StarDive

[starixs/StarDive](https://github.com/starixs/StarDive) · read at `ecd0f29` (2027-01-02) · 1,706 stars (GitHub search, 2027-01-02) · PolyForm Noncommercial 1.0.0 (Freefall parts MIT)

- **Approach.** Two paths: a planner with a picture and an AX table writing a line DSL, and a Live path where Doubao Seed-Realtime or Qwen Omni hears speech, sees 2 fps JPEG video and submits up to 12 actions in `cua_run_code`.
- **Screen.** After an action it waits for the first changed frame, judged by client capture time, at most 1.5 s, and tells the model when nothing changed. Live views expire after 5 s; before a click a 64×64 patch around the target is compared and the click is refused if the frame differs.
- **Model loop.** Lines run as they are written, 6 a turn, with `StreamGuard`; a decider scores risk for each changing action. 10 turns (16 hard limit), 120 s.
- **Actions.** Tagged events; Drive by default, and a background mode with `postToPid` and AX.
- **Voice.** Realtime models with interruption sorted into stop, correct, add and absorb; local ASR options.
- **They report** results on 10 fixture tasks and offline speed simulations.
- **For us.** The wait for the first changed frame after an action. Its patch check before clicks is a target check, which AGENTS.md rules out today. The license does not allow reuse of the code in an MIT project.

### openSkydive (ThinkFlowLab)

[ThinkFlowLab/openSkydive](https://github.com/ThinkFlowLab/openSkydive) · read at `3d15add` (2027-01-02, v0.4.1) · 597 stars (GitHub search, 2027-01-02) · Apache-2.0

- **Approach.** Tauri, TypeScript and a Python bridge on openJiuwen `DeepAgent`; input goes through the external openJiuwen computer-use driver, pinned and patched.
- **Model loop.** One tool call per step: `computer_use` (short Python the model writes) or `run_plan` (several steps, each with a check, stopping at the first failed check). Any provider; default `qwen4-35b-a3b` via OpenRouter. Up to 40 calls per instruction; compaction once per instruction to keep the prompt cache.
- **Screen.** AX text and screenshots on demand (0.2–0.6 s per read); after each action only the diff of the window's AX text is returned.
- **Voice.** A separate "ear" (Gemini Live, GPT Realtime, Qwen Omni or local) and "brain". Local VAD pauses actions as soon as the user starts to speak.
- **They report** 35/36 and 39/40 on desktop tasks, 1/15 on Realtime-Bench, and 138–221 hits a minute on a grid-clicking test with a local model loop (v1: 11–16).
- **For us.** `run_plan` with a check per step, AX diffs, and pausing on speech onset.

### NanoSkydive

[TianyuCodings/NanoSkydive](https://github.com/TianyuCodings/NanoSkydive) · read at `2b945f0` (2026-12-15) · 244 stars (awesome list, 2027-01-01) · MIT

- **Approach.** About 900 lines of Python, with the same shape as Open Voice Cursor: a "decision" model looks at one picture and writes one command per line, each run as it arrives; an "instruction" model reviews and says `done`.
- **Screen.** `mss` screenshots; after an action, a 64×40 thumbnail every 40 ms until still, at most 0.6 s. Each call carries the current picture and text history only.
- **Model loop.** Both roles default to `gpt-6.1-terra` with reasoning off; up to 12 commands a reply; TLS connections warmed ahead.
- **Actions.** Pixel coordinates with pynput or xdotool; the run stops if the user moves the pointer more than 6 px.
- **Voice.** None.
- **They report** about 1–1.5 s to the first action and 57–92 clicks a minute depending on the model. We ran it on our Arena page; see [arena.md](arena.md).
- **For us.** The 40 ms still-frame gate, a simple baseline for pictures outside Chrome.

### Valen-Skydive

[Valen-Team/Valen-Skydive](https://github.com/Valen-Team/Valen-Skydive) · read at `f96e2b0` (2027-01-02, v0.7.1) · 948 stars (GitHub search, 2027-01-02) · Apache-2.0

- **Approach.** Electron; a screenshot per step with an optional AX control table and OCR; the model streams `{"actions":[...]}` and the prompt asks for one UI action per turn.
- **Before acting.** While the plan is written the screen is sampled, and a change in focus, text or the target area drops the plan (`StalePlan`); before executing, pixels around the target are compared again.
- **Screen and timing.** Fixed short waits after actions: 220 ms after a click, 240 ms after a scroll, 260 ms after typing, with `wait` woken early by AX changes.
- **Model loop.** `gpt-6.1-terra` by default, many providers or logged-in CLIs; a hosted Valen-2B/4B model for grounding and risk. The first action runs before the reply ends.
- **Actions.** CGEvent to the HID tap, untagged; user takeover is detected from HID event counters, with automatic resume after 3, 6 and 12 s.
- **They report** 7/12 end-to-end and 25/30 scenarios on Linux X11 with Gemini Helium on a frozen v0.7.1 build, and 3 false "done" claims in 21 (`docs/performance.md`).
- **For us.** The HID-counter takeover check as a second signal beside event tags, and `StalePlan` (dropping a plan when the screen changes while it is written), close to the recheck in [#39](https://github.com/voice-cursor/open-voice-cursor/issues/39).

### Dive Makeup

[web-casa/divemakeup](https://github.com/web-casa/divemakeup) · read at `5264456` (2026-12-31) · 1,629 stars (GitHub search, 2027-01-02) · Apache-2.0

- **Approach.** A Go agent with a screenshot, JSON reply (1–4 actions) and execute loop, AX set-of-marks, a reflector for `done`, and a shared prompt prefix for KV-cache hits.
- **Screen.** One `SCScreenshotManager` frame per step; 80 ms between sub-actions; navigation polls every 170 ms for up to 2.8 s until the front window changes and its bounds are stable.
- **Model loop.** Any model or a coding CLI as planner; actions run after the whole reply. After `done:true` a low-thinking reflector checks it, up to two rejections before asking the user.
- **Actions.** `AXPress` where possible, otherwise tagged CGEvents; after user input a quiet period and then a new picture. A red cross marks the last click on the next screenshot.
- **Voice.** Final transcript becomes a task; realtime models only in a tutor mode.
- **They report** 443 (GLM-5.4) and 268–417 (DeepSeek, two runs) on 5 of the 13 Skydive-Arena games (0–1000 each; not comparable with full-suite scores), and 5.8–8.2 s median per step.
- **For us.** The reflector before `done`, and drawing the last click into the picture.

## Self-hosted and fine-tuned models

### FlashCUA

[Pranjal2041/FlashCUA](https://github.com/Pranjal2041/FlashCUA) · read at `ab2b1b1` (2026-12-29) · Apache-2.0. Also read: the Apple Silicon fork [fengye404/flashcua-mlx](https://github.com/fengye404/flashcua-mlx) at `3c7b2e3` (2026-12-28), MIT.

- **Approach.** A research system from CMU L3 that gets one model call per frame to about 100 ms, with a Mac client and a self-hosted GPU server.
- **Screen.** ScreenCaptureKit scaled to 1280×736, a 100 ms tick, sending either changed 32×32 tiles or an H.265 frame over QUIC. Each frame header carries the id of the last action the client finished; the server treats a frame as fresh only after that, and tells the model "Taken 0.35 s after your last action" or "Taken before your last action was carried out".
- **Model loop.** Qwen4-35B-A3B NVFP4 on one B300 (DeepSeek-V4.1-Flash and others supported), one event per reply in a short `«click!x,y»` format, thinking off, append-only context with prefix caching and older pictures shrunk in the background. `live/DESIGN.md` records that coordinates on a 1000×1000 grid cost 388 tokens of arithmetic and missed a quarter of first clicks, against 16/16 with familiar pixel sizes.
- **Actions.** Each event runs as soon as it decodes; tagged CGEvents; the real pointer is warped back 60 ms after a click; only an untagged Esc stops.
- **Voice.** Streaming ASR on a second GPU or the macOS recognizer; 200 ms of silence ends a sentence.
- **They report** about 100 ms from frame to click, 219 ms a target on Aim Trainer, and 75.8% on CUA-Speedrun OSWorld-50 with a 6.36 s median, where the same table lists Skydive at 88.3% with 7.98 s (blog). The MLX fork reports 282–733 ms a step on an M5 Max, depending on resolution.
- **For us.** The action id in each frame with the "taken X s after your last action" note, and pixel-size coordinates.

### SkyCUA

[Accio-org/SkyCUA](https://github.com/Accio-org/SkyCUA) · read at `41490cd` (2026-12-31) · 300 stars (awesome list, 2027-01-01) · Apache-2.0

- **Approach.** Training, serving and evaluation code for SkyCUA-27B and SkyCUA-9B (paper arXiv 2612.48821). Linux with CUDA.
- **Model.** One frozen model with two paths. The fast path (LoRA, latent slots, action and pointing heads) emits an action in one forward pass without writing coordinates. The slow path reasons first. The slow path takes over when the fast path is uncertain, when the screen has not changed or actions repeat, and to confirm a fast-path "finished".
- **Screen.** One screenshot per step over HTTP; up to 9 history frames, the last 2 at full resolution.
- **They report** on OSWorld-50 (50 Ubuntu tasks, 100 steps) 57.6% to 65.6% for 27B and model time from 307 to 76 s, against the same model reasoning every step.
- **For us.** The rules for when the careful path takes over, and the check before finishing.

### OpenSkydive (approximatelabs)

[approximatelabs/OpenSkydive](https://github.com/approximatelabs/OpenSkydive) · read at `2f2d22d` (2026-12-20) · 39 stars (GitHub search, 2027-01-02) · Apache-2.0 (weights under their own license)

- **Approach.** A 9B "motor" model (OpenSkydive-9B-preview, fine-tuned from Lumine2 / Qwen3.5-9B) in a closed loop, with a slower planner that wakes every 5 motor ticks, when stuck, or when the goal changes.
- **Screen.** One 1280×720 JPEG per step with the cursor drawn in; 45 ms after each action. Trained on 1920×1080 Ubuntu.
- **Model loop.** Each reply covers the next 200 ms as six 33 ms slices of relative movement and held keys; the model corrects by watching the drawn cursor.
- **Actions.** Tagged CGEvents on the Mac client; human input hands control back.
- **They report** 112 ms p50 per action-only call (130 ms with reasoning) on an RTX PRO 6000 Blackwell, about 3 decisions a second in the full loop, and 40.0% (24/60) on an OSWorld holdout set of 60 Ubuntu tasks with a DeepSeek planner.
- **For us.** Drawing the cursor into the picture, and a planner that wakes only at key frames.

### SkyDuplex

[lose4578/skyduplex](https://github.com/lose4578/skyduplex) · read at `9299ce4` (2026-12-26) · 33 stars (GitHub search, 2027-01-02) · MIT

- **Approach.** A fine-tuned Qwen3.5-4B that emits `<think>`, `<|say|>`, `<|act|>`, `<|wait|>` and `<|sleep|>` tokens. Runs as GGUF in llama.cpp on a Mac or on a GPU server.
- **Screen.** On the Mac, one screenshot per tick, 2 fps by default, one JPEG per step; the 30 fps path is for training and the GPU server.
- **Before acting.** After an action is decoded it waits 17 ms, takes a new picture and compares the target cell; if it changed, the action is refused (`rejected_target_changed`).
- **Actions.** 0–1000 coordinates, zoom on request, AX read-back after typing; untagged CGEvents.
- **Voice.** Push-to-talk with cloud ASR.
- **They report** no success rates; evaluation scripts are in the repository.
- **For us.** `<|wait|>` with exponential backoff. Its 17 ms re-check of the target before acting is a target check, which AGENTS.md rules out today.

### SkydiveLight

[skydivelight/SkydiveLight](https://github.com/skydivelight/SkydiveLight) · read at `bbde021` (2026-12-28) · 301 stars (awesome list, 2027-01-01) · Apache-2.0

- **Approach.** A self-hosted model (DeepSeek-V4.1-Flash on 8×H200 or Qwen4-35B-A3B on 2×H200) on a patched vLLM. New frames and speech drafts are appended to a request that is still generating.
- **Screen.** 30 fps WebRTC H.264 from the client; the server keeps the latest frame and appends one for the model at 2 Hz in the default config. After an input, the model gets the first frame captured 25 ms after the input started.
- **Model loop.** Codex CLI as the agent shell over a local Responses bridge; actions are literal calls such as `key('w',1200)`, grouped with millisecond offsets, each sent when its bracket closes. New observations carry receipts for pending actions.
- **Actions.** Tagged CGEvents; user input drops queued actions.
- **Voice.** Server ASR; with `early_voice`, drafts and revisions are appended to the running request. Replies appear as captions.
- **They report** 278 ms a target on Human Benchmark Aim Trainer (30 targets), and time to first token falling from 124.5 to 88.5 ms per append on 4×H200.
- **For us.** Action receipts in the next observation, and input-time frame selection. Adding input to a running generation needs a model service that accepts it; the APIs Open Voice Cursor uses do not.

### localdive

[EschatiaLabs/localdive](https://github.com/EschatiaLabs/localdive) · read at `dfb506a` (2027-01-02) · 742 stars (GitHub search, 2027-01-02) · Apache-2.0

- **Approach.** A local model does not write actions. Each step it picks one of at most 20 options built from the AX tree plus fixed actions, read from the first token's logprobs.
- **Model loop.** Qwen 3.5 (2B, 4B, 27B) through Ollama, and Deixis 0.8B/4B for grounding when AX has no target. Below 0.6 confidence a larger model writes a command or the user is asked. After each action that changed the screen, a yes/no goal check.
- **Screen.** A screenshot and an AX read per step; waits for the screen to be still for 0.2 s (2 s timeout), and checks for a change with pixel and AX signatures (0 and 30 ms for AX actions).
- **Actions.** AX box centers; untagged CGEvents; takeover by pointer movement.
- **Voice.** Local VAD, STT and TTS with barge-in.
- **They report** 66/66 on their own real-desktop benchmark of 1–3 step tasks on an M4 with 16 GB, about 2.1 s median for one-step tasks, graded by app state.
- **For us.** Multiple-choice with a logprob gate is the clearest route for local models to take more than one step.

### skyfall

[PycKamil/skyfall](https://github.com/PycKamil/skyfall) · read at `3171b7e` (2027-01-02) · 3,445 stars (awesome list, 2027-01-01) · MIT

- **Approach.** A fine-tuned Gemma 4 E2B on the device (LiteRT-LM) scores AX elements, each with a one-letter id, in one call and accepts above a threshold. Rules split requests and handle common commands before the model.
- **Screen.** AX tree first, cached until notifications arrive; screenshots only when needed. Settled means 80 ms of AX quiet, at most 0.6 s, 1.5 s without notifications.
- **Actions.** `AXPress` and `AXSelectedText` without moving the pointer; tagged CGEvents as fallback; confirmation accepts only untagged HID events.
- **Voice.** Local Parakeet with VAD and echo cancellation; 336 ms median from end of speech to preview on 540 synthesized clips.
- **They report** 51/52 tasks in simulated apps (up to 3 steps, 564 ms median per task), and for Gemma pointing 79/120 on ScreenSpot-v2 and 2/90 on ScreenSpot-Pro.
- **For us.** Scoring instead of generation, and AX-notification settle.

## Full-duplex and research systems

### NOCA

[NVIDIA/NOCA](https://github.com/NVIDIA/NOCA) · read at `3e901c0` (2026-12-31) · Apache-2.0

- **Approach.** A research framework (paper arXiv 2612.29645) for long, auditable tasks on an isolated target: a host with the model router and credentials, a sandboxed agent, and a target VM or machine. Not real-time, no voice.
- **Model loop.** Planner, executors and an assessor. Tool calls with up to 20 actions per call; no streaming execution. A task is complete only when every requirement cites a qualifying observation; "a model ending its own turn does not count as success".
- **Screen and actions.** ScreenCaptureKit screenshots, a successor observation after each batch, a macOS AX provider. Actions bind to a state id; before input, window, bounds, occlusion and focus are checked; uncertain actions are never replayed.
- **They report** 44.4% full success (83.0% partial) on 108 Linux tasks of OSWorld 2.1 and 88.1% on OSWorld 1.0 with Claude Opus 5.5; they did not measure latency.
- **For us.** Evidence-gated completion and the action-to-observation binding. Their OSWorld 2.1 is the Linux set, so it is not comparable with our macOS port.

### MiniSkydive

[MiG-NJU/MiniSkydive](https://github.com/MiG-NJU/MiniSkydive) · read at `55382bf` (2027-01-01) · 1,935 stars (GitHub search, 2027-01-02) · Apache-2.0

- **Approach.** A training-free system (paper arXiv 2612.35593) on DeepSeek-V4.1-Flash: "System 1" acts with thinking off, writing commands line by line; "System 2" checks with low effort after each burst, in the same context.
- **Screen.** Change-gated JPEGs at up to 8 fps, 1–5 per call. After an action it waits 180 ms, then for a frame newer than the action, at most 400 ms; if none, the prompt says the picture may be stale. A red cross marks the last pointer position.
- **Model loop.** Each decoded line runs at once; interrupted lines are written back to the context. The live desktop prompt asks for one UI action per step. Cycle detection; 36 steps.
- **Voice.** Local VAD and ASR; partial speech can start a safe step early; new speech cancels queued commands.
- **They report** 47.5 on OSWorld (their run: Ubuntu, 360 tasks, 30 steps), 806 ms median first action on 20 tasks, a drop from 47.5 to 21.7 without System 2, and on their Skydive-Arena (13 games, 0–1000 each) 453.0 against 814.7 for OpenAI Skydive.
- **For us.** Their ablation is the strongest evidence for a check step before `done`.

### AmphionLive

[AmphionTeam/AmphionLive](https://github.com/AmphionTeam/AmphionLive) · read at `d6449ca` (2026-12-28) · 567 stars (GitHub search, 2027-01-02) · Apache-2.0

- **Approach.** A voice front end for coding agents; a desktop research preview, tested end to end only in Chrome. A 9B full-duplex speech model (VoiceControl-9B) hears the microphone and emits named tool calls (`open_website`, `switch_to_tab`, …) run locally through AX.
- **Screen.** The voice path uses AX only. An optional visual loop (Qwen3-VL-4B, 16 steps, 120 s) takes a screenshot, re-checks a fingerprint before acting, and after acting looks at 80, 160 and 260 ms.
- **Voice.** A decision every 80 ms with barge-in; it acts after the user finishes, not while they speak.
- **They report** 811 ms median from end of speech to a complete tool call on an A100 (78 synthesized turns), excluding execution, plus speech benchmarks in their technical report (arXiv 2612.13684).
- **For us.** Named tools for simple commands, and the check after actions that something changed. Its fingerprint check before actions is a target check, which AGENTS.md rules out today.

## Protocol research on Skydive

These two projects connected to OpenAI's Skydive and documented the protocol. We did not capture Skydive's traffic ourselves. [How Skydive works](skydive.md) has the full picture and how Open Voice Cursor differs.

### skydive-sdk

[vibheksoni/skydive-sdk](https://github.com/vibheksoni/skydive-sdk) · read at `ba8a22b` (2026-12-29) · 67 stars (GitHub search, 2027-01-02) · MIT

- **Approach.** Points Skydive.exe from the ChatGPT Windows app at a local server that plays OpenAI's side, and drives it with any screenshot-and-JSON agent. One app version only.
- **Protocol.** WebRTC with a screen video track, an Opus microphone track and a pre-negotiated JSON data channel; frames about 33 ms apart.
- **Freshness.** Each command carries `input_video_capture_ntp_ms`, which must match a frame's capture time to the millisecond, or the client returns `stale_context`; if the user moved after that frame, the command is skipped as `user_input` and the client sends `computer.input.nack`. Each command has its own result code.
- **For us.** Tie each reply to its picture's capture time and refuse commands after user input; report a result per command.

### jarvis-arc

[TKasperczyk/jarvis-arc](https://github.com/TKasperczyk/jarvis-arc) · read at `aa401c3` (2026-12-16) · 316 stars (awesome list, 2027-01-01) · MIT

- **Approach.** Static analysis of the Skydive Mac app and a client that connects to the service, sends H.264 video and Opus audio, and runs the returned commands on Linux (Hyprland).
- **Protocol.** `computer.commands` streams `begin`, `delta`, `ready` and `cancelled` updates, each with the frame time it was based on. Video is capped at 30 fps; the context carries time, round-trip time, held keys and confirmed commands; `sleep` can count time already passed (`elapsed_credit`).
- **They report** 380–700 ms from a typed request to the first batch of commands, actions from speech alone about 60 ms before the sentence ended, and no audio back in 37 sessions.
- **For us.** Per-command telemetry (capture to ready, ready to start, execution) and elapsed-credit sleeps.
