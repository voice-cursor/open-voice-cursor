# How Skydive works, and how Open Voice Cursor differs

OpenAI's Skydive and Open Voice Cursor do the same job: you speak, and an agent works your Mac. They are built differently. Skydive's model watches a live video of the screen. Open Voice Cursor sends the model one picture with each request, because the model services it can use take pictures, not live video. This page explains how Skydive works, as far as public research shows, what that difference costs, and what Open Voice Cursor does about it.

**Sources.** What we say about Skydive's protocol comes from two public research projects, [vibheksoni/skydive-sdk](https://github.com/vibheksoni/skydive-sdk) (read at `ba8a22b`, 2026-12-29) and [TKasperczyk/jarvis-arc](https://github.com/TKasperczyk/jarvis-arc) (read at `aa401c3`, 2026-12-16), which connected to Skydive and documented what they saw. We did not capture Skydive's traffic ourselves. Skydive changes with each ChatGPT release, so treat this as a snapshot of December 2026; their documents are the authority, and where we infer something we say so. The numbers about Open Voice Cursor and the side-by-side runs are our own.

## Skydive in one session

```mermaid
flowchart LR
    Screen["Screen, H.264 video, ~30 fps"] --> Server["Skydive service<br/>one model"]
    Mic["Microphone, Opus audio"] --> Server
    Server -->|"computer.commands (JSON)"| Client["Skydive app on the Mac"]
    Client -->|"results, input.nack"| Server
```

- **One WebRTC session.** The app sends the screen as an H.264 video track and the microphone as an Opus audio track. Commands come back on a JSON data channel. The data channel is negotiated in advance and the SCTP handshake is carried inside the offer, which saves round trips when a session starts (skydive-sdk).
- **Video, not pictures.** The screen is encoded with ScreenCaptureKit and VideoToolbox. A remotely set frame-rate cap held it at 30 frames a second in jarvis-arc's sessions. Other displays are shown as thumbnails beside the main one. jarvis-arc documents a budget per display that leaves 1080p unscaled; on a 4K display, skydive-sdk's author saw frames about 1,100 pixels wide in the Windows client.
- **One model hears and sees.** The audio goes to the same session as the video. jarvis-arc saw actions arrive from speech alone, with no text sent, once about 60 ms before the sentence ended. So there is no separate recognizer deciding when the user has finished. In 37 sessions, jarvis-arc received no audio back: Skydive answers on the screen, not aloud.
- **Commands stream.** `computer.commands` carries updates with `op` set to `begin`, `delta`, `ready` or `cancelled`. The app runs a command when it is `ready`, while later ones are still being written. The model is taught a compact line format (`move X,Y`, `sleep`, key holds and releases), while the wire carries JSON objects. We infer that the service turns one into the other; neither project shows that step.
- **Every command names its frame.** Each command carries `input_video_capture_ntp_ms`, the capture time of the video frame it was based on. It has to match a real frame to the millisecond (skydive-sdk). If the person touched the mouse or keyboard after that frame, the app refuses the command and sends `computer.input.nack`. Each command gets its own result: succeeded, skipped, failed, or stale.
- **The model knows where it is in time.** Its context carries the date, a monotonic clock, the frame time, the round-trip time, the keys being held, and which commands were confirmed (jarvis-arc). `sleep` can count time that has already passed (`elapsed_credit`).
- **Accessibility on request.** The model sees pixels and clicks pixels. It can ask for the accessibility tree with `inspect` when it needs one.
- **Input.** jarvis-arc lists Quartz events (including events aimed at one app), HID events and Accessibility actions in the Mac client. Which it uses when is not documented.
- **Speed.** jarvis-arc measured 380–700 ms from a typed request to the first batch of commands.

## What video buys, and what it costs

With a live stream, the model never waits for a picture. It sees the screen change while it works, and it can start on the first clear words. That is why Skydive reacts faster: on our [Speed Grid](arena.md), where the agent has to look again before each click, Skydive's median gap between hits was 704 ms in one run, and Open Voice Cursor's was 912 ms on Quick (an earlier engine, build `45728d1`).

