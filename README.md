# Tandem

Tandem is a small Mac menu bar app that lets a computer-use agent stop running while it waits for something, then start again with a note it left for itself.

It is built for Skydive, the voice-driven computer-use agent in the ChatGPT Mac app. An open Skydive session keeps listening, and that uses credits even when nothing is happening. When Skydive has to wait for a build, a download or a video, it can use Tandem to quit itself. Tandem watches for the thing to finish, reopens Skydive, and sends the note.

## First run

When you open Tandem for the first time, it shows a short setup checklist:

1. **Accessibility (required):** open Accessibility settings and enable Tandem so it can paste the wake note into Skydive. If Tandem is not in the list, drag the Tandem icon from the setup screen into it.
2. **Screen Recording (optional):** allow it if you want Tandem to watch a window for changes. macOS may ask you to quit and reopen Tandem.
3. **Custom instructions for Skydive:** press **Copy instructions** and paste them into ChatGPT under **Settings → Skydive → Custom instructions**.
4. **Finish setup:** enabled once Accessibility is granted. Optional settings (AI finish check, notifications and open at login) live in **Settings**, where **Setup guide** also reopens this checklist.

## Quick actions

- **Activate Skydive** appears while Skydive is closed and launches the signed app without sending a message.
- **Quit Skydive** appears while Skydive is open, asks for confirmation, then quits Skydive without scheduling a wake.
- **Text to speech** reads text aloud through your Mac. Use **Stop speaking** to interrupt it.

Quick actions are unavailable during a scheduled wait or while a failed wake needs attention.

## How pausing works

1. The agent picks what to wait for and writes a note to itself.
2. The agent presses **Pause Skydive**. Tandem asks Skydive to quit, using a normal Quit and never a force quit.
3. Tandem waits for the trigger.
4. Tandem waits for an unlocked desktop, reopens Skydive and checks for a usage pause. Once the empty editor has keyboard focus, Tandem pastes the note and submits it once.

Tandem checks that the same editor stays empty for a second after submission. If delivery is uncertain, check the draft in Skydive before pressing Return. If the editor never gets focus, Tandem keeps the note for **Retry wake**.

If Skydive takes longer than 15 seconds to quit, Tandem keeps the wake note. Once Skydive closes, press **Retry wake** to reopen it immediately.

The note is the only thing sure to survive. Skydive may wake with no memory of the earlier conversation, so the note has to say what it was doing and what to do next. Tandem adds the reason for waking to the end of the note, for example `[Tandem: the window in Rex stopped changing.]`.

## Recovering a wake

Tandem tries to open Skydive up to three times, waiting one second and then two seconds between attempts. If another app takes focus, Tandem tries to return to the composer. After pasting, it checks the editor identity and character count before submitting once. An empty editor is evidence of submission. Check Skydive to confirm task completion.

When you reopen Tandem after an interruption, recovery depends on the stage of the wake.

- A timer keeps its original deadline. An overdue timer wakes Skydive once the desktop is unlocked.
- A local window watch resumes with its original deadline if Tandem can verify the same window, app and process. The stillness counter starts over. If verification fails or the watch used an external finish check, choose **Retry wake** to wake Skydive now. Tandem never restarts external screenshot uploads automatically.
- If paste may have started, check the Skydive draft and conversation before dismissing the wake. Tandem keeps the note for review and won’t automatically submit it again.

The current wake is stored in plain text in an owner-only file at `~/Library/Application Support/Tandem/pending-wake.json`. It includes the note, wake reason, Skydive path and any information needed to resume a timer or identify a watched window. It contains no screenshots or API keys. Tandem removes it after confirmed submission, dismissal or **Forget this wake**. Tandem must be running to wake Skydive. Use **Open at login** if you want recovery at login.

## What it can wait for

Every trigger works the same way for any app. Tandem has no hooks and nothing that is specific to one program.

| Trigger | When it fires | Needs |
| --- | --- | --- |
| Timer | After 1, 5, 15 or 30 minutes | Nothing |
| A window goes still | The chosen window has shown no new picture for 20 seconds, 1 minute or 5 minutes | Screen Recording |

