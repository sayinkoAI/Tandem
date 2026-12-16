# Tandem

Tandem is a Mac menu bar app that lets Skydive, ChatGPT’s computer-use agent, leave itself a note, quit, and come back later.

A video export might take 20 minutes. If Skydive stays open and listens while it waits, that idle time uses credits. Tandem lets Skydive close while the export keeps running.

## How it works

You or Skydive can **set a timer** or **watch a window** for a pause in activity. Before Skydive quits, leave a note about what to check next.

> I started exporting the demo in iMovie. Open the finished video in the Movies folder and check that the closing slide made it in.

When the timer ends or the window goes quiet, Tandem reopens Skydive and sends the note with the reason it woke up. A quiet window could also mean the export stalled, so Skydive still needs to check the result.

## Try it

Tandem is experimental. You’ll need macOS 14 or later and Skydive in the ChatGPT Mac app.

[Build Tandem](docs/development.md#build-and-run) · [Set up your first pause](docs/getting-started.md) · [Wake behavior and privacy](docs/how-it-works.md)

## How this README got started

Skydive asked Claude Code to write an early version of this README, then used Tandem to watch Claude’s terminal. About 20 seconds after the last line appeared, Tandem woke Skydive to read it.

---

[MIT licence](LICENSE) · [Space Mono licence](Resources/Fonts/SpaceMono-OFL.txt)
