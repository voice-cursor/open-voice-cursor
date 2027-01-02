# Architecture

Open Voice Cursor is one native macOS app in Swift. It uses Apple frameworks and the Swift standard library, with no third-party packages, no backend and no helper process of its own. With Coding Agents on it runs the user's `codex` and `claude`.

## Modules

```mermaid
flowchart TD
    App["OpenVoiceCursorApp<br/>windows, settings, tasks"] --> Engine["LiveEngine<br/>one live session"]
    App --> Mac["MacDesktop<br/>permissions"]
    App --> Providers["Providers<br/>model and voice services"]
    Engine --> Logic["LiveExecution<br/>pure logic"]
    Engine --> Providers
    App --> Agents
    Engine --> Agents["CodingAgents<br/>Codex and Claude Code sessions"]
```

| Module | What it does | What it must not do |
| --- | --- | --- |
| `OpenVoiceCursorApp` | The window, Viki, settings, keys, the list of tasks, and the start and end of a session | Send input or talk to a model during a task |
| `LiveEngine` | Runs a session: screen, model connection, input, speech, drawings. `EngineSession` is the way in | Know about the app's windows or settings file |
| `LiveExecution` | What a session decides without the operating system: commands, words heard, tasks, recovery | Import AppKit or use the network |
| `CodingAgents` | Lists, reads, writes, starts and stops Codex and Claude Code sessions. `AgentDesk` is the way in for a live session, `CodingAgents.open` for the list in the app | Use the screen or input, answer an approval, delete a conversation |
| `Providers` | Model and voice services: addresses, protocols, keys in requests, checks | Know what a task is |
| `MacDesktop` | macOS permissions, and whether macOS still lets the app see the user's input | Send input |

Dependencies point one way, and `Package.swift` enforces them.

## Where things are

```text
Sources/
  OpenVoiceCursorApp/
    App/         Launch, menus, the shortcut, AppModel (the state every view reads)
    Session/     EngineRun joins the app to LiveEngine; events, task log, recordings
    Services/    The model and voice services the user has connected
    Storage/     Settings file, Keychain, task history
    System/      Permissions and the Backend protocol, which tests replace
    Viki/        The panel at the top right
    Workbench/   The window: Home, Tasks, Tools, Settings, Setup
  LiveEngine/
    Session/     EngineSession, the loop (EngineDesktop), requests as you speak (EnginePlans)
    Model/       The prompt (EngineInstructions), requests, connections
    Screen/      Pictures of the displays, windows, installed apps
    Input/       Pointer, keys, text, drags
    Speech/      Microphone to words, answers read aloud
    Overlay/     What the model draws on the screen
    Browser/     The VoiceCursor Chrome extension: when a page has loaded
  LiveExecution/ Commands/, Speech/, Tasks/, Transport/
  CodingAgents/  The desk and its rules; Codex/, Claude/, System/ (programs and connections)
  Providers/     Models/, Check/, Speech/, Transport/
  MacDesktop/
Tests/           One test target for each module
Benchmarks/      Real tasks on a real desktop, run by hand
```

## How a task runs

```mermaid
flowchart LR
    Mic["Microphone"] --> Words["Voice service"]
    Words -->|words so far| Plans["EnginePlans"]
    Typed["Typed request"] --> Plans
    Screen["Newest picture"] --> Plans
    Plans -->|request| Model["Model"]
    Model -->|one command a line| Queue["EngineSubmission"]
    Queue --> Input["Mouse and keyboard"]
    Input -->|what was sent| Plans
```

1. **Words arrive while the user speaks.** `EngineEar` streams speech to the voice service. `DesktopHearing` keeps track of which words have stopped changing.
2. **The model is asked early.** `EnginePlans` sends the words so far with the newest picture. It does not judge what the words mean; the prompt leaves that to the model.
3. **Commands run as they stream.** A reply is a list of JSON arrays, one on each line. `DesktopLines` hands over each line once it is whole, `DesktopStep` decodes it, and `EngineSubmission` carries it out while the rest is still being written.
4. **The result goes back.** The next request carries a new picture and a list of what was sent. The picture is taken a second after the reply's last input. When Chrome is in front and the VoiceCursor Chrome extension is connected, `PageSettle` takes it once the page that input started has loaded, or after 0.4 seconds when none started. *Sent* means that macOS took the input, not that it worked.
5. **The model ends the task** with `done`, `answer`, `ask`, `cancel` or `unfinished`. After `unfinished` it is sent back up to twice to try another way, thinking one step harder. Then the user is told what is missing.