The cost is in what the model service has to accept: a video stream and audio going into a model while it is generating. The model APIs that Open Voice Cursor supports (OpenAI Responses, Anthropic Messages, and OpenAI-compatible chat for Gemini, OpenRouter and local servers) take a request with pictures and return a reply. New input cannot join a reply that is already being written. A live stream also sends the whole desktop all the time; Open Voice Cursor sends a picture only with a request.

## How Open Voice Cursor makes up for it

| Skydive has | Open Voice Cursor does |
| --- | --- |
| A continuous video stream | Keeps a 30 fps ScreenCaptureKit stream running and takes the picture from it when the screen should be ready. In Chrome, with the VoiceCursor Chrome extension, `PageSettle` takes it 0.3 s after the page has loaded (at most 10 s), or 0.4 s after input when nothing loads. Elsewhere it waits 1 s after the last input. |
| Commands that run as they stream | The reply is one JSON array per line. Each line runs as soon as it is complete, while the rest is still being written. |
| One model that hears and sees | The voice service streams words while the user speaks. `EnginePlans` sends the words so far and the newest picture to the model early, so work can start before the sentence ends. |
| A session that stays open | One WebSocket for the whole session with OpenAI. Each request sends only what is new, and `EngineReadyLine` opens the connection ahead with the fixed instructions. |
| Commands tied to a frame, refused after user input | The user's own click, scroll or key drops the rest of the reply, and the task goes on from a new picture once their hands have been still for 0.7 s. Tying each command to its picture's time is planned: [#37](https://github.com/voice-cursor/open-voice-cursor/issues/37). |
| A result for each command | The next request lists what was sent, and a refused input or an unreadable reply is reported to the model. |
| Stop and hang up | `done`, `answer`, `ask`, `cancel` or `unfinished` end a task, and `hangup` ends the session. After `unfinished` the task is sent back up to twice, thinking one step harder. |
| No spoken answers | Answers can be read aloud; this is off by default. |

[Architecture](architecture.md) has the code for each of these.

## Results

- **Long tasks.** On 69 OSWorld 2.1 tasks on macOS, Open Voice Cursor averaged 0.55 and Skydive 0.46, one attempt each. The biggest gain came from the `unfinished` command and sending the task back, not from speed; that build did not yet have `PageSettle`. [Every task](osworld.md)
- **Reaction.** Skydive is faster between clicks: 704 ms against 912 ms on Speed Grid, measured on an earlier Open Voice Cursor engine. [Test notes](arena.md)
- **Picture timing in Chrome.** Taking the picture when the page has loaded, instead of after a fixed 1 s, cut the total time of 11 short web tasks by 27% (sum of per-task medians over three runs, 80.6 s to 58.6 s), with every run passing on both sides. A twelfth task, which waits for a video to play, is left out of that figure; with it the cut is 10%.
- **Picture timing elsewhere.** An earlier picture outside Chrome, with a check one second later that withdraws the request if the screen kept changing, is being measured. In a first run the pictures came 0.2–0.6 s earlier, and the total time of five long tasks fell by 5%, within the noise of one attempt each.

## What we are taking from Skydive next

1. **Frame times on commands.** Stamp each reply with the time of the picture it was based on, and refuse a command when the user's input came after that picture. This needs no video. [#37](https://github.com/voice-cursor/open-voice-cursor/issues/37)
2. **Time and state in the context.** Tell the model how much time has passed, which keys are held and which commands took effect. [#41](https://github.com/voice-cursor/open-voice-cursor/issues/41)
3. **Per-command timing.** Record capture to ready, ready to start, and execution for each command, as Skydive's telemetry does, so that changes can be measured step by step. [#41](https://github.com/voice-cursor/open-voice-cursor/issues/41)

Other ideas, from the [open-source projects we studied](related-projects.md), wait for an A/B test before we build them.
