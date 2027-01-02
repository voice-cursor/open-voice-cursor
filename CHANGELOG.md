# Changelog

All notable changes to this project will be documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Changed

- For tab switches, the model is instructed to use only open tab titles in the current window, ask when several match, and report a missing tab without reopening it.

### Fixed

- A task could sit still for minutes after the model had already said what to do next, such as looking again or finishing, while the rest of its reply never came. The task now goes on 3 seconds after that command.

## [0.3.1] - 2026-12-30

### Added

- **News of your coding agents.** A small card under Viki, or in Viki's place without a session, tells you when an agent is done, has failed or needs you. Several lie in a pile that opens under the pointer. A click opens the session, and Viki knows which one you mean by “tell it to go on”. Choose all sessions, only those you gave something to from here, or none in **Settings → General**.

### Changed

- **Faster in Chrome with the VoiceCursor Chrome extension.** When the extension is installed and Chrome is in front, the next picture comes once the page has loaded, or after 0.4 seconds when nothing started loading, instead of a fixed second later. Only the address and loading state of your tabs are read, and they stay on your Mac.

### Fixed

- Viki could stay away for a whole session, although the session ran, after a full-screen or split-view space had been closed.

## [0.3.0] - 2026-12-29

### Added

- **Coding Agents** in Tools, off by default. Ask by voice what your Codex, Claude Code and Orca sessions are doing, pass a message on, start a task in a new session or stop one. It reaches the sessions directly, in a terminal, an editor or a desktop app, without using their windows. It never answers an approval.
- **An Agents page.** A tab for each coding agent, with its sessions sorted into Open, Active and All, earlier ones by day, and a search. A session opens to what was said last, with a field to send it a message.
- **Check for updates.** The app asks GitHub once a day whether a newer version is out and says so at the bottom of the window. It downloads and installs nothing by itself. Turn it off in **Settings → General**.
- **Where the time of a task went.** A task shows thinking and acting on one bar, how long each command took, and tokens and cost next to each request.
- **Run Again** on a task starts it once more with the same words.
- A failed task says why in the list, too.

### Changed

- The setup on Home can be closed to look around. Nothing starts before it is done: the next press opens it again.
- The first step of the setup is one page: the service, its key and the model, checked with one press. A key that can also hear sets up voice.
- A key that stops working later no longer brings back the setup. A small card asks for a new one.
- In **Settings → Models**, a new key goes straight into the field of its service.

### Fixed

- A key that is missing, wrong or was taken back stops a session before it starts, and Home says so at launch. Voice no longer switches between Listening and Reconnecting without end.
- What was said about a refused key goes away as soon as a new one works.

## [0.2.1] - 2026-12-28

### Fixed

- Several commands on one line, as local models sometimes write them, are read in their order instead of being refused.
- A drag right after another drag, and a key held right after a click, no longer fail because the app's own last click still counted as your hand on the mouse.

### Documentation

- What Claude and local Qwen models did in real tasks, and which local model to try.

## [0.2.0] - 2026-12-28

### Changed

- **New live engine.** It starts on your words while you are still speaking, sees the pointer and every display, and keeps one connection for the session. It no longer checks targets, windows or pixels before a click and no longer blocks apps, password fields or shortcuts. Your own click, scroll or key makes it let go and look again; **Esc** still pauses. Building from source now needs Swift 6.2.
- **New window.** Open Voice Cursor is now a Dock app with one window: **Home** to start by voice or with a typed request, **Tasks**, and **Settings** with a search. It replaces the setup window, **Start Now** and Task History, and steps aside when a session starts.
- **Viki at the top right** replaces the capsule. With the microphone open you see Viki's face above a small pill; without it, a field to type in. Clicking Viki, or the shortcut **⌃ Space** (**⌃⌥⌘ R** where macOS uses that), switches between the two. Typing does not end the task: it sends no clicks or keys while the field has the keyboard, and then goes on with your words. Answers appear in a card under Viki.
- **Allow** for Screen Recording and Accessibility opens System Settings with a card to drag the app from, and first clears a grant left by a build with another signature, which macOS shows as on but does not honor.
- When System Settings quits the app for a new Screen Recording permission, the app opens again by itself.
- No talk key any more: in voice the microphone stays open and you just talk. `shortcuts.talk` in the settings file is ignored.
- When the model wants to end a task that is not fully done, it is sent back up to twice to try another way, thinking one step harder. Only then you are told what is missing.
- **Tools** page: a card for each tool, and a page with what it does and how to install it. The first is the VoiceCursor Chrome Extension, which is not available yet.
- **Read answers aloud** in Settings, off by default.
- The connection to OpenAI is opened before a session needs it and kept open, so the first request no longer waits about a second for it. It carries only the app's fixed instructions.
- Right-click an answer card to copy it.
- An `OPENAI_API_KEY` your shell exports is found and offered; one press checks and saves it.
- A lost microphone or speech connection is opened again up to five times before the session goes on with typing.
- A key that has passed its check is not checked again at each launch. A start checks a new key or model by itself.
- Tasks show each request with its picture, prompt and commands. They stay in memory until you quit; with recording on they are kept on this Mac and listed again at the next launch. The old trace logs are no longer written or read.
- The app, its repository (`voice-cursor/open-voice-cursor`), bundle ID, executable, Swift modules and log folder all carry the name Open Voice Cursor now. macOS sees a new app: allow Screen Recording and Accessibility once more, and add your key again.

