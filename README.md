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
  <a href="https://github.com/voice-cursor/open-voice-cursor/releases/latest"><b>Download for Mac</b></a> · <a href="#build-from-source">Build from source</a> · <a href="#get-started">Get started</a>
</p>

![Open Voice Cursor and OpenAI’s Skydive playing 2048 side by side, each trying to reach a 256 tile. Skydive showed a slow connection warning throughout.](docs/assets/2048-vs-skydive.gif)

<sub>Same starting board, same typed prompt, one take each. Shown at 6× speed with real-time clocks (<a href="docs/assets/2048-vs-skydive.mp4">original speed MP4</a>). Skydive showed “Slow connection” throughout this run on our proxy, so read it as a demo, not a race. <a href="docs/arena.md#2048-next-to-skydive">How it was run</a></sub>

- **Fastest open-source agent we tested.** 912 ms median between clicks in our Speed Grid test, all ten targets hit. Skydive’s closed model took 704 ms.
- **Beat Skydive to 256 in our 2048 demo:** 28.3 s against 82.5 s.
- **Free and open source.** A native Swift Mac app, MIT licensed. Bring your own key for OpenAI, Anthropic, Google Gemini or OpenRouter, or run a model on your Mac. No account, backend or telemetry.

<p>
  <a href="https://www.voicecursor.ai/"><img alt="Made by Voice Cursor" src="https://img.shields.io/badge/Made_by-Voice_Cursor-111111?logo=data%3Aimage%2Fpng%3Bbase64%2CiVBORw0KGgoAAAANSUhEUgAAABwAAAAcCAYAAAByDd%2BUAAAABGdBTUEAALGPC%2FxhBQAAACBjSFJNAAB6JgAAgIQAAPoAAACA6AAAdTAAAOpgAAA6mAAAF3CculE8AAAARGVYSWZNTQAqAAAACAABh2kABAAAAAEAAAAaAAAAAAADoAEAAwAAAAEAAQAAoAIABAAAAAEAAAAcoAMABAAAAAEAAAAcAAAAAGS99KIAAAHLaVRYdFhNTDpjb20uYWRvYmUueG1wAAAAAAA8eDp4bXBtZXRhIHhtbG5zOng9ImFkb2JlOm5zOm1ldGEvIiB4OnhtcHRrPSJYTVAgQ29yZSA2LjAuMCI%2BCiAgIDxyZGY6UkRGIHhtbG5zOnJkZj0iaHR0cDovL3d3dy53My5vcmcvMTk5OS8wMi8yMi1yZGYtc3ludGF4LW5zIyI%2BCiAgICAgIDxyZGY6RGVzY3JpcHRpb24gcmRmOmFib3V0PSIiCiAgICAgICAgICAgIHhtbG5zOmV4aWY9Imh0dHA6Ly9ucy5hZG9iZS5jb20vZXhpZi8xLjAvIj4KICAgICAgICAgPGV4aWY6Q29sb3JTcGFjZT4xPC9leGlmOkNvbG9yU3BhY2U%2BCiAgICAgICAgIDxleGlmOlBpeGVsWERpbWVuc2lvbj4yNTY8L2V4aWY6UGl4ZWxYRGltZW5zaW9uPgogICAgICAgICA8ZXhpZjpQaXhlbFlEaW1lbnNpb24%2BMjU2PC9leGlmOlBpeGVsWURpbWVuc2lvbj4KICAgICAgPC9yZGY6RGVzY3JpcHRpb24%2BCiAgIDwvcmRmOlJERj4KPC94OnhtcG1ldGE%2BCuYattQAAAOSSURBVEgNzVZNbxRHEH09MzveCAnLfMgCX9iccCDCh0jABSTORCGCfwBXcoBTEpKgKEquwDUKEpyNxBUkPuMbkZwIcwLBxZJt4Qv4Y3fnq%2FNer6cZ1mMw0QqlpN6p6ql%2Br6q6uneAjyzmA%2Fje52s3g1ULEsfx%2FgI4AZgJY7AD1nxCsJBjI1Dh5DC2bS0W6fZ3ANxMkmSmP4h%2BQhPF8XcG5ls6bul3%2FkB7xcL%2BliXJr1znA1XUXkj2Pcl%2B4UTsJ%2F%2B7EhPrWBCGaZHnf5YwPkOWcZ%2BF%2BYsvmuXLAT07BvYLlveJ8FjqnhQITlIbNJnAm%2BwHYTvxhAHsgXJy0M8AxmN7QqtuXJM8z5EmXRQFY3uPWLalfNM03dCziu0J2fqunEWRo9Vq4ezZb7BtZMSRijjLMg%2BogDRE1mhEOH36DA4fOgQ2h%2Fd5S1nDrs6ZRtx81IiH1L72woUfiGXtyVOnnD2ybbtttT61UdRwY9fuMasBY%2By%2B%2FZ%2FbTqdtJycn6WusMKJG7J7Se6P5iLiuQd9kWKE3gXElCoPeqbn404%2B4ffsWdo%2BNIQxDXL92zQ12NoIgwMrKKjNm%2BXlLqBrNZtNlX4H0ai1hnnEP0wQ5yysZHR3F8PAwhrduBSPGzp073IiHmo5A%2B5dl3ENbYGJiAvfu3sGXx48jI0a%2F1BOSKElS3zTdbhedTocBqIksddldqrxLOHjG%2FB639uzB%2BN69GP9svDbLqD8C2cpQIEXRu5HUMLIFrqHsJaVdJVRJu%2FQVRp3UE%2BYZlJU6VlJ2aXktqUNL6c%2Fw%2BYvnmJ6exsyTGW5puaL0BjYgZJSOsJfh7Ows5ubm8Or1a9dMsiUpM5HIN9WxMQEeP57BVye%2BdnPsVve%2B%2BlNLKADL0qhUkkuXr%2BCPq1exsLBAy%2BLc%2BfN89jpZ5VYFSl91rdbXZScs%2F28RhtEZ2mOGUc7Pz%2BPps2eYmppip2n%2FUiwtLbkjIKDV1VW0222EUYTl5WUo4%2Fv37mNxcZFJ8iJbV0ozW%2BTZ7yL0RW4MDT1g8Ec0qT2iA1SS9Yvl8bboajM8sxEDqBWDh2m3e1TvvIfhP3Vvx5g2D7fGZkVn810i7PK9P4cF7D%2Fl5KCfVWxPSOUGiTqDJhPmGraD9nXjvr3k5wA31RwbJCmvios8PkrGiSeUxb%2BXKX2DkPQgzfWHyC3Z9I8%2Bon5e%2B4jyi3yX%2BhkqH%2FMzscrbr9cGV3Eqm7wy9T9Q%2FwVpt9rD9mRRoQAAAABJRU5ErkJggg%3D%3D"></a>
  <a href="https://www.producthunt.com/products/voice-cursor"><img alt="#1 Product of the Day on Product Hunt" src="https://img.shields.io/badge/Product_Hunt-%231_Product_of_the_Day-DA552F?logo=producthunt&amp;logoColor=white"></a>
  <a href="https://x.com/VoiceCursor"><img alt="Follow @VoiceCursor on X" src="https://img.shields.io/badge/Follow-@VoiceCursor-000000?logo=x&amp;logoColor=white"></a>
