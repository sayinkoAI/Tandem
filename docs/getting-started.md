# Getting started with Tandem

[Back to Tandem](../README.md) · [How it works and privacy](how-it-works.md)

You’ll need macOS 14 or later and Skydive in the ChatGPT Mac app. If you don’t have Tandem yet, [install it with Homebrew](../README.md#installation) or [build it from source](development.md#build-and-run).

## First run

Open Tandem and follow the setup checklist. To return to it later, click the parachute in the menu bar and choose **Settings → Setup guide**.

1. Click **Open Accessibility Settings** and enable Tandem. It needs Accessibility to paste the wake note, submit it and press Continue in Skydive. If Tandem is missing from the list, drag the app icon from the setup panel into the list.
2. If you want to watch a window, click **Allow Screen Recording**. This lets Tandem list windows and see the one you choose. You can skip this for timers. Quit and reopen Tandem if macOS asks.
3. To let Skydive decide when to pause, click **Copy instructions**. In ChatGPT, open **Settings → Skydive → Custom instructions**, select **Edit** and paste the instructions. They ask Skydive to pause when it expects more than 30 seconds of waiting with nothing else to do.
4. Click **Finish setup** once Accessibility is enabled.

You can change both permissions in **System Settings → Privacy & Security**.

## Try a one-minute pause

1. With Skydive open, click the parachute in the menu bar.
2. Choose **Timer ends** and select **1 min**.
3. In **Note to yourself**, enter “Tell me the one-minute test is complete.”
4. Click **Pause Skydive for 1 min**. Skydive quits and Tandem counts down. Leave Tandem running and the Mac unlocked. You can choose **Wake Skydive now** to end the wait early, or **Cancel** to stop watching without reopening Skydive.
5. Check that the note appears in Skydive’s conversation. If a usage banner appears, decide whether to [continue past the pause](#usage-limits).

Skydive may reopen without the earlier conversation. For real work, name the app, what you started and what Skydive should check next. Tandem adds the wake reason. If you leave the note blank, Skydive receives only that reason.

## Watch a window

Choose **Window is still** (or **Watch window** when the AI finish check is enabled) and select the window showing progress. Keep it visible so the app continues drawing updates.

- **Wake if still for** defaults to **15 s**. Choose **15 s**, **30 s**, **60 s**, or type any custom number from **5 to 300 seconds** in the `sec` box. Tandem remembers your choice. Use a longer interval for builds with silent steps.
- **Wake anyway after** sets a limit of 15 minutes, 30 minutes, 1 hour or 2 hours. This also covers windows with clocks or animations that keep changing.
- With the optional [AI finish check](how-it-works.md#optional-ai-finish-check), choose **Wake → When still** (checks after stillness, with **Check if still for**) or **Wake → Check periodically** (checks on an interval—**30 s**, **60 s**, **120 s**, or a custom **15 to 300 seconds**—even while the window keeps moving). Use **Finished when** to describe a visible result, such as “The test summary has printed.” Leave it blank in **When still** mode to wake on stillness alone; in **Check periodically** mode a condition is required.

Leave a note and check the app named on the **Pause Skydive** button before pressing it. The panel shows how long the window has been still (or the periodic check interval) and how much time remains. In **When still** mode, if a finish check asks Tandem to keep waiting, the panel shows **Waiting for the window to change…**.

## Usage limits

Skydive can pause for usage before or after receiving a note. By default, Tandem waits for you to choose **Continue in Skydive**. If the note hasn’t been pasted yet, Tandem resumes delivery after you continue.

**Continue past usage limits** lets Tandem press Continue automatically. Automatic Continue can spend extra credits without asking again. It’s off by default.

## Settings and quick actions

Open **Settings** and authenticate with macOS. Choose **Back**, hide the panel or switch windows to lock Settings again before handing control back to Skydive.

> **Why macOS asks for Keychain access:** Tandem stores your optional AI finish check API key in your Mac’s login Keychain (saved as **Tandem Decision API Key**) rather than in a plain-text file. It never reads any other Keychain items. Because Tandem is signed by its author rather than Apple-notarised—or when you rebuild/upgrade it—macOS may ask for your Keychain password to let Tandem read that saved key. Choose **Always Allow** so it doesn’t prompt again for that version. If you don’t use the AI finish check, nothing is stored in Keychain.

| Setting | What it does |
| --- | --- |
| Private apps | Excludes selected apps from Tandem’s window picker. |
| Keep this Mac awake during a pause | Keeps the system awake for timers and the display awake for window watches. On by default. |
| Notify me when Skydive wakes | Also reports failed wakes and usage pauses. |
| Open Tandem when you log in | Lets Tandem recover a pending wait after login. |
| After wake | Choose whether Skydive stays in **Text**, switches to **Voice**, or **Match Skydive** (re-enables Voice only if Skydive was in Voice mode before sleeping). |
| Speech voice | Lets you choose and preview the voice used for text to speech. |

When no wake needs attention, **Activate Skydive** opens it without sending a note. **Quit Skydive** asks for confirmation and closes it without scheduling a wake. **Text to speech** reads text aloud on your Mac. Choose **Stop speaking** to interrupt it.

If a note stays in the box or a wait gets interrupted, see [Wake recovery and troubleshooting](how-it-works.md#wake-recovery-and-troubleshooting).
