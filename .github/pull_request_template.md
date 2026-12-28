## Summary

<!-- Explain why this change is needed and summarize what changed. -->

## Type of Change

- [ ] `feat` — new feature or capability
- [ ] `fix` — bug fix
- [ ] `perf` — performance improvement
- [ ] `refactor` — internal restructuring
- [ ] `test` — tests only
- [ ] `docs` — documentation only
- [ ] `build` / `ci` / `chore` — tooling or maintenance

## Scope

- [ ] `live` (`LiveEngine` / `LiveExecution`)
- [ ] `app` (`OpenVoiceCursorApp` / `Support`)
- [ ] `mac` (`MacDesktop`)
- [ ] `providers` (`Providers`)
- [ ] `scripts` (`Scripts`)
- [ ] `docs`

## Testing

<!-- List the exact offline commands you ran. -->

- [ ] `unset OPENAI_API_KEY OVC_LIVE_OPENAI && swift build` passes
- [ ] `unset OPENAI_API_KEY OVC_LIVE_OPENAI && swift test` passes offline (no network, no real desktop capture, no OS input injection)
- [ ] `CODESIGN_IDENTITY=- Scripts/package.sh` succeeds (if app or packaging changed)
- [ ] Manual verification performed (if UI or macOS integration changed — describe macOS version and setup, or note not run)

## Safety and Privacy Checklist

- [ ] No API keys, tokens, user paths, raw logs, screenshots, audio, transcripts, or task content committed
- [ ] Only the user's own press starts real input
- [ ] `Esc`, Stop and the end of a session void pending input (including late callbacks) and release held keys and buttons
- [ ] No word lists, app special cases or claims of checks the engine does not make
- [ ] No remote telemetry or external Swift dependencies added
- [ ] All code, comments, UI strings, logs, and docs are in English
- [ ] `CHANGELOG.md` updated under `## [Unreleased]` (if user-visible)
