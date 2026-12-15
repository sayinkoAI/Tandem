# Tandem

Tandem is a small Mac menu bar app that lets a computer-use agent stop running while it waits for something, then start again with a note it left for itself.

It is built for Skydive, the voice-driven computer-use agent in the ChatGPT Mac app. An open Skydive session keeps listening, and that uses credits even when nothing is happening. When Skydive has to wait for a build, a download or a video, it can use Tandem to quit itself. Tandem watches for the thing to finish, reopens Skydive, and sends the note.

## How it works

1. The agent picks what to wait for and writes a note to itself.
2. The agent presses **Sleep**. Tandem asks Skydive to quit, using a normal Quit and never a force quit.
3. Tandem waits for the trigger.
4. Tandem reopens Skydive, pastes the note into the "Control computer" box and presses Return.

The note is the only thing that survives. Skydive wakes with no memory of the earlier conversation, so the note has to say what it was doing and what to do next. Tandem adds the reason for waking to the end of the note, for example `[Tandem: the window “Build” in Rex stopped changing.]`.

## What it can wait for

Every trigger works the same way for any app. Tandem has no hooks and nothing that is specific to one program.

| Trigger | When it fires | Needs |
| --- | --- | --- |
| Timer | After 1, 5, 15 or 30 minutes | Nothing |
| A window goes still | The chosen window has shown no new picture for 20 seconds, 1 minute or 5 minutes | Screen Recording |

A window trigger also has a time limit of 15 minutes, 30 minutes, 1 hour or 2 hours. If the window is still changing when the limit runs out, Tandem wakes Skydive anyway and says so. If the window is closed, Tandem wakes Skydive and says that.

### How "still" is decided

Tandem takes a small grey picture of the one chosen window every two seconds and compares it with the pictures before it. Stillness itself stores nothing, sends nothing anywhere and uses no model. Pictures leave the Mac only if you turn on the finish check below and fill in **Finished when**.

A blinking cursor does not count as change, because it only flips between two pictures. A ticking timer, a spinner or a playing video does count, because it keeps producing new ones.

This works for things that are visibly busy and then stop: a video that ends, a page that finishes loading, an export with a progress bar, a coding agent working in a terminal. It has limits:

- **The window must stay visible.** A window that is covered, minimised or in a background tab may stop redrawing and look still at once. Tandem keeps the display awake while it watches.
- **Quiet is not the same as finished.** A job that shows nothing new for the chosen length wakes Skydive early. Pick 1 minute or 5 minutes for jobs with long silent steps.
- **Some windows never go still.** A page with an animated advert or a clock only ends at the time limit.
- **Still does not mean it worked.** Skydive has to look at the result when it wakes.

A wrong wake is cheap. Skydive can look, see that the job is not finished, and put itself back to sleep.

### Finish check (optional)

Stillness can't tell "finished" from "stuck" or "quiet for a moment". With the finish check on, stillness only decides when to look, and a decision service decides whether to wake Skydive. The check has a switch in settings, and switching it off keeps the saved key. With it on and a key saved, a **Finished when** box appears under the window list, where the agent says what the window shows when the job is done, for example "the test summary has printed".

When the window then goes still, Tandem asks a decision service one yes-or-no question and gets back a probability:

It asks two things: whether the **Finished when** line is true, and whether the window shows an error, a failure or a prompt waiting for input. The second question is there so that a failed test run or a password prompt wakes Skydive instead of being held as "not finished".

| Answer | What Tandem does |
| --- | --- |
| Finished, 70% or more | Wakes Skydive and says it looks finished |
| Failed or stuck on a prompt, 50% or more | Wakes Skydive and says so |
| Finished, 30% or less, and not stuck | Keeps waiting until the window changes and goes still again |
| In between | Wakes Skydive and says it is unclear |
| The request fails | Wakes Skydive and says it could not check |

Two limits stop a wrong "not finished" from stranding Skydive or running up a bill. If the window then stays unchanged for 10 minutes, Skydive is woken to look. A single sleep asks at most 6 times, then wakes Skydive on the next stillness.

