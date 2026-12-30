# Setup, Permissions, and Troubleshooting

This guide covers the first task, voice and controls, settings, known limits, keeping macOS permissions across rebuilds, troubleshooting, and looking back at tasks. What is sent to OpenAI and what a task may do by itself is in [Privacy, cost and safety](privacy-and-safety.md).

## First task

You need your own OpenAI API key with billing and access to an image-capable model. The default is `gpt-6.1-terra`. The check of a key sends a synthetic image, and the connection opened ahead sends the app's instructions; both can incur charges before your first task.

**A session controls your Mac for real and does not ask before each step.** A step can send, delete or buy something. Start with a blank document, and hide private windows and notifications: screenshots of your displays are sent to OpenAI.

1. Open **Settings → Permissions** and choose **Allow** for **Screen Recording** and **Accessibility**. System Settings opens with a card over it: drag Open Voice Cursor from the card into the list. From macOS 27.3 on, the card says what to switch on instead. macOS may ask to quit and reopen Open Voice Cursor; it comes back by itself.
2. In the first step of the setup, choose a service, paste your key and press **Continue**. It checks the key and the model together. If a key stops working later, **Home** asks for a new one. **Settings → Models** has the same. If your shell exports `OPENAI_API_KEY`, **Home** and this page offer it: **Use This Key** checks and saves it in one step.
3. Open a blank TextEdit document, then come back to **Home**. The Dock icon brings the window back.
4. Type `Type hello in the document.` and press Return, or choose **Tap to start with voice** and say it. The window steps aside and Viki appears at the top right.

The stop button beside Viki ends the running task. With no task running it ends the session and stops screen capture. A session never starts by itself: after a changed key, model, thinking effort or permission you start it again.

### Building from source

