# Setup, Permissions, and Troubleshooting

This guide covers the first task, using a local model, voice and controls, known limits, keeping macOS permissions across rebuilds, troubleshooting permission or model-check errors, and exporting single-task diagnostics. What is sent to your chosen provider and what a task may do by itself is in [Privacy, cost and safety](privacy-and-safety.md).

## First task

You need your own OpenAI API key with billing and access to an image-capable model, an Anthropic API key (see [Use Claude](#use-claude)), or an OpenAI-compatible local model server on this Mac (see [Use a local model](#use-a-local-model)). For OpenAI, the default is `gpt-6.1-terra`. Under **Connect a Model** in the setup window you can pick GPT-6.1 Terra, GPT-6.2 Sol or GPT-6.3 Astra, or choose **Other…** and type another model. Model checks and warm-up requests send synthetic images and can incur charges before your first task.

**Execute controls your Mac for real and does not ask before each step.** A step can send, delete or buy something. Start with a blank document, and hide private windows and notifications: each planning turn sends a screenshot of your main display to your chosen model provider.

1. Under **Allow Mac Access**, choose **Allow** for **Screen Recording** and **Accessibility**, before pasting your key. macOS may ask to quit and reopen Open Voice Cursor, which clears a pasted key that has not been checked yet.
2. Paste your key, choose **Check Model**, and wait for **Connected**.
3. Read the lines above **Start Now** and choose **Start Now**. The floating capsule then shows a keyboard, a microphone and an ✕ button, and says how to talk. The microphone stays closed until you do. Move the mouse or press a key once, so Open Voice Cursor knows it can notice you.
4. Bring a blank TextEdit document to the front on your main display and choose the keyboard button, **Type a task**, on the capsule.
5. Enter `Type hello in the document.` and press **Send**.

Choose **End Session**, the ✕ button on the capsule, to turn Execute off and stop screen capture, or **Quit Open Voice Cursor** to exit. Open Voice Cursor never starts Execute by itself: after a changed key, model, reasoning effort or permission, or an ended session, you start it again with **Start Now** on the capsule, which stays on screen, or in **Settings…**.

### Building from source

The three commands are in the [README](../README.md#build-from-source). Building from source needs **macOS 14+** with **Swift 5.10+**. It has been built and tested with Swift 6.3 and 6.4 (Xcode 26 and 27); older versions are untested. Install Xcode Command Line Tools with `xcode-select --install` if needed.

`CODESIGN_IDENTITY=-` uses ad-hoc signing so the build does not pick up an existing signing certificate from your keychain. The script builds, signs, verifies, and opens `dist/try/Open Voice Cursor.app` with `OPENAI_API_KEY` and `ANTHROPIC_API_KEY` cleared from the launch environment. Look for the cursor icon in the menu bar. If Open Voice Cursor is already running, choose **Quit Open Voice Cursor** first. To keep permissions across rebuilds with a personal local certificate, see [Keeping permissions across rebuilds](#keeping-permissions-across-rebuilds).

## Voice and controls

**To speak a task**, hold **Right Command**, speak, and let go. The microphone is open only while you hold the key, and letting go ends the sentence. The first time, macOS asks for microphone access: allow it, then hold the key again. A tap does nothing, and Right Command still works in shortcuts, which drop what you were saying.

For **hands-free**, press Right Command twice, or choose the microphone button in the capsule or **Talk** in the menu bar. The microphone then stays open, everything it hears streams to OpenAI, and OpenAI hears where each sentence ends, so a short pause in the middle of one does not cut it. Holding the key does nothing more. The same button or double press, or **Stop Talking** in the menu bar, turns it off. Every session starts with hands-free off.

The capsule shows **Listening** while you speak and **Transcribing** while your words are turned into text. Speech is streamed to OpenAI Realtime transcription, which detects the language, so you can speak or type in English, Chinese, Spanish or a mix. The languages and keyboards set up on your Mac and the names of open apps go with it as hints, so app names are easier to get right. The interface is in English. A running task stops its input as soon as you start speaking. Open Voice Cursor plans and acts only once your sentence is complete. When no words were heard, the task goes on by itself from a new picture.

If another app already uses Right Command, choose **Change** next to **Talk Key** in **Settings…** and press the key you want: the right Command, Option, Control or Shift, or the left Option or Control. It works at once and is remembered.

The task, the microphone and the session end separately:

| To do this | Use this |
| --- | --- |
| Take over | Press **Esc**. Input stops at once and the task pauses with what it has done. Clicking, dragging, scrolling, typing in another app and moving the mouse do not pause it. **Esc** also drops a sentence you are still saying. |
| Go on after taking over | **Continue**. Open Voice Cursor looks at the screen as it is now and does not repeat what it already sent. |
| Add to or correct a task | The keyboard button, now **Add to task**, pauses it while you type. Or hold **Right Command** and say it. |
| Stop a task by button | **Stop** in the menu bar. The task is over, the microphone and session stay. |
| Stop a task by voice or text | Say or type it in your own words. Input pauses as soon as you start speaking. Ending the task takes a reply from the model, which tells stopping the work from pressing a Cancel button. Use **Esc** or **Stop** when it must not depend on that. |
| Turn hands-free off | The microphone button, Right Command twice or **Stop Talking** in the menu bar. The microphone closes at once; a sentence you were saying is still carried out, except words begun in about the last half second, which OpenAI has not yet recognized as speech. It stays off until you turn it on again. |
| Turn Execute off | **End Session**. |
| Try faster replies | With GPT-6.1 Terra, set [**Effort**](setup.md#reasoning-effort) under **Connect a Model** in **Settings…** to `none`. It skips reasoning and may make more mistakes. |

Ask about what is on the screen, such as "Summarize this page", and the answer appears in a bubble next to what it is about, or under the capsule when it is about nothing on the screen. Long answers scroll, and right-click copies. Open Voice Cursor takes notes as it scrolls through a long page and answers from them. The bubble stays until you close it with the button that appears when you point at it, the next task begins or the session ends.

**Done** means that a picture taken after the last step, or the text field itself, showed the result. Otherwise the status under the capsule says **No Action**, **Not Verified**, **Question**, or **Failed** and why. Only **Done** goes away by itself, after 5 seconds. The final look only looks: it never sends input.

When a task ends, stops or asks you something, the bubble also says what it used, such as **About $0.018**. Click the amount to open [Task History](#task-history-and-diagnostics). Without a known price it shows tokens instead. **or more** means that a request was cut off and came back without a count.

## Known limits

- **Hands-free hears the room.** With music, a video or other people talking nearby, it can still take their words for an instruction; use the talk key there.
- **A keychain prompt after each rebuild.** A build signed without an Apple team identity, as with `CODESIGN_IDENTITY=-`, counts as a new app to the keychain. Once you have saved a key, macOS asks for your login keychain password at the first launch after a rebuild, and Open Voice Cursor shows no window until you answer. **Always Allow** stops the prompt for that build.
- **Voice needs more models.** The talk key uses `gpt-live-transcribe` and hands-free `gpt-transcribe`, which **Check Model** does not test. Your OpenAI key needs access to it as well as to the task model. Typed tasks work without it.

## Everyday controls

- **Start another task:** Choose **Type a Task** from the floating panel or the menu-bar cursor icon, or reopen Open Voice Cursor from Finder or Spotlight. During a session, reopening Open Voice Cursor jumps straight to the task field when no task is running and hands-free is off.
- **Close the input field without losing text:** Press **Esc** to close the task field while keeping your draft.
- **Settings and session lifecycle:** **Settings…** is in the menu-bar cursor menu. If a full menu bar hides the icon, right-click or Control-click the capsule for the same menu. Choose **End Session** on the capsule or in **Settings…** to stop screen capture. The capsule stays, with **Start Now** to begin again. **Stop** in the menu bar interrupts an active task while keeping the session open.
- **Pause, continue, stop:** See [Voice and controls](#voice-and-controls) for what each control ends and what it keeps.

## Use Claude

1. Open **Settings…**, expand **Connect a Model**, and select **Claude**.
2. Paste an Anthropic API key from the [Claude Console](https://platform.claude.com/settings/keys) and choose **Check Model**.
3. Choose **Start Now**.

Tasks run on Claude Sonnet 5.6, or on Claude Haiku 5.5 if you pick it under **Model**, and use the same commands as with OpenAI. Haiku has a lower price per token and can run with thinking off (**Effort** `none`). Voice always goes to OpenAI: if an OpenAI key is saved, or `OPENAI_API_KEY` is in the launch environment, you can talk as usual; otherwise Claude is typing only.

The Messages API has no WebSocket. Open Voice Cursor uses [message threads](https://platform.claude.com/docs/en/build-with-claude/message-threads) (beta) instead: Anthropic keeps the task's context for a few minutes, and each request sends only what is new. After six pictures, a correction in the middle of a reply, a change of effort or a longer pause, the next request sends the whole context again.

## Use a local model

**Experimental.** Typed instructions only; voice is off with a local model even if an OpenAI key is saved. Tested with `mlx-vlm` 0.8.5 serving `mlx-community/Qwen3-VL-4B-Instruct-4bit` on a 24 GB Apple M5, where it passes a 10-target click test in 22 s but fails tasks that need planning several steps. Also tried with LM Studio serving `qwen/qwen4-35b-a3b` and `qwen/qwen3.8-27b`, which hit about 23 and 27 of 32 targets on real screenshots.

Open Voice Cursor can talk to a local server on this Mac that speaks the OpenAI-compatible streaming Chat Completions API (`POST http://127.0.0.1:<port>/v1/chat/completions`), such as `mlx-vlm`, LM Studio, Ollama, or llama.cpp. Screenshots and instructions are sent directly to the local server you chose on this Mac; Open Voice Cursor never reads an OpenAI key or connects to OpenAI while **Local model** is selected. Because the local server is outside Open Voice Cursor, what that server logs or forwards is controlled by how you configure it.

1. Start an OpenAI-compatible Chat Completions server on `127.0.0.1` with a vision-capable model loaded, for example:

```sh
python -m mlx_vlm.server --model <model> --host 127.0.0.1 --port 8080
```

2. Open **Settings…**, expand **Connect a Model**, and select **Local model**.
3. Enter the server **port** (default `8080`) and the exact **model** name your server expects. No API key is needed or sent.
4. Choose **Check Model** (this sends up to six synthetic test images to your local server, each with a 300-second timeout, and finds whether the model clicks better in 0–1000 coordinates or in image pixels), then choose **Start Now**.

With **Local model**, tasks are typing-only, send only the current screenshot, run one command per turn, skip warm-up requests, and stop after 40 turns. The standard commands are `click`, `key`, `type`, `wait`, `done`, `finish`, `ask_user` and `cancel_current_task`.

Replies are capped at 1000 tokens, and servers count a model's thinking toward that. Open Voice Cursor asks for little thinking (`reasoning_effort: "low"`), and leaves the field out if the server refuses it. A reply that is cut off is asked for once more without thinking. If **Check Model** says the reply was cut off, the server or model ignores that request: limit thinking in the server, or load a model that thinks less. **Check Model** only tests clicks on a plain picture, so a model that passes can still miss small targets on a real screen.

### Inkling 2 Mini with Bionic

1. In Bionic, finish downloading [Inkling 2 Mini](https://lmstudio.ai/models/inkling-2-mini) and load it with vision enabled.
2. Under **Settings → Local Model API** in Bionic, start the server on this Mac only. Check its port. Open Voice Cursor sends no API token.
3. In Open Voice Cursor, choose **Settings… → Connect a Model → Local model → Use Inkling 2 Mini (Bionic)**. This fills in `thinkingmachines/inkling-2-mini` and port `1235`. Edit either field if Bionic shows a different identifier or port.
4. Choose **Check Model** to test synthetic images. Only choose **Start Now** when you are ready for real input. Type your task in the capsule.

With the local model ID `thinkingmachines/inkling-2-mini`, both **Check Model** and tasks use native Chat Completions tool calls. The server must support streamed function calls. Changing the port keeps this behavior. Other model names, including custom aliases and Inkling 2 Small, use the standard local command format.

Mini can also switch apps directly with `open_app` and show a result in the **Answer** bubble with `answer`. Open Voice Cursor waits for one complete call before acting. It rejects incomplete calls, multiple calls and calls mixed with prose. Each action still goes through the usual input checks.

### Local settings for scripts

For scripted runs, set these defaults before launch (**Check Model** is still needed after each launch):

```sh
defaults write io.github.withalignai.skysteer provider local
defaults write io.github.withalignai.skysteer localPort -int 8080
defaults write io.github.withalignai.skysteer localModel my-vision-model
```

## Reasoning effort

Set **Effort** under **Connect a Model** (with **OpenAI** or **Claude** selected) in **Settings…** to choose how much the model reasons during tasks. The setting changes one request field, `reasoning.effort` for OpenAI and `output_config.effort` for Claude (`none` turns Claude's thinking off with `thinking` instead), and the picker shows the values that field takes. It offers only the values the chosen model's [OpenAI model page](https://developers.openai.com/api/docs/models) lists:

| Model | Efforts |
| --- | --- |
| GPT-6.1 Terra (`gpt-6.1-terra`) | `none`, `low`, `medium`, `high`, `xhigh`, `max` |
| GPT-6.2 Sol (`gpt-6.2-sol`) | `low`, `medium`, `high`, `xhigh`, `max` |
| GPT-6.3 Astra (`gpt-6.3-astra`) | `low`, `medium`, `high`, `xhigh`, `max` |
| A model typed under **Other…** | `none`, `low` |
| Claude Sonnet 5.6 (`claude-sonnet-5-6`) | `low`, `medium`, `high`, `xhigh`, `max` |
| Claude Haiku 5.5 (`claude-haiku-5-5`) | `none`, `low`, `medium`, `high`, `xhigh`, `max` |

`low` is the default. `none` skips reasoning and may make more mistakes on complex tasks; Sol, Astra and Claude Sonnet reject it. Higher values are slower and more careful.

The model and effort you choose are remembered for the next launch; the key stays in the Keychain. For scripted runs, set them before launch; **Check Model** is still needed after each launch:

```sh
defaults write io.github.withalignai.skysteer model gpt-6.3-astra
defaults write io.github.withalignai.skysteer effort medium
```

For Claude, set `provider` to `anthropic` and `claudeModel` to one of the two Claude IDs above.

Only tasks use this setting. **Check Model** and warm-up requests always send `low`, so passing **Check Model** does not show that a typed model supports `none`. The service tier, screenshot quality, context, and every safety check stay the same.

Once **Check Model** passes, the step folds to the model and effort, such as `GPT-6.1 Terra · low`; open it to change them. Switching ends a running session, so choose **Start Now** again. If **Check Model** already passed for the same key and model, the result still counts. Changing the model, or switching to or from Claude, returns to `low`.

## Keeping permissions across rebuilds

Quickstart passes `CODESIGN_IDENTITY=-` (ad-hoc signing) so local builds do not automatically sign with an existing `Apple Development` or `Developer ID Application` certificate in your keychain (such as a work or company certificate). Because ad-hoc signing changes the bundle’s code hash on every rebuild, macOS may ask for Privacy & Security permissions again after you rebuild.

If you want macOS to keep permissions across rebuilds without touching a company certificate, create a personal local self-signed Code Signing certificate and pass it explicitly:

1. Open **Keychain Access → Certificate Assistant → Create a Certificate…**.
2. Set **Name** to `SkySteer Local Development`.
3. Set **Identity Type** to **Self Signed Root** and **Certificate Type** to **Code Signing**.
4. Build and launch with:

```sh
CODESIGN_IDENTITY="SkySteer Local Development" Scripts/try.sh
```

- When switching from ad-hoc signing to a certificate for the first time, remove the old Open Voice Cursor entry in **System Settings → Privacy & Security** and grant permissions once more. Subsequent rebuilds with that certificate keep them.
- Note: if you run `Scripts/try.sh` or `Scripts/package.sh` with `CODESIGN_IDENTITY` unset, packaging auto-detects the first valid **SkySteer Local Development**, **Apple Development**, or **Developer ID Application** certificate in your keychain before falling back to ad-hoc signing (`-`). Keep `CODESIGN_IDENTITY=-` (or your personal `SkySteer Local Development` name) when you do not want auto-detection.

## Troubleshooting permissions

Open **System Settings → Privacy & Security** and check the entry for the Open Voice Cursor bundle you built (for `Scripts/try.sh`, that is `dist/try/Open Voice Cursor.app`). If macOS asks for a restart, quit and reopen Open Voice Cursor, then check the permission again.

| Permission | Symptom | What to do |
| --- | --- | --- |
| **Screen Recording** *(Screen & System Audio Recording on some Macs)* | Execute cannot start | Allow Open Voice Cursor to capture the display, then retry **Start Now**. If it is already enabled, quit and reopen Open Voice Cursor. |
| **Accessibility** | Execute cannot start, or a task stops because Open Voice Cursor has not seen your mouse or keyboard | Enable Open Voice Cursor in **Accessibility**, then retry **Start Now**. After **Start Now**, move the mouse or press a key once before the first task. |
| **Microphone** | Holding the talk key or hands-free does nothing | Allow Open Voice Cursor in **Microphone**, check the selected sound input, or use **Type a Task**. |

Turning Screen Recording or Accessibility off ends Execute. Turning it on again does not start it: choose **Start Now**.

## Check Model and Gatekeeper

`Scripts/try.sh` ignores your shell’s `OPENAI_API_KEY` and `ANTHROPIC_API_KEY`. If you launch Open Voice Cursor another way and it inherits one of them, Open Voice Cursor can use it for that provider when its key field is empty. **Forget Key** ends the session, clears the pasted key and removes it from the Keychain, where Open Voice Cursor saves a key once it passes **Check Model**. To remove an inherited key, quit and reopen the app without that variable.

- **Check Model fails:** For OpenAI, verify billing, access to the selected image-capable model (default `gpt-6.1-terra`), and the key pasted in the app; if your account does not have access to the default model, open **Connect a Model** in **Settings…** and enter another image-capable OpenAI model. For Claude, check the key and the credit balance in the Claude Console. For a local model, make sure the server is running on `127.0.0.1` at the configured port with the named vision model loaded.
- **macOS blocks a copied app:** Build from a checkout you trust on your own Mac instead of copying an unsigned or ad-hoc bundle from elsewhere. Keep Gatekeeper enabled.

## Task History and diagnostics

Click the amount in the bubble at the end of a task, or right-click the capsule or use the menu-bar cursor icon and choose **Task History…**, to inspect recent tasks. After **Continue** or an answer to a question, the rest of the task has a row and an amount of its own. Each row shows when a task began, how it ended and what it cost. Open a row to see why it ended early, how many actions it took, how long and how many tokens; **Show Steps** adds the timings and the step timeline. Tasks from older versions may still show previews and approvals.

For the OpenAI and Claude models offered in **Connect a Model**, the row estimates what the task cost, from list prices of December 2026 for the service tier the provider says it used. Models typed under **Other…**, local models and tasks from older versions show tokens only. The provider's own billing page has the real amount:

- Voice transcription, warm-ups and **Check Model** are separate requests and are not in the numbers.
- A request that was cut off, for example by new words or Stop, comes back without a count. The row then shows a plus sign, such as **$0.018+**, and **Show Steps** says how many there were. The provider may still bill them.
- Discounts, regional surcharges and taxes are not included.

To report a slow or failed task, choose **Export This Task…** and attach the exported file yourself. The export contains that single task only.

Local trace logs live in `~/Library/Logs/SkySteer/` and are never uploaded. They record timings, action names, counts, fixed reason codes, which offered model ran the task, and the packaged build revision only — never API keys, screenshots, audio, transcripts, or task text. A model name you typed yourself is logged as `other`, and a local model is not named.

### Session recordings for review

To review what a task saw and did, turn on **Record Sessions for Review** in the menu bar. It is off by default, stays on across restarts once you turn it on, until you turn it off, and never uploads anything. While it is on, a small red dot marks the cloud icon on the capsule during a session. Turning it on affects only subsequent sessions or tasks; turning it off lets events already queued finish writing and records nothing new after that.

- **Location and permissions:** Each recorded session creates a `0700` folder at `~/Library/Logs/SkySteer/recordings/<session>/` with `0600` files.
- **Inkling 2 Mini** recordings store each accepted function call as a command line. They omit the streamed argument fragments and reasoning.
- **What is saved:** `meta.json` (build revision, model, and matching trace filename), `events.jsonl` (typed or final spoken instructions, mid-task additions, requests, raw `model_reply` entries with every received line in `lines`/`text` (a local reply that was cut off is left out), `processed_lines`, `stream_complete`, and optional `cancelled`/`failure`, `line_rejected` entries, commands with full arguments and outcomes, notes, answers, `ask_user` questions and replies, and task outcomes), and the exact JPEG bytes uploaded on each request (plus any full-resolution `inspect` crop). Earlier screenshots that a request sends again are files already saved with the request that first sent them. Audio, API keys, request headers, and environment variables are never recorded.
- **Passwords:** Even when typing into a password field is refused, the attempted text stays in `command.args.text` and `model_reply`, and any password you speak or type yourself stays in the recorded instruction text. Do not enter or speak passwords while recording is on.
- **Disk space:** Roughly 170 KB per model request (one JPEG per request), plus a small JSONL log.
- **How to delete:** Choose **Show Recordings in Finder** from the menu bar and delete individual session folders or the entire `recordings` folder.

## Building with an AI coding agent

If you want a coding agent to build `dist/try/Open Voice Cursor.app` without launching it or touching keys or permissions, have it follow [AGENTS.md](../AGENTS.md#when-someone-asks-you-to-install), or paste this into an agent with access to the checked-out repository. Keep your API key out of chat.

```text
In this Open Voice Cursor checkout, check macOS and Swift first. Read
Scripts/try.sh and Scripts/package.sh. Stop if this is an old checkout,
Open Voice Cursor is running, or the output would replace an existing app.
Build only with:
  unset OPENAI_API_KEY SKYSTEER_LIVE_OPENAI
  CODESIGN_IDENTITY=- Scripts/package.sh --skip-cli --out "$PWD/dist/try"
Report the verified app path and explain how I can open it. Do not
launch anything, request or read keys, grant permissions, change
security settings, or start Execute.
```
