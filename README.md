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
  OpenAI's Skydive stays active and uses credits every second, including while it waits. Tandem lets Skydive write a note to itself and quit while an agent works, a video plays, or an app runs. Once it's finished, Tandem wakes Skydive back up.
</p>

<h3 align="center"><a href="#installation"><ins>Install Tandem</ins></a> · <a href="docs/demo.md"><ins>Watch demo</ins></a></h3>

<p align="center">
  <img src="docs/assets/workflow.png" alt="Skydive leaves a note and goes to sleep. Tandem watches the terminal and wakes Skydive when the work stops." width="960" />
</p>

<p align="center">
  <img src="docs/assets/overview.jpg" alt="Example of Tandem set to wake Skydive after Claude Code’s Terminal window stays still for 15 seconds, with a note to review the README draft." width="960" />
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

A build could take two minutes or twenty. When a window goes quiet, Tandem wakes Skydive back up.

[Window setup →](docs/getting-started.md#watch-a-window)

</td>
<td width="50%">
  <a href="docs/assets/watch.webp"><picture><source media="(prefers-reduced-motion: no-preference)" srcset="docs/assets/watch.webp" type="image/webp"><img src="docs/assets/watch.png" alt="Tandem counting 15 seconds of stillness in a terminal (Rex) before waking Skydive" width="100%" /></picture></a>
</td>
</tr>
<tr>
<td width="50%" valign="middle">

### Verify using a Decision Model

A quiet window might still be mid-step—or an animated page or live stream might never go still. Skydive can describe what "done" looks like, and Tandem asks a decision model to confirm if something's done before waking Skydive.

[Set up the AI finish check →](docs/how-it-works.md#optional-ai-finish-check)

</td>
<td width="50%">
  <a href="docs/assets/openrouter-check.webp"><picture><source media="(prefers-reduced-motion: reduce)" srcset="docs/assets/openrouter-check.png" /><img src="docs/assets/openrouter-check.webp" alt="Tandem’s AI finish check enabled with the condition ‘the test summary has printed’" width="100%" /></picture></a>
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

Tandem also includes a built-in **Text to speech** tab so Skydive can speak updates out loud using your Mac’s system voices.

Tandem runs locally on your Mac. Data is never sent elsewhere, unless if you enable the Decision Model feature, where you supply an inference endpoint and an API key.

## Installation

Tandem runs on macOS 14 or later and works with Skydive in the ChatGPT Mac app.

### Homebrew (recommended)

```sh
brew install sayinkoAI/tap/tandem
tandem
```

### Build from source

Building from source requires Xcode or Apple’s Command Line Tools with Swift 6 and the macOS 26 SDK or later; the built app runs on macOS 14+.

```sh
git clone https://github.com/sayinkoAI/tandem.git
cd tandem
sh Scripts/make-release-cert.sh  # First source build on this Mac only
make install
open /Applications/Tandem.app
```

Follow the [first-run checklist](docs/getting-started.md#first-run) to enable Accessibility so Tandem can deliver wake notes. Screen Recording is needed for window watching support.

Tandem is being released as an experimental repo. Code is provided as is. 

---

[Setup](docs/getting-started.md) · [How it works and privacy](docs/how-it-works.md) · [Development](docs/development.md) · [MIT license](LICENSE)

🐦 Made by [Sayinko AI](https://sayinko.ai) · Not affiliated with OpenAI.
