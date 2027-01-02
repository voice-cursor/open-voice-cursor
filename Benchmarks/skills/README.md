# Evaluation skills

Three guides for evaluating Open Voice Cursor on long desktop tasks, written for a person or a coding agent. They hold what we learned while running [OSWorld 2.1 on macOS](../../docs/osworld.md): how to build the test image, how to run a campaign and compare two agents task by task, and how to A/B a change.

They describe the method. The harness we used (task conversion, graders, campaign runner) is not part of this repository, so each guide says what a harness has to do rather than which command to type.

| Skill | Use it to |
| --- | --- |
| [osworld-macos-image](osworld-macos-image/SKILL.md) | Build a macOS VM image in which every task can start, with Open Voice Cursor installed and allowed |
| [osworld-run-and-compare](osworld-run-and-compare/SKILL.md) | Run the tasks, decide which runs are valid, and compare two agents or two builds task by task |
| [ab-test-a-change](ab-test-a-change/SKILL.md) | Find out whether a change to Open Voice Cursor makes it faster or better, without fooling yourself |

Rules that hold for all three:

- **Evaluations take over a desktop.** Run them in virtual machines or on a Mac set aside for it, never on a Mac someone is using.
- **Keys never go on disk.** Pass the model key to the app's environment for the run, not into the image, the settings file, a script or a log. Check afterwards that nothing kept it.
- **Screenshots and recordings show the desktop.** Look at them before sharing any.
