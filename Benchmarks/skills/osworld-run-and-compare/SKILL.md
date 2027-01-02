---
name: osworld-run-and-compare
description: Run OSWorld-style tasks on macOS VMs with Open Voice Cursor and compare two agents or two builds task by task. Use when producing or reading a score table such as docs/osworld.md.
---

# Run tasks and compare two sides

## What a harness has to do

For each task: clone the image, run the task's setup, deliver the request to the agent as typed text, wait until the agent ends or the time limit passes, grade the result with the task's own checker, and write one record. We used a 3,600 s limit per task.

Each record should hold at least: task id, image, app build, start and end times, validity and the reason when invalid, the score (0 to 1), and a path to the agent's session recording.

## Valid or not

A run is **invalid** when the task could not be judged because of the setup, the image, the network or the grader. It is **valid** when the agent had a fair chance, even if it did nothing. Decide this from the record and the setup log, never from the score. Rerun invalid tasks; do not rerun valid ones to get a better number.

## Compare two sides

1. Take, for each task and side, the latest valid run.
2. Keep only tasks valid on both sides, and say how many you dropped and why.
3. Report the mean score over those tasks for each side.
4. Count tasks where one side is more than 0.05 higher (say whether you round first; it changes the count), and the ties. Report both sides' full marks and zeros.
5. Group by area (office, web, media, CAD and so on): it shows where a difference comes from.
6. Report time only if both sides measure it the same way. If they do not, say so next to the numbers.

## Reading the numbers

- One attempt per task is noisy. On our runs one task scored 0.80, 0.36 and 0.64 in three runs. Use the mean over many tasks, or repeat tasks, before you call a difference real.
- Look at the recordings of the tasks with the biggest gaps. The cause is often a mechanism (a refused input, a stall, giving up early) rather than the model's skill, and mechanisms can be fixed.
- Write down what you did not control: different days, networks, or builds of the other agent.
