---
name: osworld-macos-image
description: Build and check a macOS virtual machine image for running OSWorld-style desktop tasks with Open Voice Cursor. Use before a first evaluation run, after changing the image, or when tasks fail in setup rather than in the agent.
---

# Build the macOS test image

Each task runs in a fresh clone of one prepared image, so everything a task needs has to be in the image already, and nothing in the image may get in the way of the first minute of a task. Most invalid runs we had came from the image, not from the agent.

## What the image needs

1. **macOS guest on Apple Silicon.** We used [Tart](https://tart.run). macOS lets a host run two macOS guests at a time, so plan for two lanes at most, and count any other VM on the host.
2. **The task apps**, each with a launcher the task setup can call by name. Check every app your task list opens; a missing launcher looks like an agent failure.
3. **Open Voice Cursor**, signed with one identity for every build you will swap in, so that the macOS permissions survive a swap. Grant Screen Recording and Accessibility in the image. Turn on session recording: it is how a harness knows that a request ended.
4. **A test account for every app that wants one**, with placeholder data only. No personal sign-ins in the image.
5. **Test websites**, if the tasks use them, served from the host (we used Docker) and reachable by a host name that the guest can resolve.

## Traps we hit

| Symptom | Cause | Fix |
| --- | --- | --- |
| Every task starts with a macOS prompt about bypassing the private window picker | No screen capture session was ever started in the image; the toggle alone is not enough | Run one real session in the image before sealing it |
| LibreOffice hangs at "Load document" on the first spreadsheet | LibreOffice deadlocks when an `.xlsx` is its first document and its recent list is empty | Open any document once in the image so the recent list is not empty |
| Tasks that open `file:///home/user/...` fail | The guest has no `/home/user` | Create the path and check that it survives a reboot (`/etc/auto_master` can hide `/home`) |
| Terminal tasks fail to download | Terminal does not see the network proxy | Put the proxy in the shell's system profile (`/etc/zshenv`) |
| Plain `http://` test sites show `ERR_BLOCKED_BY_CLIENT` in Chrome | Chrome's HTTPS-First mode | Turn HTTPS-First off in the image |
| The app starts without a key after a boot | Open Voice Cursor is a login item in the image | Quit it before launching it with the run's environment |
| A second Word document never opens | Word's subscription window | Leave such tasks out, or sign the image in with a test subscription |
| A VM fails to start | Listing VMs while one starts | Wait a few seconds after a start before listing |
| A task waits until its time limit after the agent finished | The harness does not know one of the agent's end commands | Teach it every end command: `done`, `answer`, `ask`, `cancel`, `unfinished`, and `hangup`, which ends the session |
| A permission prompt spoils a task | Something took a screenshot inside the running guest | Never capture the screen of a running test guest from inside it |

## Check before sealing

- Boot a clone, start one task of each app family, and look at the first screen: no prompts, no sheets, no update windows.
- Start Open Voice Cursor with a key from the environment and run one short task. Then quit it and make sure the key is not in the image: not in the settings file, the Keychain, shell history or logs.
- Record the image's name in every run's output, so that results always say which image they came from.
