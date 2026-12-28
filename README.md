# Open Voice Cursor

**Control your Mac with your voice. Open source, and fast.** An open-source alternative to OpenAI’s Skydive: say what you want, and it clicks, types, drags and scrolls in any app.

![Open Voice Cursor and OpenAI’s Skydive playing 2048 side by side, each trying to reach a 256 tile. Skydive showed a slow connection warning throughout.](docs/assets/2048-vs-skydive.gif)

Same starting board, same typed prompt, one take each. Shown at 3× speed with real-time clocks ([original speed MP4](docs/assets/2048-vs-skydive.mp4)). Skydive showed “Slow connection” throughout this run on our proxy, so read it as a demo, not a race. [How it was run](docs/arena.md#2048-next-to-skydive)

- **Fastest open-source agent we tested.** 912 ms median between clicks in our Speed Grid test, all ten targets hit. Skydive’s closed model took 704 ms.
- **Beat Skydive to 256 in our 2048 demo:** 28.3 s against 82.5 s.
- **Free and open source.** A native Swift Mac app, MIT licensed. Bring your own OpenAI key, or choose another service or a local model. No account, backend or telemetry.

Made by **[Voice Cursor](https://www.voicecursor.ai/)**, [#1 Product of the Day on Product Hunt](https://www.producthunt.com/products/voice-cursor). Follow us on [X](https://x.com/VoiceCursor).

**[Download for Mac](https://github.com/withalignai/open-voice-cursor/releases/latest)** (Apple silicon, macOS 14+) · [Build from source](#build-from-source) · [Get started](#get-started)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/speed-chart-dark.svg">
  <img src="docs/assets/speed-chart-light.svg" width="840" alt="Speed Grid median time between hits. Skydive was fastest at 704 ms. Open Voice Cursor Quick led the open-source agents at 912 ms, followed by Standard at 1,166 ms and NanoSkydive at 1,884 ms. All hit 10 of 10 targets. Freefall hit 5 of 10 at 5,798 ms. OpenSky hit only one, so it had no median.">
</picture>

## Speed

Our Speed Grid test shows ten targets one at a time on an 8 × 8 grid. The agent has to look again before each click. Skydive had the shortest median gap between hits (704 ms in one run). Open Voice Cursor Quick led the open-source agents at 912 ms and hit all ten targets in all three runs.

These figures were measured with the earlier engine, before the change described in the [changelog](CHANGELOG.md). The current one has not been measured on this test yet.

We ran all four open-source agents on `gpt-6.1-terra`. Skydive’s model is not public. To try Quick, set [Thinking effort](docs/setup.md#thinking-effort) to `none` on Terra. This skips reasoning. Standard uses `low`, the default. [See all runs and conditions](docs/arena.md#numbers-used-in-the-readme).

## Why it is fast

- **It starts while you speak.** The model gets your words as they are recognized and acts on the first part that is clear.
- **Streaming.** Each command runs as soon as the model finishes writing its line, and one reply can hold several.
- **One connection per session.** Turns share a WebSocket and send only what changed.


## What it can do

Open Voice Cursor is an open-source macOS app written in Swift. It uses the screen, mouse and keyboard, so your apps need no plug-ins.

- **Talk or type.** In voice the microphone stays open and you just speak. Use English, Chinese, Spanish or a mix.
- **Read and answer.** Ask it to summarize a page. It scrolls, takes notes and shows the answer on screen.
- **Change course.** Speak or type a correction while it works. Press **Esc** to take over immediately.
- **See what it did.** The Tasks page shows every request, the picture that went with it and each command that came back.
- **Make it yours.** Every setting is in the app and in one JSON file.

## About Voice Cursor

**[Voice Cursor](https://www.voicecursor.ai/)** is a voice interface for your computer: speak to it, and it handles the rest. Its dictation turns speech into clean, formatted text, lets you edit by voice and learns how you spell names. Its **Action Mode** goes further: say what you want done, and Voice Cursor works out the steps, carries them out across your connected apps and shows you the result. Open Voice Cursor is our voice-to-action work in the open, and we’ll keep making it faster and more capable.

- **Open Voice Cursor** (this repository): open source, for macOS. It uses your own keys and controls the screen, mouse and keyboard directly.
- **[Voice Cursor](https://www.voicecursor.ai/)**: dictation, editing by voice and Action Mode across your connected apps, with no API key to set up.

## Get started

1. [Download Open Voice Cursor](https://github.com/withalignai/open-voice-cursor/releases/latest), open the disk image and drag the app to Applications.
2. Follow the three steps the window opens with: connect a model with your API key, choose what hears you (the same key with OpenAI or Google Gemini, another service, or macOS itself), and allow **Screen Recording** and **Accessibility**.
3. Open a blank TextEdit document, then go back to **Home** and choose **Tap to start with voice**. The window steps aside and Viki appears at the top right.
4. Say “Type hello in the document”. You can also type the request on **Home**, or click Viki to type at any time.

### Build from source

```sh
git clone https://github.com/withalignai/open-voice-cursor.git
cd open-voice-cursor
CODESIGN_IDENTITY=- Scripts/try.sh
```

You need macOS 14+ and Swift 6.2+ (available with Xcode Command Line Tools). The script builds, signs and opens the app.

## Safety and privacy

Open Voice Cursor controls your Mac without asking before each step. It acts on what you say before you finish the sentence, and it does not block any app or field: it can type into password fields, use password managers and run terminal commands as you. Stay nearby. Press **Esc** to pause; when you use the mouse or keyboard yourself, it lets go and looks again.

Screenshots, selected text and instructions go directly to the service of your model, and audio to the voice service you choose, under your own keys. With macOS speech recognition your voice stays on the Mac. Tasks are kept in memory until you quit, and on your Mac only if you turn on recording. Open Voice Cursor has no backend or telemetry and requires no separate account. [Privacy, cost and safety](docs/privacy-and-safety.md) · [Security policy](SECURITY.md)

## Learn more

- [Setup and troubleshooting](docs/setup.md) covers permissions, voice controls and known limits.
- [Test notes](docs/arena.md) include the [original 2048 run](docs/arena.md#2048-run) and [Speed Grid replay](docs/assets/arena-race.gif).
- [Contributing](CONTRIBUTING.md) · [Agent instructions](AGENTS.md) · [Code of conduct](CODE_OF_CONDUCT.md)

[Changelog](CHANGELOG.md) · [MIT license](LICENSE)