The three commands are in the [README](../README.md#build-from-source). Building from source needs **macOS 14+** with **Swift 6.2+**. Install Xcode Command Line Tools with `xcode-select --install` if needed.

`CODESIGN_IDENTITY=-` uses ad-hoc signing so the build does not pick up an existing signing certificate from your keychain. The script builds, signs, verifies, and opens `dist/try/Open Voice Cursor.app` with `OPENAI_API_KEY` cleared from the launch environment. If Open Voice Cursor is already running, choose **Quit Open Voice Cursor** first. To keep permissions across rebuilds with a personal local certificate, see [Keeping permissions across rebuilds](#keeping-permissions-across-rebuilds).

## Voice and controls

**Voice.** With the microphone open you see Viki's face above a small pill that says **Listening** or names the task. What sounds like speech goes to your voice model, and a short pause in the middle of a sentence does not cut it.

**Typing.** With the microphone off you see a field with a small Viki in it. Click the field, type and press Return.

**Switching.** Click Viki, or press the shortcut in any app. From voice, this opens the field while the microphone stays open and the task is not stopped; what you say while you type is not taken for a request. Return or **Esc** closes the field and brings Viki back. From typing, it opens the microphone. The shortcut is **⌃ Space**, or **⌃⌥⌘ R** if macOS already uses **⌃ Space**, for example to switch keyboards. Without a session it starts one.

**Microphone.** In voice the microphone stays open, so you just talk; there is no key to hold. Right-click Viki to turn it off or on.

If the microphone or the connection for speech is lost, Viki says **Reconnecting…** and tries again up to five times. After that you can still type.

Your [voice model](#voice-models) turns speech into words. The services detect the language, so you can speak English, Chinese, Spanish or a mix; macOS listens for one language you choose. The names of open apps go along as hints where the model takes them, so app names are easier to get right. The interface is in English. Open Voice Cursor starts on the first part that is clear, while you are still speaking. What you say later can extend, correct or cancel the rest, but not undo what was already sent.

Drag Viki to move the panel to the left, the middle or the right. Right-click for the microphone, **Continue**, settings and **End Session**.

| To do this | Use this |
| --- | --- |
| Take over | Press **Esc**. The task pauses with what it has done. When you click, scroll or type yourself, the task drops what it had planned and goes on from a new picture; while you move the mouse, its clicks wait. While you type in Viki's field, **Esc** only closes the field. |
| Go on after taking over | **Continue**, in the menu of Viki or in the menu bar, or say so. Open Voice Cursor looks at the screen as it is now. |
| Add to or correct a task | Say it, or type it. The task is not stopped. While Viki's field has the keyboard it sends no clicks or keys, and then goes on from a new picture. An empty field closes after 10 seconds. |
| Stop a task | The stop button beside Viki, **Stop** in the menu bar, or **Esc** twice. The session stays. |
| Stop a task by voice or text | Say or type it in your own words. This takes a reply from the model. Use **Esc** or the stop button when it must not depend on that. |
| End the session | The stop button when no task runs, or **End Session** in the menu bar. |

An answer appears on the screen next to what it is about, or in a card under Viki. **Settings → Voice → Read answers aloud** also speaks it while the microphone is on; talk over it, or press **Esc**, to cut it short. The card shows the first lines; click it to read all of it on the task's page.

## Settings

Everything is in **Settings**, with a search. **Advanced → Edit as JSON** shows the same settings as the file `~/.config/open-voice-cursor/config.json`. Saving the file applies it, in the app or in your own editor. A setting left out has its default:

| Name | Values |
| --- | --- |
| `provider`, `services` | See [Model services](#model-services) |
| `model`, `effort` | See [Thinking effort](#thinking-effort) |
| `fast` | `true` asks OpenAI for the faster service tier for tasks, which costs more |
| `actionSpeed` | `fast`, `normal`, `slow`: the pause between two actions |
| `startIn` | `last`, `voice`, `typing`: what the shortcut opens |
| `readAloud` | `true` also speaks answers and questions while the microphone is on; off by default |
| `theme` | `system`, `dark`, `light` |
| `shortcuts.switchMode` | Such as `ctrl+space` or `cmd+shift+k`; empty turns it off |
| `instructions` | Your own standing words, sent with every request, at most 32,768 bytes |
| `recordSessions` | `true` keeps [recordings](#recordings) on this Mac |
| `checkForUpdates` | `false` stops the app from asking GitHub once a day for a newer version |

A file that cannot be read is left as it is, and **Settings** says what is wrong with it. The API key is never in this file.

## Model services

**Settings → Models** shows the model in use and the services it can come from:

- **Connect** a provider with its key. The key is checked with the provider, which costs nothing, and kept in the Keychain for that address only.
- **Ollama and LM Studio** show up by themselves once their server runs. Only their models that can see pictures are listed.
- **Add another provider** needs an address and, if the server asks for one, a key. How to talk to it is found out from its list of models; **Advanced** lets you say it yourself.
- **Change** picks the model. It is tried with a test picture first, and one that clicks in the wrong place is not taken. The model you had stays in use then.

In the settings file the same is `provider`, `model` and `services`:

| `provider` | Address | Protocol | Key |
| --- | --- | --- | --- |
| `openai` | `https://api.openai.com/v1`, fixed | Responses | `OPENAI_API_KEY` |
| `anthropic` | `https://api.anthropic.com/v1` | Messages | `ANTHROPIC_API_KEY` |
| `gemini` | `https://generativelanguage.googleapis.com/v1beta/openai` | Chat Completions | `GEMINI_API_KEY` |
| `openrouter` | `https://openrouter.ai/api/v1` | Chat Completions | `OPENROUTER_API_KEY` |
| `ollama` | `http://localhost:11434/v1` | Chat Completions | None |
| `lmstudio` | `http://localhost:1234/v1` | Chat Completions | None |

Your own servers stand under `services`, and the address of a known one other than OpenAI can be changed there:

```json
{
  "provider": "work",
  "model": "some-model",
  "services": {
    "work": { "name": "Work gateway", "baseURL": "https://llm.example.com/v1", "protocol": "chat", "needsKey": true }
  }
}
```

`protocol` is `chat` (the default), `responses` or `messages`. An address must start with `https://` unless it is on this Mac or in your own network.

OpenAI keeps the session on one open connection, and Anthropic keeps it for a few minutes. Every other service is sent the session again with each request.

### Claude

1. In **Settings → Models**, connect **Anthropic** with a key from the Claude Console.
2. Choose **Change** and pick a Claude model. It is tried with a test picture before it is used.
3. Pick a [voice model](#voice-models). Anthropic has none, and without one you type.

Each request carries only what is new: the session stays with Anthropic as a [message thread](https://platform.claude.com/docs/en/build-with-claude/message-threads), a beta feature. If a thread is lost or refused, Open Voice Cursor sends the whole session again and goes on.

Version 0.2.0 was tried with typed requests. Claude Opus 5.6 added a calendar event and changed it mid-task, wrote and saved a letter, and looked things up on the web. Sonnet 5.6 used Calculator, and Haiku 5.5 made a folder and moved a file into it. Each was one run, not a benchmark.

### Local models

1. Start **Ollama** or **LM Studio** with a model that can see pictures. It appears under **Settings → Models** by itself.
2. For another server, such as `mlx-vlm` or `llama.cpp`, choose **Add another provider** and enter its address, for example `http://127.0.0.1:8080/v1`.
3. Choose **Change** and pick the model. It is tried with a test picture before it is used.

- **Small models often fail the test picture.** A model has to find things on a screen, not only describe them. One that passes can still miss small targets on a real screen.
- **Local models need room.** On a Mac with 24 GB of memory Ollama gave a model 4,096 tokens, which is too little here. Start it with `OLLAMA_CONTEXT_LENGTH=16384` or more.
- **Thinking counts as part of the reply,** which may have 4,096 tokens. Open Voice Cursor asks for little thinking. A reply that ends before the first command is asked for once more without thinking. If that fails too, limit thinking in the server or load a model that thinks less.
- **Requests to this Mac do not go through a system proxy.**

#### Which local model

These ran in Ollama 0.40.26 on a Mac mini (M5 Pro, 24 GB of memory) in December 2026. If you want to try one, take `qwen3-vl:8b-instruct`:

| Model | Test picture |
| --- | --- |
| `qwen3-vl:8b-instruct` | Passes, about 3 seconds a reply |
| `qwen3-vl:8b`, `qwen3-vl:4b` | Miss. These thinking variants also took 34 to 63 seconds |
| `qwen3.5:latest`, `qwen3.5:9b-q4_K_M` | Miss most of the time |

Passing is not the same as finishing a task. With version 0.2.0 `qwen3-vl:8b-instruct` opened an app when asked. It did not finish a sum in Calculator, a new reminder, opening a website or typing into a document: it took 7 to 23 seconds a step and often repeated the same click. For anything beyond one simple step, use a cloud model.

## Coding agents

Turn on **Tools → Coding Agents** and use Codex, Claude Code or Orca as you always do. Then ask, for example:

- “What are my agents doing?”
- “Tell the Claude in the billing project to run the tests before it commits.”
- “Have Codex fix the login page in the web app project.”

**Agents** in the bar on the left shows the sessions themselves, with a tab for each agent:

| | Shows |
| --- | --- |
| **Open** | Sessions a program has open now |
| **Active** | Those that work or wait for you |
| **All** | The earlier ones as well, by day |

Click a session to read what was said last, send it a message, stop it, or bring up its app.

- A session of Codex that is not open keeps your message until its app opens it. Without the Codex app it goes on in Codex's background service.
- Claude Code takes no message for a session that is not open. **Copy Resume Command** gives you the command that opens it again in a terminal.
- A card at the top right tells you when an agent is done or needs you. With **Read answers aloud** on and the microphone open, it is also said. **Settings → General** has the choice between all sessions, those you gave a message or task to since the app was opened, and none.
- An approval that Codex waits for in its app or in an editor cannot be seen from outside, so there is no card for it. A card can come some seconds late, and work that begins and ends within 20 seconds can be missed.
- Orca has to be running. It passes messages to its chats, not to agents in its terminals. Agents it runs on other computers are not shown.

Claude Code needs version 2.1.145 or later (`claude update`). A new task goes to the Codex or Claude app if you have it. Otherwise it runs in Codex's background service or in a background session of Claude Code. Sessions in an app, and Claude Code in a terminal, can only be stopped in their own window.

## Voice models

The model that turns what you say into words is chosen apart from the one that does the tasks, in the second step of the setup or in **Settings → Voice**. If the key of your model can do both, the setup uses it for voice as well. A choice is tried before it is kept. No sound is sent for that.

| `voice.provider` | Model | Key |
| --- | --- | --- |
| `openai` | `gpt-live-transcribe` | The one from **Settings → Models**, `OPENAI_API_KEY` |
| `gemini` | `gemini-transcribe-live-1` | The one from **Settings → Models**, `GEMINI_API_KEY` |
| `deepgram` | `nova-3` | `DEEPGRAM_API_KEY` |
| `elevenlabs` | `scribe_v3_live` | `ELEVENLABS_API_KEY` |
| `mac` | macOS speech recognition, in the language of `voice.language`, such as `zh-CN` | None |
| `off` | None: you only type | None |

`mac` needs macOS 26 or later on a Mac that supports it, and may have to get the language from Apple first. `voice.model` names another streaming model of the same service.

**Skip** in the setup leaves the listening to macOS. Where macOS cannot do it, voice stays off: the voice button is gray, and the shortcut opens the field to type in.

With OpenAI as the voice service, OpenAI also reads answers aloud. Otherwise the voice of your Mac does.

## Known limits

- **macOS speech recognition hears one language.** Words of another come out wrong, and it is less accurate with names than a voice model.
- **An open microphone hears the room.** With music, a video or other people talking nearby, it can take their words for a request; turn the microphone off and type there.
- **A keychain prompt after each rebuild.** A build signed without an Apple team identity, as with `CODESIGN_IDENTITY=-`, counts as a new app to the keychain. Once you have saved a key, macOS asks for your login keychain password at the first launch after a rebuild, and Open Voice Cursor shows no window until you answer. **Always Allow** stops the prompt for that build.
- **Voice is a model of its own.** Your key needs access to it as well as to the task model. Typed tasks work without it.

## Thinking effort

**Settings → Models → Thinking** sets how much the model reasons during tasks. It changes one request field, `reasoning.effort` for OpenAI and `output_config.effort` for Claude, and offers only the values the chosen model takes ([OpenAI models](https://developers.openai.com/api/docs/models)):

| Model | Efforts |
| --- | --- |
| GPT-6.1 Terra (`gpt-6.1-terra`) | `none`, `low`, `medium`, `high`, `xhigh`, `max` |
| GPT-6.2 Sol (`gpt-6.2-sol`) | `low`, `medium`, `high`, `xhigh`, `max` |
| GPT-6.3 Astra (`gpt-6.3-astra`) | `low`, `medium`, `high`, `xhigh`, `max` |
| A model typed under **Other…** | `none`, `low` |
| Claude Opus 5.6, Sonnet 5.6 and Haiku 5.5 | `low`, `medium`, `high`, `xhigh`, `max` |
| Models of other services | All of them, and **Automatic**, which leaves the choice to the service |

`low` is the default. `none` skips reasoning and may make more mistakes on complex tasks; Sol and Astra reject it. Higher values are slower and more careful. Checks always send `low`, so a key that passes does not show that a typed model supports `none`.

Changing the model or the effort ends a running session. Another model starts at `low` and is checked by the next start.

## Keeping permissions across rebuilds

Quickstart passes `CODESIGN_IDENTITY=-` (ad-hoc signing) so local builds do not automatically sign with an existing `Apple Development` or `Developer ID Application` certificate in your keychain (such as a work or company certificate). Because ad-hoc signing changes the bundle’s code hash on every rebuild, macOS may ask for Privacy & Security permissions again after you rebuild.

If you want macOS to keep permissions across rebuilds without touching a company certificate, create a personal local self-signed Code Signing certificate and pass it explicitly:

1. Open **Keychain Access → Certificate Assistant → Create a Certificate…**.
2. Set **Name** to `Open Voice Cursor Local Development`.
3. Set **Identity Type** to **Self Signed Root** and **Certificate Type** to **Code Signing**.
4. Build and launch with:

```sh
CODESIGN_IDENTITY="Open Voice Cursor Local Development" Scripts/try.sh
```

- When switching from ad-hoc signing to a certificate for the first time, choose **Allow** again in **Settings → Permissions** and grant permissions once more. Subsequent rebuilds with that certificate keep them.
- Note: if you run `Scripts/try.sh` or `Scripts/package.sh` with `CODESIGN_IDENTITY` unset, packaging auto-detects the first valid **Open Voice Cursor Local Development**, **Apple Development**, or **Developer ID Application** certificate in your keychain before falling back to ad-hoc signing (`-`). Keep `CODESIGN_IDENTITY=-` (or your personal `Open Voice Cursor Local Development` name) when you do not want auto-detection.

## Troubleshooting permissions

Open **System Settings → Privacy & Security** and check the entry for the Open Voice Cursor bundle you built (for `Scripts/try.sh`, that is `dist/try/Open Voice Cursor.app`). If macOS asks for a restart, quit and reopen Open Voice Cursor, then check the permission again.

| Permission | Symptom | What to do |
| --- | --- | --- |
| **Screen Recording** *(Screen & System Audio Recording on some Macs)* | A session cannot start | Allow Open Voice Cursor to capture the display, then start again. If it is already enabled, quit and reopen Open Voice Cursor. |
| **Accessibility** | A session cannot start, or ends because Esc can no longer be watched | Enable Open Voice Cursor in **Accessibility**, then start again. |
| **Microphone** | The session opens for typing instead of voice | Allow Open Voice Cursor in **Microphone** and check the selected sound input. |

If a switch is on in System Settings but Open Voice Cursor still shows **Allow**, macOS remembers a build with another signature. Choose **Allow**: the first time after each launch, that clears what macOS remembers for this bundle ID and permission, also for other copies of the app, and you add the app again.

Turning Screen Recording or Accessibility off ends the session. Turning it on again does not start one.

## API key and Gatekeeper

When no key is saved, Open Voice Cursor asks your login shell once whether it exports `OPENAI_API_KEY`, and offers that key. It is used only after you choose **Use This Key**, and is then saved like a pasted one. `Scripts/try.sh` does not pass your shell’s key to the app. If you launch Open Voice Cursor another way and it inherits that variable, Open Voice Cursor uses it when no key is saved. **Forget** ends the session and removes the saved key from the Keychain. To remove an inherited key, quit and reopen the app without that variable.

A key is saved once it has passed a check with the chosen model, and is not checked again at each launch.

- **The check fails:** Verify OpenAI billing, access to the selected image-capable model (default `gpt-6.1-terra`), and the key. If your account does not have access to the default model, choose another one in **Settings → Model**.
- **macOS blocks a copied app:** Build from a checkout you trust on your own Mac instead of copying an unsigned or ad-hoc bundle from elsewhere. Keep Gatekeeper enabled.

## Tasks

The **Tasks** page lists what you asked for, with its result, app, number of requests, cost and time. Open one to see:

- **Commands:** a bar with the time spent thinking, which is the wait for the first command of each reply, and acting, which is the rest until its last command. Below it is each request with its tokens and cost, and every command as the model wrote it. **Sent** means that macOS took the input, not that it worked. At the right is the picture that went with the request, with the point of the command.
- **Prompts:** the message, the reply and the instructions of each request.

**Run Again** starts at once with the same words, on what is on the screen now. It does not repeat the old clicks.

The cost is an estimate from the tokens the service counted and its list prices of December 2026. Each request shows its own tokens and cost. The bill of your provider has the real amount:

- Voice, checks and the connection opened ahead are not included, nor are discounts, surcharges and taxes.
- A request that was cut off, for example by new words or Stop, can come back without a count. The amount then ends in a plus sign, such as **$0.018+**, and your provider may still bill it.
- Tokens stand in place of the cost when the price is not known: for local models, other services and models typed by hand.

Tasks and pictures are kept in memory and are gone when you quit. The last 500 tasks and 120 pictures are kept. **Copy Trace** copies one task as text, without pictures. It contains what you said and what was typed, so read it before you share it.

### Recordings

To keep tasks, turn on **Record sessions** in **Settings → Privacy**. It is off by default, stays on across restarts until you turn it off, and never uploads anything. While it is on, a small red dot marks Viki. Recorded tasks are listed again at the next launch. Turning it on in the middle of a task records the engine's events from there on, but lists only tasks begun afterwards.

- **Location and permissions:** Each recorded session creates a `0700` folder at `~/Library/Logs/Open Voice Cursor/recordings/<session>/` with `0600` files.
- **What is saved:** `meta.json` (build revision and model), `events.jsonl` (your words, the message of each request, commands with their arguments and results, answers and questions), one `task-….json` for each task, and the exact JPEG bytes sent with each request. Audio, API keys, request headers, and environment variables are never recorded.
- **Passwords:** Text typed into a password field is recorded like any other, and so is a password you speak or type to it. Do not enter or speak passwords while recording is on.
- **How to delete:** Choose **Show in Finder** next to **Recordings folder** and delete individual session folders or the entire `recordings` folder.

## Building with an AI coding agent

If you want a coding agent to build `dist/try/Open Voice Cursor.app` without launching it or touching keys or permissions, have it follow [AGENTS.md](../AGENTS.md#when-someone-asks-you-to-install), or paste this into an agent with access to the checked-out repository. Keep your API key out of chat.

```text
In this Open Voice Cursor checkout, check macOS and Swift first. Read
Scripts/try.sh and Scripts/package.sh. Stop if this is an old checkout,
Open Voice Cursor is running, or the output would replace an existing app.
Build only with:
  unset OPENAI_API_KEY OVC_LIVE_OPENAI
  CODESIGN_IDENTITY=- Scripts/package.sh --out "$PWD/dist/try"
Report the verified app path and explain how I can open it. Do not
launch anything, request or read keys, grant permissions, change
security settings, or start a session.
```
