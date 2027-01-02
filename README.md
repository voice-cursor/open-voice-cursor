<p align="center">
  <img src="docs/assets/icon.png" width="80" height="80" alt="">
</p>

<h1 align="center">Open Voice Cursor</h1>

<p align="center">
  <b>Control your Mac with your voice. Open source, and fast.</b><br>
  An open-source alternative to OpenAI’s Skydive.<br>
  Say what you want, and it clicks, types, drags and scrolls in any app.
</p>

<p align="center">
  <a href="https://github.com/voice-cursor/open-voice-cursor/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/voice-cursor/open-voice-cursor/actions/workflows/ci.yml/badge.svg?branch=main"></a>
  <a href="https://github.com/voice-cursor/open-voice-cursor/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/voice-cursor/open-voice-cursor?label=release"></a>
  <img alt="macOS 14 or later" src="https://img.shields.io/badge/macOS-14%2B-111111?logo=apple&amp;logoColor=white">
  <img alt="Swift 6.2" src="https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&amp;logoColor=white">
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-blue"></a>
</p>

<p align="center">
  <a href="https://github.com/voice-cursor/open-voice-cursor/releases/latest"><b>Download for Mac</b></a> · <a href="#quick-start">Quick start</a> · <a href="#documentation">Documentation</a> · <a href="#contributing">Contributing</a>
</p>

![Open Voice Cursor and OpenAI’s Skydive playing 2048 side by side, each trying to reach a 256 tile. Skydive showed a slow connection warning throughout.](docs/assets/2048-vs-skydive.gif)

<sub>Same starting board, same typed prompt, one take each. Shown at 6× speed with real-time clocks (<a href="docs/assets/2048-vs-skydive.mp4">original speed MP4</a>). Skydive showed “Slow connection” throughout this run on our proxy, so read it as a demo, not a race. <a href="docs/arena.md#2048-next-to-skydive">How it was run</a></sub>

- **Works in any app.** It uses the screen, the mouse and the keyboard, so your apps need no plug-ins.
- **Starts while you speak.** It acts on the first part of a sentence that is clear, and you can correct it while it works.
- **Your model, your key.** OpenAI, Anthropic, Google Gemini, OpenRouter, or a model on your own Mac.
- **Nothing in between.** A native Swift app with no third-party packages, account, backend or telemetry.

## What’s new