Each request carries two pictures of the window (when the wait began and now), the app name, the window title, the **Finished when** line, how long Tandem has been watching and how long the window has been still. The agent's note to itself is never sent. Nothing is sent unless **Finished when** is filled in, and nothing is sent while the window is still changing.

Open settings with the gear button to enter the service's address, model name and key, and to test the key. Tandem is not tied to a provider. Decision services share one request shape (`model`, `state`, `questions`, `assets`), so any service that accepts it works, and the address must be HTTPS unless it is on this Mac. The model defaults to `typesafe/jev-1.14`, the version of TypeSafe's Jev that accepts pictures. The key is stored in the login keychain for that one address: change the address and Tandem asks for a key again, so a key is never sent to a different host. Redirects are refused for the same reason. The test asks a text-only question and sends no picture.

## How an agent uses it

These are the steps to give a computer-use agent.

1. Click the moon icon in the menu bar to open the Tandem panel.
2. Choose what to wait for:
   - a timer chip under **Wake after**, or
   - a window under **Or when a window goes still**. The window used most recently is first and is marked "front window". Then choose how long it must be **Still for** and a **Give up after** limit.
3. In **Note to yourself**, write what you were doing and what to do when you wake up.
4. Press the Sleep button. It reads back the choice, for example "Sleep until Safari goes still". Pressing it quits you.

While Skydive is asleep the panel shows a countdown, or for a window "Still for 8 of 20 s" and the time left. **Wake now** ends the wait early.

### The usage pause

Above a usage threshold, Skydive shows a "Paused" banner with a **Continue** button after each relaunch, and holds the note behind it. Tandem detects the banner:

- By default the panel says Skydive is paused and offers a **Continue in Skydive** button.
- With **Continue past Skydive's usage pause** ticked, Tandem presses Continue itself. This spends credits past the pause without asking, so it is off by default.

## Build and run

Tandem needs macOS 14 or later and Swift 6 from Xcode or Apple's Command Line Tools. It has no package dependencies.

```sh
make build              # builds build/Tandem.app
make test               # runs the tests
open build/Tandem.app
```

Set `TANDEM_PREVIEWS` to a folder when running the tests to save a picture of each panel state.

### Permissions

| Permission | Used for |
| --- | --- |
| Accessibility | Finding Skydive's text box, pasting the note, pressing Return and Continue |
| Screen Recording | Listing open windows and watching the chosen one |

Grant both in **System Settings → Privacy & Security**. Screen Recording takes effect the next time Tandem starts.

### Signing

macOS ties a permission to how an app is signed. An ad-hoc signed app is identified by a hash of that exact build, so every rebuild loses its permissions while the switch in Settings still looks on.

`Scripts/build.sh` avoids this. It signs with `CODE_SIGN_IDENTITY` if that is set, or with a certificate named "Local Dev Signing" if the login keychain has one, and falls back to ad-hoc signing otherwise. With a stable certificate, permissions survive rebuilds.

## Log

Each step of a sleep is shown in the panel and appended to `~/Library/Logs/Tandem.log`.

- After watching a window, the log records the longest quiet gap seen before the window changed again. A gap close to the chosen stillness length means that length was nearly too short.
- When a note can't be delivered, the log records the structure Skydive exposes to Accessibility: roles, labels and character counts, never the text in the box. That shows where the run stopped.

## Status

This is an experiment. Quitting, reopening, sending the note, the usage pause, timers and a video window going still have all run against the real Skydive app on one Mac. Watching a coding agent's terminal has worked once, on a short task. The stillness lengths are first guesses. The finish check has not yet been run against the real service: its request format follows published documentation for the shared shape, which marks picture input as experimental.

## A note on how this was built

Developing Tandem got recursive. The owner asked Claude Code to build Tandem. Tandem exists so Skydive can sleep. To test it, the owner had Skydive type a request into Claude Code's terminal, asking it to write this README, and then had Skydive use Tandem to sleep until that terminal went still. So Tandem was watching the window in which its own documentation was being written, in order to wake the agent that had asked for it. It worked: Tandem woke Skydive about 20 seconds after the last line appeared.
