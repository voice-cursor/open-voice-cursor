# Privacy, cost and safety

What Open Voice Cursor sends to OpenAI, what it keeps on your Mac, what you pay for, and what it will and will not do by itself. The [security policy](../SECURITY.md) has the threat model and how to report a vulnerability.

## Cost and privacy

- **Direct to OpenAI.** Open Voice Cursor has no backend, account, or remote telemetry. Unless you choose another service, requests go straight to `api.openai.com`. HTTP redirects are refused, and you pay the service for what you use.
- **Another model service.** If you choose one in **Settings → Models**, what this page says about pictures, words and tasks going to OpenAI holds for that service instead, under its own terms. A key is only ever sent to the address it was saved for. An address outside your own network must use `https://`.
- **Screen and text.** While a session is open, Open Voice Cursor captures the display the pointer is on, without its own windows. Each planning turn sends OpenAI a picture of it, small pictures of your other displays, your words so far, the text you have selected, the kind of element that has the keyboard, what was done so far and the model's notes, with `store` set to false. The model can also ask for part of the screen enlarged, for the names of open apps and for an earlier picture. When a request has to start the context over, earlier pictures and replies of the session are sent again.
- **Checks and warm-ups.** A new key or model is checked with a synthetic image, not your screen. While a checked key is saved and no session runs, the app keeps one connection to OpenAI open, so that the first request need not wait for it. Only the app's fixed instructions go over it: no picture, no words of yours. It is opened again about every 30 minutes and when a session ends. These can incur charges before your first task.
- **Service tier.** Tasks ask OpenAI for `service_tier: "fast"`, which affects what you pay. **Settings → Models → Fast replies** turns this off for tasks and the connection opened ahead; checks always ask for it. If OpenAI refuses the tier for a model, Open Voice Cursor sends its requests without it.
- **Custom instructions.** What you write in **Settings → General → Your instructions** goes with every request. It is kept in `~/.config/open-voice-cursor/config.json`, which only your account can read.
- **Audio.** The microphone opens when you start with voice or switch to voice. In voice it stays open until you turn it off or the session ends; a session started by typing keeps it closed. What sounds like speech, with the half second before it, then goes to the voice service you choose, which bills it separately: OpenAI, Google Gemini, Deepgram or ElevenLabs. Your words are transcribed as you speak and reach the model before the sentence is complete. Where the service takes them, the languages set up on your Mac and the names of up to 40 open apps go along as hints. With macOS speech recognition your voice stays on your Mac. Answers read aloud go to OpenAI only when OpenAI is the voice service; otherwise the Mac speaks them itself. Turning voice off closes the microphone at once; a sentence you were saying is still transcribed and carried out, then the connection closes. Open Voice Cursor never writes these to a file. Typed tasks need no microphone permission.
- **Spoken answers.** With **Read answers aloud** on, which is off by default, the text of each answer or question, up to 2,000 characters, goes to OpenAI’s speech service, which is billed separately.
- **API key.** With no key saved, the app runs your login shell once to see whether it exports `OPENAI_API_KEY`. Nothing is done with that key until you choose **Use This Key**. A pasted key that passes its check is saved in your Keychain, on this Mac only, and used again at the next launch. **Disconnect** removes it. It is never written anywhere else, also not to the settings file. Changing the key, model or thinking effort ends the session. [How launch keys work](setup.md#api-key-and-gatekeeper)
- **Tasks.** The **Tasks** page keeps your words, the prompts, the commands and the pictures of this run in memory. Nothing of it is written to a file unless recording is on, and it is gone when you quit.
- **Recordings.** **Record sessions** is off until you turn it on, and then stays on, also after a restart, until you turn it off. While it is on, Open Voice Cursor saves your words, the screenshots it sent to OpenAI, model replies, commands and answers on your Mac. Recordings are never uploaded and never contain audio or keys. [What is saved and how to delete it](setup.md#recordings)

## Safety and limits

Open Voice Cursor can edit files, send messages and delete things, and does not ask first. It acts on your words while you are still speaking. Pausing cannot undo an action already sent to macOS. Stay nearby.

- **Nothing is blocked.** It can use any app, type into password fields and run terminal commands with your account's rights.
- **Nothing is checked before a click.** If a warning appears where a button was, the click can land on the warning. The model sees that only in its next picture, about a second later.
- **Steps that cannot be undone** are announced on screen for a moment first when the model follows its instructions. Press **Esc** to stop there. It is not a guarantee.
- **You are in charge.** **Esc** pauses the task. When you click, scroll or type, it drops what it had planned and looks again.
- **No limit on requests.** A task keeps sending paid requests until it ends or you stop it.

Misleading instructions on screen or a misheard word can lead to mistakes. [Read the security policy](../SECURITY.md).