A window trigger also has a time limit of 15 minutes, 30 minutes, 1 hour or 2 hours. When the limit runs out, Tandem wakes Skydive even if a finish check has put the wait on hold. If the window is closed, Tandem wakes Skydive and says that.

### How "still" is decided

Tandem takes a small grey picture of the one chosen window every two seconds and compares it with the pictures before it. Stillness itself stores nothing, sends nothing anywhere and uses no model. Pictures leave the Mac only if you turn on the finish check below and fill in **Finished when**.

A blinking cursor does not count as change, because it only flips between two pictures. A ticking timer, a spinner or a playing video does count, because it keeps producing new ones.

This works for things that are visibly busy and then stop: a video that ends, a page that finishes loading, an export with a progress bar, a coding agent working in a terminal. It has limits:

- **The window must stay visible.** A window that is covered, minimised or in a background tab may stop redrawing and look still at once. When **Keep this Mac awake during a pause** is on (the default), Tandem keeps the display awake while it watches; with it off, a sleeping display can make a watched window look still and wake Skydive early.
- **Quiet is not the same as finished.** A job that shows nothing new for the chosen length wakes Skydive early. Pick 1 minute or 5 minutes for jobs with long silent steps.
- **Some windows never go still.** A page with an animated advert or a clock only ends at the time limit.
- **Still does not mean it worked.** Skydive has to look at the result when it wakes.

A wrong wake is cheap. Skydive can look, see that the job is not finished, and put itself back to sleep.

### Finish check (optional)

Stillness can't tell "finished" from "stuck" or "quiet for a moment". With the finish check on, stillness only decides when to look, and a decision service decides whether to wake Skydive. The check has a switch in settings, and switching it off keeps the saved key. With it on and a key saved, a **Finished when** box appears under the window list, where the agent says what the window shows when the job is done, for example "the test summary has printed".

When the window goes still, Tandem asks the decision service two yes-or-no questions and gets a probability for each answer it provides. The questions are whether the **Finished when** line is true, and whether the window shows an error, a failure or a prompt waiting for input. The second question is there so that a failed test run or a password prompt wakes Skydive instead of being held as "not finished".

| Answer | What Tandem does |
| --- | --- |
| Finished, 70% or more | Wakes Skydive and says it looks finished |
| Failed or stuck on a prompt, 50% or more | Wakes Skydive and says so |
| Finished, 30% or less, and not stuck | Keeps waiting until the window changes and goes still again |
| In between | Wakes Skydive and says it is unclear |
| The request fails | Wakes Skydive and says it could not check |

Two limits stop a wrong "not finished" from stranding Skydive or running up a bill. If the window then stays unchanged for 10 minutes, Skydive is woken to look. A single sleep asks at most 6 times, then wakes Skydive on the next stillness.

Each request carries two pictures of the window (when the wait began and now), the app name, the window title, the **Finished when** line, how long Tandem has been watching and how long the window has been still. The agent's note to itself is never sent. Nothing is sent unless **Finished when** is filled in, and nothing is sent while the window is still changing.

The Mac owner opens **Settings** and authenticates with macOS. Enter the decision API endpoint, model ID and API key, then choose **Save key** and **Test connection**. Select **Back**, hide the panel or click another window to lock Settings again before returning control to Skydive. Tandem is not tied to a provider. Decision services share one request shape (`model`, `state`, `questions`, `assets`), so any service that accepts it works, and the address must be HTTPS unless it is on this Mac. The model defaults to `typesafe/jev-1.14`, the version of TypeSafe's Jev that accepts pictures. The login keychain stores a separate key for each combination of scheme, host and port. Changing just the path reuses the same key. Redirects are refused for the same reason. The test asks a text-only question and sends no picture.

## How an agent uses it

These are the steps to give a computer-use agent.

