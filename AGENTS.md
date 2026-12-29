# Working on Open Voice Cursor

## When someone asks you to install

Work from the checkout they provided. Do not switch branches or overwrite an existing app. Confirm that the checkout contains the current app before packaging. If another Open Voice Cursor is running, stop and tell the user.

Run these from the repository root on macOS 14 or later with Swift 6.2 or newer.

```sh
sw_vers -productVersion
swift --version
unset OPENAI_API_KEY OVC_LIVE_OPENAI
CODESIGN_IDENTITY=- Scripts/package.sh --out "$PWD/dist/try"
```

Packaging replaces the bundle in that directory, checks its plist, and verifies its signature. Without `CODESIGN_IDENTITY=-`, `Scripts/package.sh` auto-detects a valid `Open Voice Cursor Local Development`, `Apple Development`, or `Developer ID Application` certificate when available and falls back to ad-hoc signing (`-`). Report the full path to `dist/try/Open Voice Cursor.app`. Leave launch, key entry, and macOS permissions to the person at the Mac. The [first task](docs/setup.md#first-task) controls the Mac for real. `Scripts/try.sh` launches the app and is for a person at the keyboard.

## When changing code

Open Voice Cursor is a single native macOS app: `LiveEngine`, a model service of the user’s choice for tasks, and a voice model for speech. [docs/architecture.md](docs/architecture.md) has the modules, the folders and where to start for common changes. Keep to its dependency directions.

- `Sources/OpenVoiceCursorApp` owns the window, Viki, the shortcut and menus, the settings file, the start and end of a session, and the list of tasks.
- `Sources/LiveEngine` runs a session: the picture of the screen, the model's connection and prompt, real input, the user's own input, and speech. `EngineSession` is its entry for the app. The prompt is `Model/EngineInstructions.swift`; look at the assembled request and the streamed output when you change model behavior.
- `Sources/LiveExecution` holds the pure logic of a session: commands, words heard, tasks, recovery. No AppKit, no network.
- `Sources/CodingAgents` finds, reads and writes the open Codex and Claude Code sessions of this Mac and of the computers the user added for `ssh`. It never answers an approval and never deletes a conversation. `LiveAgentsTests` talks to a real session and runs only with the ref of one opened for it.
- `Sources/Providers` holds the model and voice services, their protocols, and the check of a model.
- `Sources/MacDesktop` handles macOS permissions and notices when macOS stops showing the app the user's input. It uses an event tap that passes every event on unchanged, so it needs Accessibility, not Input Monitoring.
- `Benchmarks` gives real tasks to Open Voice Cursor and other agents on a real Mac. It takes over the desktop and uses the model provider, so run it only when the person at the Mac asked for it. `Benchmarks/test_checks.py` is offline.
- `Tests` has one target for each module. Use a focused test first, then run the offline gates below. Packaging checks the bundle, not the UI.

```sh
unset OPENAI_API_KEY OVC_LIVE_OPENAI
swift build
swift test
CODESIGN_IDENTITY=- Scripts/package.sh
```

Keep unit tests offline. Use fake screens, models, and input sinks. Do not capture a real desktop, submit provider requests, or inject events as part of the build or test suite.

Real input starts only after the user's own press: the voice button, Send on Home, Run Again on a task, or the shortcut. Within a session the engine does what the model asks: it starts on words that are clear while the user is still speaking, checks no target before a click, and blocks no app, field or shortcut. Do not add such checks, word lists or app special cases; the model decides what words mean. `Esc` pauses the task. The user's own click, scroll or key drops the rest of the reply, and the task goes on from a new picture. Stop, `Esc` and the end of a session must invalidate pending input, including late callbacks, and release every held key and button. Keep keys and audio out of every file, and keep user paths out of traces, test fixtures, and recording `meta.json`. Task content (screenshots, transcripts, replies, commands, answers and notes) may be kept in memory for the Tasks page, and may only be written to the opt-in, off-by-default local session recording. The settings file never holds the key.

Use English throughout, except test inputs that need another language. Follow [CONTRIBUTING.md](CONTRIBUTING.md) and [SECURITY.md](SECURITY.md), and write focused Conventional Commits such as `docs(docs): explain the permissions` or `chore(scripts): verify the app bundle`. Keep dependencies limited to Apple frameworks and the Swift standard library. Everything in the repository is licensed under [MIT](LICENSE).
