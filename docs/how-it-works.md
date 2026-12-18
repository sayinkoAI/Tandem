# How Tandem works

[Back to Tandem](../README.md) · [Getting started](getting-started.md) · [Development](development.md)

Tandem asks Skydive to quit normally and waits for a timer or a change in one window. The app doing the work must be able to keep going on its own. Tandem uses no app-specific hooks.

## Choosing a trigger

| Trigger | When Tandem wakes Skydive | Permission for the trigger |
| --- | --- | --- |
| Timer | After 1, 5, 15 or 30 minutes | None |
| Window (**When still**) | After 5 to 300 seconds of stillness (15 s by default), optionally verified by an AI finish check | Screen Recording |
| Window (**Check periodically**) | When the optional AI finish check matches on an interval of 15 to 300 seconds (30 s by default), even while the window keeps changing | Screen Recording |

Both modes need Accessibility to deliver the note. A window watch also has a deadline of 15, 30, 60 or 120 minutes. Tandem wakes Skydive if the window closes or the deadline passes, even if a finish check asked it to wait. Tandem includes the reason in the note so Skydive knows what to check.

### How Tandem detects stillness

Tandem usually samples every two seconds, with an extra check when the chosen interval ends between samples. It compares a small greyscale image of the selected window with recent images in memory. It tolerates small pixel differences and alternation between two frames, such as a blinking cursor. A ticking timer, spinner or playing video usually produces enough new frames to keep the wait going.

- **Early wakes.** A covered or minimised window, a background tab or a sleeping display can stop redrawing. Keep the progress window visible. For long silent build steps, use a longer interval or a timer.
- **Late wakes.** An animated advert or clock can keep a finished page changing. Set **Wake anyway after** to a useful upper bound.
- **Missing frames.** A gap resets the stillness counter. After 15 consecutive failed samples, roughly 30 seconds, Tandem wakes Skydive to investigate.

Stillness alone runs locally without a model. Tandem doesn’t save the frames to disk. Skydive should inspect the result when it wakes and can pause again if the job is still running.

## Optional AI finish check

A quiet terminal might be waiting for a password, and an animated page or live stream might never go still. If you set a finish condition, Tandem can ask a decision service whether the job looks complete or needs attention. **Each check can incur API charges and sends window images to the service you choose.**

- **When still** (default): waits for local stillness first, then checks the window. Leave **Finished when** blank to skip the AI check and wake on stillness alone.
- **Check periodically**: skips stillness and checks on your chosen interval (30 s by default, configurable from 15 to 300 s) even while the window keeps changing. **Finished when** is required before pausing.

### Configuration

1. Open **Settings** and authenticate with macOS.
2. Enable **AI finish check** and enter the endpoint (for example, TypeSafe via OpenRouter at `https://openrouter.ai/api/v1/decisions`), model ID (`typesafe/jev-1.14` by default) and your API key. The model must support image inputs (`typesafe/jev-1.14` does).
3. Choose **Save key**, then **Test connection**. The test sends a text-only question. It doesn’t verify image support.
4. Choose **Back** to lock Settings. Select a window, pick **When still** or **Check periodically**, and fill in **Finished when** with something visible, such as “The test summary has printed.”

Switching the check off keeps the key. **Remove key** deletes it. Tandem stores keys in the login keychain by scheme, host and port. Changing only the path reuses the key. The endpoint must use HTTPS except on localhost or a loopback address. Tandem refuses redirects.

### What the service receives

In **When still** mode, Tandem sends a request once the window has stayed still for your chosen duration. In **Check periodically** mode, Tandem sends a request on each interval while the window is being watched—even if the window is still changing.

Each request sends the current screenshot (`now`) and, when available, one from the beginning of the wait (`before`), along with the app name, window title, finish condition and elapsed time (plus time unchanged in **When still** mode; periodic checks omit `seconds_unchanged`). The wake note itself is excluded. Anything visible in the screenshots or window title can be read by the service. Use **Settings → Private apps** to exclude sensitive apps from the window picker.