## Design decisions

- **The model decides, the host carries out.** The host has no word lists, no rules for single apps, and no check of a target before a click. [What this means for safety](privacy-and-safety.md#safety-and-limits)
- **The user comes first.** `Esc` pauses the task, and twice within a second stops it. A click, scroll or key of the user drops what was planned, and the task goes on from a new picture once their hands have been still for 0.7 seconds. That holds for a reply still on its way too: each reply carries the time its picture was read, and no input of it goes out when the user acted after that time.
- **Old replies cannot act.** Each turn has its own token. Stopping, pausing or ending the session replaces it, which voids late callbacks and releases every held key and button.
- **Errors are news for the model.** A refused input or an unreadable reply is reported in the next request. Only a missing permission, a refusal by the service or a connection that stays lost stops a task.
- **One connection with OpenAI.** The session stays on one WebSocket, and each request sends only what is new. `EngineReadyLine` opens it ahead with the fixed instructions. Other services get the session again with each request (`EngineServiceLink`).

## Coding agents

With **Tools → Coding Agents** on, the model has four more commands: `agents`, `agentSend`, `agentStart` and `agentStop`. Their results come back as text in the next message.

| Session | Found through | Read through | Message sent through |
| --- | --- | --- | --- |
| Codex in a terminal | Codex's background service | the same | `turn/start`, or `turn/steer` while it works |
| Codex in an app or an editor | the lock its program holds on the session | a short-lived `codex app-server` | `codex queue` |
| Claude Code, anywhere | `claude agents --json` | its record in `~/.claude/projects` | SendMessage of `claude mcp serve` |
| Codex, not open | `thread/list` of a short-lived `codex app-server` | the same | `codex queue`, or `turn/start` without the Codex app |
| Claude Code, not open | the records in `~/.claude/projects` | the record | not possible |
| An agent in Orca | `orca agent list`, only while Orca runs | `orca agent read` | `orca agent send`, for chats only |

The Agents page uses the same module through `AgentShelf`, without a model: `AgentBoard` keeps the lists for it. It looks for open sessions every 5 seconds and for earlier ones every minute, and only while its window is visible.

`AgentReminders` looks as well while the tool is on, every 10 seconds when an agent works and every 20 otherwise. `AgentChanges` compares two looks: work that ended, and a session that began to wait for the user. The cards are `Viki/AgentToasts.swift`. The last five go along with the next request as one line each, so that the model knows what the user has just seen.

- A session is looked up again for everything done with it. A ref that fits two sessions reaches none.
- A session that waits for an approval, or whose state is unknown, gets no message: it could be taken as the answer. An approval in a Codex app or editor cannot be seen from outside.
- For Claude Code, *arrived* means that the message is in the session's own record. For Codex it means that a turn began with it.
- The locks and Claude Code's session files are not public interfaces and can change with a new version. What cannot be read is reported to the model as unreadable, not as empty.

## Common changes

| To change | Start in |
| --- | --- |
| What the model is told | `LiveEngine/Model/EngineInstructions.swift`. Measure it with [Benchmarks](../Benchmarks/README.md) |
| A command the model can send | `LiveExecution/Commands/DesktopStep.swift`, then `LiveEngine/Session/EngineSubmission.swift` and the prompt |
| A coding agent | `CodingAgents/AgentSession.swift` and a folder beside `Codex/`, `Claude/` and `Orca/` |
| A model service | `Providers/Models/ModelService.swift` |
| A model's price | `Providers/Models/ModelPrice.swift` |
| A voice service | `Providers/Speech/VoiceService.swift` and `VoiceDialects.swift` |
| A setting | `OpenVoiceCursorApp/Storage/Preferences.swift` and `Workbench/Settings/Setting.swift` |

## Tests

`swift test` runs offline. The app reaches the system only through the `Backend` and `LiveRun` protocols, and services only through `HTTPTransport`, `VoiceWire`, `TranscriptionSocket` and `AgentDesk`, so tests put fakes there. The parts of `LiveEngine` that capture the screen and send input have no unit tests; `Benchmarks/` exercises them on a real desktop.

See [CONTRIBUTING.md](../CONTRIBUTING.md) for commands and rules.