1. Click the parachute icon in the menu bar to open the Tandem panel.
2. Select **Timer ends** and pick a duration, or select **Window is still** and choose the window showing progress. With a window chosen, **Wake when unchanged for** (or **Check when unchanged for**) and **Wake anyway after** are shown beneath it.
3. Under **Note to yourself**, leave context and a next step for the new chat. Without a note, Tandem sends only the wake reason.
4. Check the duration or app on the **Pause Skydive** button, then press it to quit Skydive and start waiting.

While Skydive is asleep the panel shows a countdown, or for a window "Still for 8 of 20 s" (or "Waiting for the window to change…" while held after a "not finished" check) and the time left. **Wake Skydive now** ends the wait early.

### The usage pause

Above a usage threshold, Skydive shows a "Paused" banner with a **Continue** button after each relaunch, and holds the note behind it. Tandem detects the banner:

- By default the panel says Skydive is paused and offers a **Continue in Skydive** button.
- With **Continue past usage limits** switched on in Settings, Tandem presses Continue itself. This spends credits past the pause without asking, so it is off by default.

## Build and run

Tandem runs on macOS 14 or later. Building it requires Swift 6 and the macOS 26 SDK or later from Xcode or Apple's Command Line Tools. It has no package dependencies.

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

`Scripts/build.sh` avoids this. It signs with `CODE_SIGN_IDENTITY` if that is set, or with a certificate named "Local Dev Signing" if the login keychain has one, and falls back to ad-hoc signing otherwise. With a stable certificate, permissions are expected to survive rebuilds.

### Releases and Homebrew

Tandem is not notarised by Apple. Notarising needs a paid Apple developer account, and this is a free project. The route below costs nothing, and it has consequences worth knowing.

```sh
brew install sayinkoAI/tap/tandem-skydive
tandem-skydive          # opens Tandem
```

These are expectations. We have not verified them on a clean install and upgrade.

- **First launch.** We expect Homebrew to download the formula archive without the quarantine flag it applies to casks. If Gatekeeper blocks Tandem, check **System Settings → Privacy & Security**.
- **Permissions.** We sign each release with the same self-signed certificate, "Tandem Release Signing", so we expect Accessibility and Screen Recording grants to carry over.
- **Keychain.** macOS may ask for your login password to access the saved API key after an update. We have not confirmed whether this happens on every update.
- **The release key matters.** If its private key is lost, the next release must use a new certificate and everyone grants the permissions again. Anyone who obtains the key could sign an update that inherits them. It is kept backed up and out of the repository.

To cut a release (maintainers):

```sh
sh Scripts/make-release-cert.sh   # once, ever: creates the certificate in the login keychain
make release                      # builds for Apple silicon and Intel, signs, zips, prints the sha256
```

Upload the zip to a GitHub release, then update the version and sha256 in `Packaging/tandem-skydive.rb` and copy it to the tap repository.

## Licence

Tandem is released under the [MIT licence](LICENSE). Space Mono keeps its [SIL Open Font License](Resources/Fonts/SpaceMono-OFL.txt).

## Log

Each step of a sleep is shown in the panel and appended to `~/Library/Logs/Tandem.log`.

- After watching a window, the log records the longest quiet gap seen before the window changed again. A gap close to the chosen stillness length means that length was nearly too short.
- When a note can't be delivered, the log records the structure Skydive exposes to Accessibility: roles, labels and character counts, never the text in the box. That shows where the run stopped.

## Status

This is an experiment. Quitting, reopening, sending the note, the usage pause, timers and a video window going still have all run against the real Skydive app on one Mac. Watching a coding agent's terminal has worked once, on a short task. The stillness lengths are first guesses. The finish check has not yet been run against the real service: its request format follows published documentation for the shared shape, which marks picture input as experimental.

## A note on how this was built

Developing Tandem got recursive. The owner asked Claude Code to build Tandem. Tandem exists so Skydive can sleep. To test it, the owner had Skydive type a request into Claude Code's terminal, asking it to write this README, and then had Skydive use Tandem to sleep until that terminal went still. So Tandem was watching the window in which its own documentation was being written, in order to wake the agent that had asked for it. It worked: Tandem woke Skydive about 20 seconds after the last line appeared.