</p>

## What's new

- **Dec 28 · New engine, new window.** It starts while you are still speaking. Models, voice, tasks and settings are in one window. [Build from source](#build-from-source) · [What changed](CHANGELOG.md)
- **Dec 28 · Any model service, and a voice model of its own.** [Models](docs/setup.md#model-services) · [Voice](docs/setup.md#voice-models)
- **Dec 23 · See what each task cost.** [Setup guide](docs/setup.md#tasks)
- **Dec 23 · Claude support.** [Setup guide](docs/setup.md#claude)
- **Dec 18 · Local models.** [Setup guide](docs/setup.md#local-models)
- **Dec 17 · v0.1.0.** [Download for Mac](https://github.com/voice-cursor/open-voice-cursor/releases/latest)

## Speed

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/speed-chart-dark.svg">
  <img src="docs/assets/speed-chart-light.svg" width="840" alt="Speed Grid median time between hits. Skydive was fastest at 704 ms. Open Voice Cursor Quick led the open-source agents at 912 ms, followed by Standard at 1,166 ms and NanoSkydive at 1,884 ms. All hit 10 of 10 targets. Freefall hit 5 of 10 at 5,798 ms. OpenSky hit only one, so it had no median.">
</picture>

Our Speed Grid test shows ten targets one at a time on an 8 × 8 grid. The agent has to look again before each click. Skydive had the shortest median gap between hits (704 ms in one run). Open Voice Cursor Quick led the open-source agents at 912 ms and hit all ten targets in all three runs.

These figures and the 2048 demo are from the earlier engine, before the change described in the [changelog](CHANGELOG.md). The current one has not been measured on either yet.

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
- **See what it did.** The Tasks page shows every request, the picture that went with it and each command that came back, and what the task cost.
- **Make it yours.** Every setting is in the app and in one JSON file.

## About Voice Cursor

**[Voice Cursor](https://www.voicecursor.ai/)** is a voice interface for your computer: speak to it, and it handles the rest. Its dictation turns speech into clean, formatted text, lets you edit by voice and learns how you spell names. Its **Action Mode** goes further: say what you want done, and Voice Cursor works out the steps, carries them out across your connected apps and shows you the result. Open Voice Cursor is our voice-to-action work in the open, and we’ll keep making it faster and more capable.

- **Open Voice Cursor** (this repository): open source, for macOS. It uses your own keys and controls the screen, mouse and keyboard directly.
- **[Voice Cursor](https://www.voicecursor.ai/)**: dictation, editing by voice and Action Mode across your connected apps, with no API key to set up.

## Get started

1. [Download Open Voice Cursor](https://github.com/voice-cursor/open-voice-cursor/releases/latest), open the disk image and drag the app to Applications.
2. Follow the three steps the window opens with: connect a model with your API key, choose what hears you (the same key with OpenAI or Google Gemini, another service, or macOS itself), and allow **Screen Recording** and **Accessibility**.
3. Open a blank TextEdit document, then go back to **Home** and choose **Tap to start with voice**. The window steps aside and Viki appears at the top right.
4. Say “Type hello in the document”. You can also type the request on **Home**, or click Viki to type at any time.

### Build from source

```sh
git clone https://github.com/voice-cursor/open-voice-cursor.git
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
