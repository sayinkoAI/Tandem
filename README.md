<h1 align="center">
  <img src="docs/assets/tandem.png" alt="" width="64" valign="middle" /> Tandem
</h1>

<p align="center">
  <a href="docs/getting-started.md"><img src="https://img.shields.io/badge/macOS-14%2B-187447?logo=apple&amp;logoColor=white&amp;labelColor=23272b" alt="macOS 14 or later" /></a>
  <a href="docs/development.md#build-and-run"><img src="https://img.shields.io/badge/status-experimental-187447?labelColor=23272b" alt="Experimental" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-187447?labelColor=23272b" alt="MIT license" /></a>
</p>

<h2 align="center">Stop spending credits watching progress bars.</h2>

<p align="center">
  Skydive, ChatGPT’s computer-use agent, uses credits while it listens. With Tandem, it can leave itself a note and quit while a build or export runs. Tandem waits in your Mac’s menu bar, then reopens Skydive and delivers the note.
</p>

<h3 align="center"><a href="docs/development.md#build-and-run"><ins>Build Tandem</ins></a> &nbsp;·&nbsp; <a href="docs/getting-started.md"><ins>Get started →</ins></a></h3>

<p align="center">
  <img src="docs/assets/overview.jpg" alt="Example of Tandem set to wake Skydive after Claude Code’s terminal in Rex stays still for 20 seconds, with a note to review the README draft." width="960" />
</p>

## Features

<table>
<tr>
<td width="50%" valign="middle">

### Set a timer

If a download needs five more minutes, set a timer. You can always wake Skydive early.

[Try a one-minute pause →](docs/getting-started.md#try-a-one-minute-pause)

</td>
<td width="50%">
  <a href="docs/assets/timer.webp"><picture><source media="(prefers-reduced-motion: no-preference)" srcset="docs/assets/timer.webp" type="image/webp"><img src="docs/assets/timer.png" alt="Timer choices of 1, 5, 15 and 30 minutes" width="100%" /></picture></a>
</td>
</tr>
<tr>
<td width="50%" valign="middle">

### Watch a window

A build could take two minutes or twenty. When the terminal goes quiet, Tandem wakes Skydive to check whether the build finished or stalled.

[Window setup](docs/getting-started.md#watch-a-window) · [Optional AI check →](docs/how-it-works.md#optional-ai-finish-check)

</td>
<td width="50%">
  <a href="docs/assets/watch.webp"><picture><source media="(prefers-reduced-motion: no-preference)" srcset="docs/assets/watch.webp" type="image/webp"><img src="docs/assets/watch.png" alt="Tandem counting 20 seconds of stillness in Rex before waking Skydive" width="100%" /></picture></a>
</td>
</tr>
<tr>
<td width="50%" valign="middle">

### Leave a note

Even in a fresh conversation, Skydive gets your note and the reason it woke up. Tell it where to look and what to check.

[Set up automatic pauses →](docs/getting-started.md#first-run)

</td>
<td width="50%">
  <a href="docs/assets/note.webp"><picture><source media="(prefers-reduced-motion: no-preference)" srcset="docs/assets/note.webp" type="image/webp"><img src="docs/assets/note.png" alt="A note asking Skydive to open an iMovie export and check that the closing slide made it in" width="100%" /></picture></a>
</td>
</tr>
</table>

## How Tandem helped write this README

Skydive asked Claude Code to draft an early version of this README, then used Tandem to watch Claude’s terminal. About 20 seconds after the last line appeared, Tandem woke Skydive to read the draft.

---

[Setup](docs/getting-started.md) · [How it works and privacy](docs/how-it-works.md) · [Development](docs/development.md) · [MIT license](LICENSE) · [Space Mono license](Resources/Fonts/SpaceMono-OFL.txt)
