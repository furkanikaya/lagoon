<div align="center">

# Lagoon

**A liquid-glass Dynamic Island for Claude Code on your MacBook notch.**

See what every Claude Code session is doing, and which one needs you, without leaving the app you're in.

![macOS 26+](https://img.shields.io/badge/macOS-26%2B-black?logo=apple)
![Swift](https://img.shields.io/badge/Swift-SwiftUI-orange?logo=swift)
![License: MIT](https://img.shields.io/badge/License-MIT-teal)
![Local only](https://img.shields.io/badge/data-100%25%20local-2ea44f)

<img src="docs/images/open.png" alt="Lagoon open under the MacBook notch: one line per Claude Code project, the one with a question on top" width="640">

**[▶ Watch the 30-second demo](docs/lagoon-demo.mp4)**

</div>

---

## Why Lagoon?

Claude Code works on its own, but you keep switching back to check. *Is it done? Is it waiting for me?*

Lagoon answers that in the notch. Glance up for the status, point at it for the details.

## What you see

**Closed**, a glyph sums up all your sessions, and a thin line of light under the notch fills up as Claude gets through its tasks. It breathes yellow when Claude is waiting for your answer.

| Working | Waiting for your answer | Done |
| --- | --- | --- |
| ![Working, light line at two fifths](docs/images/closed.png) | ![Question, yellow line](docs/images/closed-question.png) | ![Done, no line](docs/images/closed-done.png) |

| Glyph | Meaning |
| --- | --- |
| Dancing orange bars | Claude is working |
| Yellow question mark | Claude asked you something |
| Yellow hand | Quiet mid-turn for 90 seconds: a long command, or an approval waiting for you |
| Green check | Done, your turn |
| Moon | Idle |

**Open**, every project is one line: its name, one sentence about what's going on, and the time. Questions and running work are on top, finished projects at the bottom. The line under your pointer opens up and adds task progress and context use.

![A finished project with its context filling up and the Compact button](docs/images/open-compact.png)

**When something happens**, the island tells you by itself:

| Claude is done | Claude has a question |
| --- | --- |
| ![Done notice](docs/images/done.png) | ![Question notice](docs/images/question.png) |

## New in version 2

- One list instead of pages of cards. No swiping, everything is visible at once.
- One sentence per project instead of charts and labels.
- Running work on top, finished projects at the bottom.
- A line of light under the closed notch shows task progress.
- Claude's actual question shows up in the island.
- Click a project to bring up the app it runs in.
- **Compact** only appears once the context is 60% full.
- Old chats no longer show up as recently finished.

## Installation on macOS

### Requirements

- A Mac with Apple silicon and macOS 26 (Tahoe) or later. Liquid glass needs it.
- A MacBook with a notch is recommended. On other displays Lagoon draws a virtual island in the middle of the menu bar.
- Xcode Command Line Tools (`xcode-select --install`). Full Xcode is **not** required.

### Build from source

```bash
git clone https://github.com/furkanikaya/lagoon.git
cd lagoon/macos
./build.sh
open build/Lagoon.app
```

To keep it around, move the app into Applications:

```bash
mv build/Lagoon.app /Applications/
```

> The app is ad-hoc signed. If macOS blocks the first launch, open **System Settings › Privacy & Security** and click **Open Anyway**.

### Start automatically

Right-click the island and enable **Start at login**. Lagoon then runs quietly in the background and only shows itself while Claude is running.

## Windows (early version)

The Windows app shows the same island as a black pill at the top center of the main screen. **It has not been tested on a real PC yet.** If something is off, please open an issue.

You need Windows 10 or 11 and the [.NET 10 SDK](https://dotnet.microsoft.com/download).

```bat
git clone https://github.com/furkanikaya/lagoon.git
cd lagoon\windows
build.cmd
dist\Lagoon.exe
```

`build.cmd` runs the tests first, then builds a single `Lagoon.exe` that also runs on PCs without .NET. On ARM, use `build.cmd win-arm64`. To see it with sample projects, run `dist\Lagoon.exe --demo`.

What's different from the Mac:

- No liquid glass; the island is plain black with a soft highlight.
- Instead of the yellow hand, a yellow pause sign means Claude has gone quiet.
- The pill covers a small part of the window below it. It hides while a full-screen app is in front.
- A Claude CLI installed with npm only counts as running while a session is active.

## Usage

| Action | What happens |
| --- | --- |
| Point at the notch | The island opens |
| Move away | It closes instantly |
| Point at a project | Its line opens |
| Click a project | Its app comes to the front |
| Click **Compact** | Copies `/compact` and brings up the app. Paste it and press Return |
| Right-click | Show in Finder (Explorer) · 5-hour limit reset · Context window size · Start at login · Quit |

The island shows up while Claude (desktop app or CLI) is running and fades away when it quits.

## How it works

Claude Code writes every session as a JSONL transcript under `~/.claude/projects/`, and this holds for the desktop app as well as the CLI. Every 1.5 seconds, Lagoon reads the end of recent transcripts and works out what each session is doing. It shows up to five projects that were active in the last 45 minutes:

- **Context usage** from the token counts of the latest response (input + cache read + cache write)
- **The sentence** from the current task, or the latest tool call if there is no task list
- **Task progress** from Claude's plan/todo tool calls
- **Status** from the last event and how long ago it was

**Limits.** When you hit a plan limit, Claude records the exact reset time in the transcript, and the open island shows it in red beside the camera. Before that, the right-click menu has an estimate for the 5-hour window.

Lagoon makes no network calls and needs no API key or account. If you use a custom config directory, it respects `CLAUDE_CONFIG_DIR`.

## Project layout

```
macos/
  Sources/
    App.swift         Window, notch geometry, hover, menu, Claude lifecycle
    Model.swift       Transcript parser and session store
    Resets.swift      Limit reset times (exact when hit, 5-hour estimate otherwise)
    IslandView.swift  SwiftUI island, rows and animations
    Demo.swift        Fictional sessions for the screenshots and the video
    Video.swift       Renders the demo video
  build.sh            Compiles and packages Lagoon.app with swiftc
windows/
  Lagoon/
    Core/             Transcript parser, session store, limits and layout rules
    UI/               WPF window, drawing and animations
  Tests/              Checks for everything in Core
  build.cmd           Runs the tests and builds Lagoon.exe
docs/                 Screenshots and the demo video
```

Regenerate the screenshots with:

```bash
./macos/build/Lagoon.app/Contents/MacOS/Lagoon --screenshots docs/images
```

## Known limitations

- **A click opens the app, not the exact chat.** If several chats are open, pick the right one yourself.
- **Compact is semi-automatic.** Claude has no external API for `/compact`, so you paste the command yourself. Make sure the right chat is open first.
- **The yellow hand is a guess.** A long-running command and a pending approval look the same from the transcript.
- **The 5-hour reset is an estimate** until you hit the limit. Messages sent from claude.ai on the web or phone aren't on your Mac, so it can be off. The weekly reset is only known once that limit is reached.
- **The context window size is inferred.** Nothing on disk records the window size, so Lagoon assumes 200K, then 400K once a session passes 200K, then 1M past 400K. Set your real size from the right-click menu.

## Roadmap

- [ ] Signed and notarized release + Homebrew cask
- [ ] Jump straight to the right chat

## Contributing

Issues and pull requests are welcome. To try a change, rebuild with `./macos/build.sh` (or `windows\build.cmd`) and relaunch the app. Both apps follow the same rules for status and order, so please change them together.

## License

[MIT](LICENSE)

---

<sub>Lagoon is an independent open-source project and is not affiliated with or endorsed by Anthropic. "Claude" and "Claude Code" are trademarks of Anthropic.</sub>