- **Dec 30 · v0.3.1: news of your agents.** A small card tells you when a coding agent is done, has failed or needs you, and pictures in Chrome come sooner with the VoiceCursor extension.
- **Dec 29 · v0.3.0: [your coding agents](docs/setup.md#coding-agents).** Ask what your Codex, Claude Code and Orca sessions are doing and tell them what to do next, by voice or on the Agents page.
- **Dec 28 · v0.2.0: new engine and window.** It starts while you are still speaking, and models, voice, tasks and settings are in one place.
- **Dec 23 · [Cost of each task](docs/setup.md#tasks) and [Claude support](docs/setup.md#claude).**
- **Dec 18 · [Local models](docs/setup.md#local-models).**

See the [changelog](CHANGELOG.md) for everything else.

## Quick start

### Download

[Download the latest release](https://github.com/voice-cursor/open-voice-cursor/releases/latest), open the disk image and drag the app to Applications. It needs a Mac with Apple silicon and macOS 14 or later.

### Build from source

You need macOS 14 or later and Swift 6.2 or later, which comes with the Xcode Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/voice-cursor/open-voice-cursor.git
cd open-voice-cursor
CODESIGN_IDENTITY=- Scripts/try.sh
```

The script builds the app, signs it for this Mac and opens it.

### Build with a coding agent

Paste this into Claude Code, Codex or another agent that can run commands on your Mac. It builds the app and leaves opening it, your key and the macOS permissions to you.

```text
Clone https://github.com/voice-cursor/open-voice-cursor and follow
"When someone asks you to install" in its AGENTS.md.
Do not open the app. Tell me where it is when it is built.
```

### Your first task

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/home-dark.png">
  <img src="docs/assets/home-light.png" width="720" alt="The Home page asks what it should do on this Mac. Below are a button to start with voice and a field to type a request.">
</picture>

1. Follow the three steps the window opens with: connect a model, choose what hears you, and allow **Screen Recording** and **Accessibility**.
2. Open a blank TextEdit document, go back to **Home** and choose **Tap to start with voice**. The window steps aside and Viki, the small cloud, appears at the top right.
3. Say “Type hello in the document”. To type instead, use the field on **Home** or click Viki.

Press **Esc** at any time to pause. The [setup guide](docs/setup.md) covers voice, shortcuts, settings and troubleshooting.

## What it can do

- **Work across apps.** Click, type, drag, scroll and press shortcuts, on every display.
- **Talk or type.** In voice the microphone stays open and you just speak, in English, Chinese, Spanish or a mix.
- **Read and answer.** Ask it to summarize a page. It scrolls, takes notes and shows the answer on the screen.
- **Change course.** Speak or type a correction while it works.
- **Show its work.** **Tasks** has every request, the picture that went with it, each command that came back, and an estimate of the cost.

## Models

| Service | What you need | Status |
| --- | --- | --- |
| OpenAI | An API key | Default, with `gpt-6.1-terra` |
| Anthropic | An API key | Works with Claude Opus 5.6, Sonnet 5.6 and Haiku 5.5 |
| Google Gemini | An API key | Experimental |
| OpenRouter | An API key | Experimental |
| Ollama | A local model that can see pictures | Experimental: [simple requests only](docs/setup.md#which-local-model) |
| LM Studio | A local model that can see pictures | Experimental |
| Any server with a compatible API | Its address | Experimental |

*Experimental* means not to rely on it yet. Ollama has run real tasks, but local models of a size for a 24 GB Mac managed only the simplest. The others have been tested only against simulated services so far. A model has to pass a check with a test picture before it is used. If you try one, [tell us how it went](https://github.com/voice-cursor/open-voice-cursor/issues).

Speech has a model of its own: OpenAI, Google Gemini, Deepgram, ElevenLabs, or macOS speech recognition on macOS 26 and later. [Set up a model](docs/setup.md#model-services) · [Choose a voice model](docs/setup.md#voice-models)

## How it works

```mermaid
flowchart LR
    You["Your words,<br/>as you speak"] --> Engine["Live engine"]
    Screen["Newest picture<br/>of the screen"] --> Engine
    Engine --> Model["Your model"]
    Model -->|commands| Input["Mouse and keyboard"]
    Input -->|what was sent| Engine
```

- **It asks early.** The model gets your words as they are recognized, with the newest picture of the screen.
- **It streams.** Each command runs as soon as its line is complete, and one reply can hold several.
- **It stays connected.** With OpenAI, a session keeps one WebSocket open and sends only what is new.

The model decides what your words mean, and the app carries out its commands. [Architecture](docs/architecture.md) explains the modules, how a task runs and where to start reading the code.

## Speed

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/speed-chart-dark.svg">
  <img src="docs/assets/speed-chart-light.svg" width="840" alt="Speed Grid median time between hits. Skydive was fastest at 704 ms. Open Voice Cursor Quick led the open-source agents at 912 ms, followed by Standard at 1,166 ms and NanoSkydive at 1,884 ms. All hit 10 of 10 targets. Freefall hit 5 of 10 at 5,798 ms. OpenSky hit only one, so it had no median.">
</picture>

Speed Grid shows ten targets, one at a time, on an 8 × 8 grid, and the agent has to look again before each click. Open Voice Cursor on Quick took a median of 912 ms between hits, the fastest of the four open-source agents we tested, and hit every target in all three runs. Skydive, whose model is not public, took 704 ms in one run.

The open-source agents all ran on `gpt-6.1-terra`. Quick is [Thinking effort](docs/setup.md#thinking-effort) `none`; Standard is `low`, the default. These figures and the 2048 demo are from the earlier engine, and the current one has not been measured on either yet. [All runs and conditions](docs/arena.md#numbers-used-in-the-readme) · [Benchmarks you can run](Benchmarks/README.md)

## Long tasks

On 69 tasks of [OSWorld 2.1](https://github.com/xlang-ai/OSWorld-V2) that we ported to macOS virtual machines, Open Voice Cursor averaged 0.55 and OpenAI's Skydive 0.46, one attempt each. The port and the runs are ours, so this is not an official OSWorld score. [Every task and the conditions](docs/osworld.md) · [Why the two differ](docs/skydive.md)

## Safety and privacy

> [!WARNING]
> Open Voice Cursor controls your Mac for real and does not ask before each step. It can send, delete or buy something, type into password fields and run terminal commands as you. Stay nearby, and press **Esc** to pause.

- **You come first.** When you click, scroll or press a key yourself, it lets go and looks again.
- **Direct to your services.** Screenshots, selected text and instructions go to your model service, and audio to your voice service, under your own keys. With macOS speech recognition your voice stays on the Mac.
- **Kept on your Mac.** Keys are in the Keychain. Tasks stay in memory until you quit, and are saved to disk only if you turn on recording.

Read [Privacy, cost and safety](docs/privacy-and-safety.md) before you give it real work. To report a vulnerability, see the [security policy](SECURITY.md).

## Documentation

| Guide | What is in it |
| --- | --- |
| [Setup](docs/setup.md) | First task, voice and controls, settings, models, troubleshooting |
| [Privacy, cost and safety](docs/privacy-and-safety.md) | What is sent and kept, what you pay for, and the limits |
| [Architecture](docs/architecture.md) | Modules, how a task runs, design decisions, where to make common changes |
| [Test notes](docs/arena.md) | How the speed figures and demos were made |
| [Benchmarks](Benchmarks/README.md) | Real desktop tasks for this and other agents |
| [OSWorld 2.1 on macOS](docs/osworld.md) | Long tasks, task by task, next to OpenAI's Skydive |
| [How Skydive works](docs/skydive.md) | Video against pictures, and what this app does about it |
| [Related projects](docs/related-projects.md) | 32 other open-source computer-use agents, as we read their code |
| [Evaluation skills](Benchmarks/skills/README.md) | Building the test image, comparing runs, A/B testing a change |

## Contributing

Bug reports, fixes and new ideas are welcome. Good places to start are the [open issues](https://github.com/voice-cursor/open-voice-cursor/issues) and the table of [common changes](docs/architecture.md#common-changes).

```sh
swift build
swift test                                  # offline, needs a full Xcode
CODESIGN_IDENTITY=- Scripts/package.sh      # builds the app into dist/
```

1. For a larger change, or any new dependency, open an issue first.
2. Work on a branch such as `fix/short-description`, and write [Conventional Commits](https://www.conventionalcommits.org/).
3. Run the three commands above, then open a pull request against `main`.

[CONTRIBUTING.md](CONTRIBUTING.md) has the full guide, with the safety and privacy rules every change must keep. Coding agents should start with [AGENTS.md](AGENTS.md). Everyone taking part follows the [code of conduct](CODE_OF_CONDUCT.md).

## About Voice Cursor

<p>
  <a href="https://www.voicecursor.ai/"><img alt="Made by Voice Cursor" src="https://img.shields.io/badge/Made_by-Voice_Cursor-111111?logo=data%3Aimage%2Fpng%3Bbase64%2CiVBORw0KGgoAAAANSUhEUgAAABwAAAAcCAYAAAByDd%2BUAAAABGdBTUEAALGPC%2FxhBQAAACBjSFJNAAB6JgAAgIQAAPoAAACA6AAAdTAAAOpgAAA6mAAAF3CculE8AAAARGVYSWZNTQAqAAAACAABh2kABAAAAAEAAAAaAAAAAAADoAEAAwAAAAEAAQAAoAIABAAAAAEAAAAcoAMABAAAAAEAAAAcAAAAAGS99KIAAAHLaVRYdFhNTDpjb20uYWRvYmUueG1wAAAAAAA8eDp4bXBtZXRhIHhtbG5zOng9ImFkb2JlOm5zOm1ldGEvIiB4OnhtcHRrPSJYTVAgQ29yZSA2LjAuMCI%2BCiAgIDxyZGY6UkRGIHhtbG5zOnJkZj0iaHR0cDovL3d3dy53My5vcmcvMTk5OS8wMi8yMi1yZGYtc3ludGF4LW5zIyI%2BCiAgICAgIDxyZGY6RGVzY3JpcHRpb24gcmRmOmFib3V0PSIiCiAgICAgICAgICAgIHhtbG5zOmV4aWY9Imh0dHA6Ly9ucy5hZG9iZS5jb20vZXhpZi8xLjAvIj4KICAgICAgICAgPGV4aWY6Q29sb3JTcGFjZT4xPC9leGlmOkNvbG9yU3BhY2U%2BCiAgICAgICAgIDxleGlmOlBpeGVsWERpbWVuc2lvbj4yNTY8L2V4aWY6UGl4ZWxYRGltZW5zaW9uPgogICAgICAgICA8ZXhpZjpQaXhlbFlEaW1lbnNpb24%2BMjU2PC9leGlmOlBpeGVsWURpbWVuc2lvbj4KICAgICAgPC9yZGY6RGVzY3JpcHRpb24%2BCiAgIDwvcmRmOlJERj4KPC94OnhtcG1ldGE%2BCuYattQAAAOSSURBVEgNzVZNbxRHEH09MzveCAnLfMgCX9iccCDCh0jABSTORCGCfwBXcoBTEpKgKEquwDUKEpyNxBUkPuMbkZwIcwLBxZJt4Qv4Y3fnq%2FNer6cZ1mMw0QqlpN6p6ql%2Br6q6uneAjyzmA%2Fje52s3g1ULEsfx%2FgI4AZgJY7AD1nxCsJBjI1Dh5DC2bS0W6fZ3ANxMkmSmP4h%2BQhPF8XcG5ls6bul3%2FkB7xcL%2BliXJr1znA1XUXkj2Pcl%2B4UTsJ%2F%2B7EhPrWBCGaZHnf5YwPkOWcZ%2BF%2BYsvmuXLAT07BvYLlveJ8FjqnhQITlIbNJnAm%2BwHYTvxhAHsgXJy0M8AxmN7QqtuXJM8z5EmXRQFY3uPWLalfNM03dCziu0J2fqunEWRo9Vq4ezZb7BtZMSRijjLMg%2BogDRE1mhEOH36DA4fOgQ2h%2Fd5S1nDrs6ZRtx81IiH1L72woUfiGXtyVOnnD2ybbtttT61UdRwY9fuMasBY%2By%2B%2FZ%2FbTqdtJycn6WusMKJG7J7Se6P5iLiuQd9kWKE3gXElCoPeqbn404%2B4ffsWdo%2BNIQxDXL92zQ12NoIgwMrKKjNm%2BXlLqBrNZtNlX4H0ai1hnnEP0wQ5yysZHR3F8PAwhrduBSPGzp073IiHmo5A%2B5dl3ENbYGJiAvfu3sGXx48jI0a%2F1BOSKElS3zTdbhedTocBqIksddldqrxLOHjG%2FB639uzB%2BN69GP9svDbLqD8C2cpQIEXRu5HUMLIFrqHsJaVdJVRJu%2FQVRp3UE%2BYZlJU6VlJ2aXktqUNL6c%2Fw%2BYvnmJ6exsyTGW5puaL0BjYgZJSOsJfh7Ows5ubm8Or1a9dMsiUpM5HIN9WxMQEeP57BVye%2BdnPsVve%2B%2BlNLKADL0qhUkkuXr%2BCPq1exsLBAy%2BLc%2BfN89jpZ5VYFSl91rdbXZScs%2F28RhtEZ2mOGUc7Pz%2BPps2eYmppip2n%2FUiwtLbkjIKDV1VW0222EUYTl5WUo4%2Fv37mNxcZFJ8iJbV0ozW%2BTZ7yL0RW4MDT1g8Ec0qT2iA1SS9Yvl8bboajM8sxEDqBWDh2m3e1TvvIfhP3Vvx5g2D7fGZkVn810i7PK9P4cF7D%2Fl5KCfVWxPSOUGiTqDJhPmGraD9nXjvr3k5wA31RwbJCmvios8PkrGiSeUxb%2BXKX2DkPQgzfWHyC3Z9I8%2Bon5e%2B4jyi3yX%2BhkqH%2FMzscrbr9cGV3Eqm7wy9T9Q%2FwVpt9rD9mRRoQAAAABJRU5ErkJggg%3D%3D"></a>
  <a href="https://www.producthunt.com/products/voice-cursor"><img alt="#1 Product of the Day on Product Hunt" src="https://img.shields.io/badge/Product_Hunt-%231_Product_of_the_Day-DA552F?logo=producthunt&amp;logoColor=white"></a>
  <a href="https://x.com/VoiceCursor"><img alt="Follow @VoiceCursor on X" src="https://img.shields.io/badge/Follow-@VoiceCursor-000000?logo=x&amp;logoColor=white"></a>
</p>

Open Voice Cursor is made by the team behind **[Voice Cursor](https://www.voicecursor.ai/)**, a voice interface for your computer with dictation, editing by voice and Action Mode across your connected apps, and no API key to set up. This repository is our voice-to-action work in the open. It is not affiliated with OpenAI.

## License

[MIT](LICENSE)
