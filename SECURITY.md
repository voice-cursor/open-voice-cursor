# Security Policy

Open Voice Cursor captures your displays and, once you start a session, sends real mouse and keyboard input on macOS. Treat it with the same care as any privileged automation tool.

## Reporting a Vulnerability

**Do not publish vulnerability details in a public issue.**

- If GitHub Private Vulnerability Reporting is enabled on this repository, open a private security advisory under the **Security** tab.
- Otherwise, use a private contact listed on the organization or maintainer profile.
- If no private contact is listed, open a public issue asking only for a private contact channel and do not include exploit details, logs, or reproduction steps.

Once you have a private channel, share reproduction steps, the commit SHA, your macOS version, and the expected impact. Never send API keys, private screenshots, or real user logs.

## Release Status

Open Voice Cursor is pre-release. Each [GitHub Release](https://github.com/voice-cursor/open-voice-cursor/releases) has a disk image signed with a Developer ID and notarized by Apple, with its SHA-256 in the release notes. You can also build from source on `main`.

## Threat Model and Known Limits

Open Voice Cursor does what the model asks. It does not check an action before sending it, and it is not a sandbox. What protects you is seeing what it does, stopping it, and not giving it a session where a mistake would be serious.

### macOS Permissions

- **Screen Recording**: captures the display the pointer is on during a session, including notifications and background windows but not the windows of Open Voice Cursor. With several displays, small pictures of the others are taken too. While a task runs, these pictures are sent to `api.openai.com`, whatever app is visible. Earlier pictures of the session can be sent again when the connection starts over or the model asks for one.
- **Accessibility**: used to send input, to notice yours, and to read the kind of element that has the keyboard and the text you have selected. Both are sent with a task. Revoking it ends the session; you can do so anytime in **System Settings → Privacy & Security → Accessibility**.
- **Your own input** (also Accessibility, no Input Monitoring): `Esc` pauses the task. A click, a scroll or a key of yours drops the rest of the model's reply, and the task goes on from a new picture. While you move the pointer, clicks and drags wait. `Tab` skips the wait of a step that was announced.
- **Microphone**: optional; open only in voice, sending speech to the voice service you choose for transcription, or to none with macOS speech recognition, with the languages of this Mac and the names of open apps as hints. Only what sounds like speech is sent. A session started by typing keeps the microphone closed.

### Prompt Injection and Untrusted Screen Content

- Vision models cannot reliably separate user instructions from text shown inside web pages, emails, documents, or chat messages. The model is told that only your words count, but nothing local enforces it.
- **No app, field or shortcut is blocked.** That includes password managers, password fields, Keychain Access, script editors, terminals, and the log out and lock screen shortcuts. Commands typed in a terminal run with your account's rights.
- **Nothing checks a target before a click.** The screen can change between the picture and the click, so a click can land on something that was not there.
- **There is no approval step.** The model is asked to announce steps that cannot be undone, such as sending or deleting, and to wait a moment so you can stop it. That is an instruction to the model, not a guarantee.
- **It acts before your sentence is complete.** Later words can change what comes next, but not undo what was already sent.
- Stopping a task by voice or text depends on transcription and on the model's understanding. Use `Esc` or the stop button when it must not depend on either.

### Credentials and Data Boundaries

- A pasted API key that passes its check is saved in your login Keychain as a generic password, readable only while the Mac is unlocked and never synced to other devices, and is used again at the next launch without another check. A key that fails the check is not saved. If no key is pasted, Open Voice Cursor falls back to `OPENAI_API_KEY` from its launch environment (`Scripts/try.sh` explicitly unsets it); that key is never saved. Changing the key, model or thinking effort ends the session. Changing the model keeps the key. **Forget** removes the saved key from the Keychain and ends the session, but a key from the launch environment stays available until you quit. Open Voice Cursor writes keys nowhere else and does not claim to erase them securely from memory.
- Open Voice Cursor has no remote telemetry. The **Tasks** page keeps words, prompts, commands and pictures in memory until you quit.
- Settings are in `~/.config/open-voice-cursor/config.json` (`0600`), with your custom instructions and never with a key. Any program running as you can change them, also the model and the instructions, and a running session follows.
- **Record sessions** in **Settings → Privacy & Data** is off by default. Once turned on it stays on, also after a restart, until you turn it off, and a small red dot marks Viki while a session is open. Recordings are never uploaded. They are written under `~/Library/Logs/Open Voice Cursor/recordings/<session>/` (`0700` directories, `0600` files) and contain your words, the exact JPEG screenshots sent with each request, the messages and replies, commands with arguments and results, answers and questions — never audio, API keys, request headers, or environment variables. Text typed into a password field is recorded like any other, and so is a password you speak or type to it — do not type or speak passwords while recording is on. Delete recordings at any time by removing session folders or all of `~/Library/Logs/Open Voice Cursor/recordings/`.
- Requests sent to `api.openai.com` (synthetic model checks, connection warm-up, task turns, and Talk) are governed by OpenAI's data policies.
- With an Anthropic model the session, pictures included, stays on Anthropic's servers between requests as a message thread, for a few minutes and at most an hour.
