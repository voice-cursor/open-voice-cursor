---
name: ab-test-a-change
description: A/B test a change to Open Voice Cursor (timing, prompt, input handling) on real desktop tasks. Use before claiming that a change makes the agent faster or better, and to size a test so that the result can show the effect.
---

# A/B test a change

## Set it up

- **Two builds, one difference.** Build A from the base commit and B with only the change. Put each into its own copy of the same image, so that nothing else differs.
- **Measure first, then change.** If a change is about timing, first add a trace that measures the quantity (for example, when the screen last changed before a picture), run it without changing behavior, and simulate the policy on that data. It tells you the best case before you pay for an A/B.
- **Run both arms on the same tasks, interleaved,** so that time of day and network affect both alike.

## Size it to the effect

The effect has to be larger than the noise of the measurement:

- A change that saves a few hundred milliseconds a step shows on **short tasks** (a few steps each), repeated **three times**, compared by **median per task**. In Chrome, taking the picture when the page had loaded instead of after a fixed second cut 27% off 11 short web tasks this way (sum of per-task medians over three runs, a video task left out).
- On **long tasks** with one attempt each, the same saving disappears: runs of the same task differ by minutes, because the model takes different paths. An earlier picture outside Chrome saved 0.2–0.6 s a picture, yet five long tasks with one attempt each showed only 5% less time, inside the noise.
- Long tasks are right for **score** changes (finishing, recovery), with as many tasks as you can run.

## What to record in each arm

- Score and validity per task.
- Time per task and number of requests (rounds). More rounds can eat a saving.
- Tokens or cost, if the change can make the model look more often.
- The mechanism's own counters, so that you can see it worked as designed (for example, how many pictures were early and how many requests were withdrawn).

## Report

Give the table per task, the totals on matched tasks only, the number of attempts, and the side effects. Say plainly when the result is inside the noise. Do not merge a change on an A/B that could not have shown its effect; rerun it at the right size.