### Added

- **A voice model of its own.** Speech can go to OpenAI, Google Gemini, Deepgram or ElevenLabs, whichever service runs the model, or stay on the Mac with the speech recognition of macOS 26. [How to choose](docs/setup.md#voice-models)
- **A setup in three steps** that comes before Home: a model, a voice model, Mac access. The voice step can be skipped. Without anything to hear you, every way into voice is off and says why.
- **Other model services.** **Settings → Models** connects OpenAI, Anthropic, Google Gemini, OpenRouter, Ollama, LM Studio or any server with a compatible API, and tries a model before it takes over. [How to set one up](docs/setup.md#model-services)
- **What each task cost.** **Tasks** shows an estimate from list prices for every task and request, or the tokens where the price is not known. [How it is counted](docs/setup.md#tasks)
- **Claude keeps the session.** Requests to Anthropic carry only what is new instead of the whole session. [How it works](docs/setup.md#claude)
- **Local models work with less setup.** They are asked for little thinking, a reply that ran out while thinking is asked for once more without it, commands written as tool calls are understood, and requests to this Mac do not go through a system proxy. [How to use one](docs/setup.md#local-models)
- `Benchmarks`: real desktop tasks with checks, run on Open Voice Cursor, Skydive and other agents.
- All settings in one file, `~/.config/open-voice-cursor/config.json`, applied as soon as it is saved. New ones are action speed, the service tier, what the shortcut opens, the theme, the shortcut and custom instructions.
- `Scripts/release.sh` builds the signed and notarized disk image.

### Removed

- The checks before an input: script editors, Keychain, password managers, password fields and the shortcuts for log out and lock screen are no longer blocked. See [Safety and limits](docs/privacy-and-safety.md#safety-and-limits).
- The earlier engine (`LiveBrain`), its talk key and its list of blocked apps and shortcuts. The app had stopped using them.
- `Scripts/package.sh --skip-cli`, which did nothing.

## [0.1.0] - 2026-12-17

### Changed

- The app is now called Open Voice Cursor and the repository is `withalignai/open-voice-cursor`. It was developed as SkySteer; the bundle ID, executable name, Swift modules and the `~/Library/Logs/SkySteer` folder keep the old name, so existing permissions, saved keys and logs carry over.

### Added

- `LiveBrain` captures the main display with ScreenCaptureKit, sends task requests and connection warm-ups to OpenAI, checks targets on screen before acting, and keeps a local task history.
- `MacDesktop` handles macOS permissions, takeover monitoring, and real mouse and keyboard input through `CGEvent`.
- `Providers` handles OpenAI model verification, warm-up throttling, and OpenAI Realtime voice transcription.
- Native macOS menu-bar app (`SkySteerApp`) with Connect OpenAI setup, explicit start of Execute, floating status capsule, and Task History viewer.
- Local packaging and trial scripts (`Scripts/package.sh`, `Scripts/try.sh`) with automatic local/Apple certificate detection, ad-hoc fallback, and `--skip-cli` compatibility.
- Open-source documentation and GitHub templates (`CONTRIBUTING.md`, `SECURITY.md`, `CODE_OF_CONDUCT.md`, `CHANGELOG.md`, and `.github/` issue and pull request templates).
- **Connect OpenAI** offers GPT-6.1 Terra (default), GPT-6.2 Sol and GPT-6.3 Astra, or any model typed under **Other…**, with an **Effort** picker that shows only the `reasoning.effort` values the chosen model takes. `low` is the default; tasks only use it, and Check Model and warm-ups always send `low`. It replaces **Execute Speed** (**Standard** was `low`, **Quick** was `none`).
- Speech and text in any language, detected automatically. The model decides what words mean, including stopping the current task.
- **Continue** goes on with a paused task from the current screen without repeating input. **Add to Task** corrects a running one. Task, microphone and session end separately.
- The capsule tells **Done** from **No Action**, **Not Verified** and **Question**, and names how you took over.
- Hold Right Command to talk; letting go ends the sentence. The microphone is closed otherwise, and the capsule says how to talk while no task runs. macOS asks for microphone access the first time.
- Hands-free is off when a session starts. Pressing the talk key twice, the microphone button or **Talk** in the menu bar turns it on or off.
- Transcription gets the languages and keyboards set up on the Mac and the names of open apps as hints, so app names are recognized better.
- If the microphone is allowed, a connection for transcription opens when a session starts and is kept ready until it ends, so a short command no longer waits about two seconds for a new one. It carries no audio and nothing about your Mac until you hold the talk key.
- The capsule shows **Listening** while you speak and **Transcribing** while your words are turned into text.
- The talk key is a setting. Right Command stays the default; `defaults write io.github.withalignai.skysteer talkKey rightOption` picks another modifier key.
- The model can look at a part of the screen in full resolution, list running apps, move the pointer, and hold and release the mouse button.
- Opt-in **Record Sessions for Review** menu-bar switch (off by default, remembered until you turn it off, with a red dot on the capsule during a session and **Show Recordings in Finder**) that saves local-only session recordings (`events.jsonl`, `meta.json`, and uploaded request JPEGs) under `~/Library/Logs/SkySteer/recordings/`, and packaged build revision stamping (`SkySteerRevision`) recorded in trace `session_started` events and recording metadata.
- Task notes: the model can `note` what a screen shows and keep it for the rest of the task, up to 6,000 characters, then rewrite them shorter. Notes survive new words, pauses and Continue, and are cleared when a new task starts or you stop. They stay in memory and never reach the task log; only a recording you turn on saves them.
- **Answer** bubble: the model can end a task with a reply, such as the summary of a page, shown as a frosted-glass card next to what it is about, or under the capsule when it is about nothing on the screen. Long answers scroll; right-click copies. A close button appears over its corner on hover, and it also closes with the next task or the end of the session.
- Terminal apps can be used in tasks. Script editors, Keychain, password managers and system authentication dialogs stay blocked.
- A pasted key that passes **Check Model** is saved in the Keychain and filled in again at the next launch, so restarting Open Voice Cursor no longer asks for it. **Forget Key** removes it.

### Removed

- The list of allowed keyboard shortcuts. The model can press any key chord it can name; only log out (`cmd+shift+q`, `cmd+opt+shift+q`) and lock screen (`ctrl+cmd+q`) are refused.
- Rehearsal, ghost-cursor previews and approval prompts. Execute is the only way to run a task and does not ask before each step. Task History still reads older logs.
- The **Stop** button on the capsule. **Stop** is in the menu bar.
- **Show Answer**. A closed answer bubble is not opened again.

### Changed

- The README is shorter: a real-time recording, three numbers, the speed table and a short start guide. The first task, voice and controls and known limits moved to `docs/setup.md`, and cost, privacy and safety details to `docs/privacy-and-safety.md`.
- Open Voice Cursor asks fewer questions. It acts on the most likely meaning, and asks only when what to send or type is missing or a wrong guess could not be taken back. Talk that is not meant for it gets no question and does not change a running task.
- A task has no limit on requests any more. It goes on until it is done, needs you, cannot go on, or you stop it. It used to fail after 30.
- The floating HUD is now a compact frosted-glass pill with the animated Viki cloud avatar, reactive four-bar voice waveform (and marquee dots while thinking or working), hands-free, type, and end-session controls, and a clean floating status bubble below the pill.
- Hands-free lets OpenAI decide where a sentence starts and ends (`gpt-transcribe` with semantic turn detection and near-field noise reduction) instead of a local loudness check. A short pause in the middle of a phrase no longer cuts it in two, and sound nearby no longer has to stop before a sentence can end. While hands-free is on, all microphone audio streams to OpenAI, not only speech. Turning it off closes the microphone at once and still carries out a sentence you were saying. Its connection is replaced before it expires and once when it is lost, between sentences.
- Opening the task field or turning on hands-free connects to OpenAI again if the connection was lost, as holding the talk key already did, so the first action after Send does not wait for it. Trace logs record when and why a connection closed as `socket_closed`.
- Sound without words, such as music or a cough, no longer pauses a running task. It goes on from a new picture. Words that were heard and then lost still pause it.
- Setup reads from top to bottom: allow Mac access, connect OpenAI, choose the speed, start. A finished step folds to one line, **Execute Speed** is always in view, and what Execute does stands in one short paragraph above **Start Now**, which was called **Start Execute**.
- The status bubble appears only when there is something to say. **Done** goes away by itself after 2 seconds. Advice about moving the mouse shows only when Open Voice Cursor has not seen any input.
- The capsule stays after **End Session** and says **Open Voice Cursor Is Off**, with **Start Now** to go on, or **Open Settings** when something is missing. It also takes over when the setup window is closed or behind other windows.
- **Talk Key** in setup: press or click one of six modifier keys. The keycap lights up when the key reaches Open Voice Cursor.
- Open Voice Cursor has an app icon, Viki the cloud, which also greets you in setup, so it can be told apart in Finder, Spotlight and Launchpad. Opening it again while it runs brings back setup, or during a session opens the task field when no task is running and hands-free is off.
- Takeover pauses only on `Esc`. Mouse movement, clicks, drags, scrolls and other key presses leave the task running. The listener must see one user input event before the first task.
- Open Voice Cursor clicks and types also where Accessibility cannot read the target or the focused field, instead of refusing. A password field in such an app is not recognized unless secure input is on.
- A spoken sentence is planned on only once it is complete.
- Changes on the screen no longer cancel a request that is under way. Keys are checked right before they are sent, as clicks were, so a dialog that opens between typing and Return does not get the Return.
- `Scripts/package.sh` and `Scripts/try.sh` prefer a valid `Open Voice Cursor Local Development`, `Apple Development`, or `Developer ID Application` certificate when available so macOS preserves permissions across rebuilds.

### Fixed

- The microphone keeps working when the audio input changes, such as AirPods connecting, a headset being plugged in or another default input being chosen. It used to go silent until Talk was turned off and on. Open Voice Cursor starts it again on the new input, trying for about five seconds. If it still cannot, voice stops with **Failed** and what was held is stopped, as when the connection is lost.
- Sound without words no longer erases a **Failed** or **Stopped** card. **Listening** covers it while the microphone hears something or the words are being transcribed, and the card comes back, with **Continue** where it had it, when no words came. Turning on hands-free no longer hides such a card. A **Done** card is not brought back.
- Open Voice Cursor can refer back to a checklist or form after switching apps. It waits for the new window to settle and keeps the conversation going when a command is refused or a wait ends early, if the reply finishes in time. When it needs fresh context, it can resend up to three earlier screenshots from the same task. Each context holds at most six images.
- A shortcut or text right after opening an app goes to that app in the same reply. It used to be refused because the screen had changed, although the change was the app opening, and cost another request. Clicks and other points planned before the app opened are dropped, and an app that was already in front gets no such exception.
- A page that finishes loading while Open Voice Cursor checks the result is looked at again instead of ending the task as **Not Verified**. A screen that keeps changing still ends that way, after three looks.
- With hands-free on, music or other sound that goes on without a pause no longer keeps a running task waiting. After eight seconds in one sentence the task goes on from a new picture. Words that come later still stop what is running.
- Typing into Electron apps such as Slack, VS Code or chat apps. Open Voice Cursor asks each app to expose its accessibility tree, so their focused field can be read.
- Sound without words, such as music, a cough or typing near the microphone, no longer pauses a task as speech that could not be understood. The task goes on from a new picture. Words that were heard and then lost still pause it.
- Typing into web-based apps that ignore that request, such as Spotify. When an app's focused field cannot be read, Open Voice Cursor asks that app once for its accessibility tree the way VoiceOver does (`AXEnhancedUserInterface`), then reads the field again. Apps that ship the Chromium Embedded Framework are asked at once. No app that reads fine is asked.

[Unreleased]: https://github.com/voice-cursor/open-voice-cursor/compare/v0.3.1...HEAD
[0.3.1]: https://github.com/voice-cursor/open-voice-cursor/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/voice-cursor/open-voice-cursor/compare/v0.2.1...v0.3.0
[0.2.1]: https://github.com/voice-cursor/open-voice-cursor/compare/v0.2.0...v0.2.1
[0.2.0]: https://github.com/voice-cursor/open-voice-cursor/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/voice-cursor/open-voice-cursor/releases/tag/v0.1.0