This feature is designed around **TypeSafe’s Decisions API via OpenRouter** (`POST /api/v1/decisions` with `model`, `state`, `noul` `questions` and base64 image `assets`, returning calibrated `0`–`1` probabilities under `answers`), and works with any compatible Decisions API endpoint.

### How Tandem decides

Tandem evaluates these rules in order. The first question asks whether the finish condition is visible. The second asks whether the current task is stopped on an error, failure, crash or prompt for input.

| Result | Action |
| --- | --- |
| The request fails or the finish answer is missing | Wake Skydive and report that the check failed. |
| Finished probability is at least 70% | Wake Skydive and report that the job looks finished. |
| Blocked probability is at least 50% | Wake Skydive to handle the problem. |
| Finished probability is at most 30% | In **When still** mode, wait for the window to change and go still again (waking if it stays unchanged for 10 minutes). In **Check periodically** mode, check again on the next interval. |
| Any other result | Wake Skydive and report the uncertainty. |

Each pause allows at most **30 AI finish checks** in either mode. If the 30th check still says not finished, Tandem stops asking and wakes Skydive to look. The overall **Wake anyway after** deadline still applies.

## Wake recovery and troubleshooting

Tandem waits for an unlocked desktop. It tries to open the signed Skydive app up to three times, with delays of one and two seconds. A [usage pause](getting-started.md#usage-limits) can appear before or after submission.

Before reopening a closed Skydive, Tandem temporarily switches Skydive’s launch mode to Typing so it opens directly into its **Control computer** box with keyboard focus, then restores your previous preference (such as Voice) once delivery finishes. If **Settings → After wake** is set to **Voice** (or **Match Skydive** when Skydive was in Voice mode), Tandem switches Skydive back to Voice after confirming the note was sent.

Tandem checks for a single empty, focused editor and pastes the note once. If Skydive already reports **Working** or already has text in the box, Tandem stops without pasting. Before pressing Return, it verifies the editor identity, keyboard focus and character count again. It treats the same editor staying empty for a second as evidence of submission. Check Skydive’s conversation to confirm delivery.

| Symptom | What to do |
| --- | --- |
| Skydive took more than 15 seconds to quit | Wait for it to close, then choose **Retry wake**. Tandem never forces it to quit. |
| Skydive didn’t open or Tandem couldn’t find an empty box | Check Accessibility and any open dialogs. Choose **Retry wake** if offered. |
| Skydive is already working | Check what Skydive is doing. Choose **Dismiss this wake** if it has the context, or **Retry note** once it is idle if it still needs the note. |
| The note is in the box or delivery is uncertain | Check the draft and conversation. Press Return only if the note is still in the box and hasn’t already been sent. Dismiss the wake after checking. |
| The panel says Skydive is paused | Review the usage notice before choosing **Continue in Skydive**. |

### After restarting Tandem

Tandem must be running to wake Skydive. Enable **Open Tandem when you log in** to recover a pending wait at login.

- **Timer.** The original deadline applies. If it has already passed, Tandem wakes Skydive once the desktop is unlocked.
- **Local window watch.** Tandem checks the window ID, app and process identity. If they match, it restarts the stillness counter and keeps the original deadline. If it can’t verify the window, use **Retry wake** to wake Skydive now.
- **External finish check.** Tandem keeps the note for manual retry. It won’t resume sending screenshots automatically.
- **Interrupted delivery.** If paste may have begun, Tandem keeps the note for review and won’t submit it again automatically.

### Local files

| File | Contents |
| --- | --- |
| `~/Library/Application Support/Tandem/pending-wake.json` | The note and wake reason in plain text, Skydive’s path and any deadline or window identifiers needed for recovery. The file is owner-only and contains no screenshots or API keys. Tandem removes it after confirmed submission, dismissal or **Forget this wake**. |
| `~/Library/Logs/Tandem.log` | Wake steps, timing and Accessibility diagnostics such as window titles, labels and character counts. Tandem doesn’t log the contents of the composer. Review the log before sharing it. |

Expand **Activity** in the panel to see recent steps. After a **When still** window watch, the log records the longest quiet gap before activity resumed. If that gap was close to the stillness threshold, try a longer interval next time.
