<div align="center">

# Lagoon

**A liquid-glass Dynamic Island for Claude Code on your MacBook notch.**

See every running Claude Code session at a glance (what it's doing, how far along its tasks are and how full its context is) without leaving the app you're in.

![macOS 26+](https://img.shields.io/badge/macOS-26%2B-black?logo=apple)
![Swift](https://img.shields.io/badge/Swift-SwiftUI-orange?logo=swift)
![License: MIT](https://img.shields.io/badge/License-MIT-teal)
![Local only](https://img.shields.io/badge/data-100%25%20local-2ea44f)

<img src="docs/images/expanded.png" alt="Lagoon expanded under the MacBook notch, showing two Claude Code sessions side by side" width="760">

**[▶ Watch the 36-second demo](docs/lagoon-demo.mp4)**

</div>

---

## Why Lagoon?

Claude Code is great at working on its own, but you end up alt-tabbing back to check on it. *Is it still running? Is it waiting for me? How much context is left?* With two or three sessions running, that turns into a lot of checking.

Lagoon puts the answers into the notch. Glance up to see the status, hover to see the details, and swipe to move between sessions.

## Features

- **Lives in the notch.** When collapsed it is a slim black island around the camera: Claude's mark on the left, a live status glyph on the right.
- **Hover to expand.** The island opens with a springy liquid animation and closes the moment your pointer leaves.
- **Two sessions per view.** With 2+ sessions, cards appear in pairs. Swipe with two fingers on the trackpad (or drag) to page between them.
- **Readable at a glance:**
  - **Environment name** (project folder › subfolder) with the chat title below it
  - **Context ring** in the corner, shading from green to yellow to red as the context window fills
  - **What it's doing now** in plain words: *Editing CartSummary.tsx*, *Running command*, *Asking you*
  - **Prompt timing**: *Running for 4m 11s*, or *Took 7m 40s · 3m ago*
  - **Minutes per prompt**: a small bar chart of the last 8 prompts with each one's duration, the current prompt highlighted and a dashed line for the average
  - **Task progress** from Claude's plan: *2 of 5 tasks done*, plus the current task
- **Limit reset times beside the camera.** Left of the camera: when your 5-hour window resets (`5h ↻ ~16:00`, estimated from local activity). Once a limit is hit, the exact reset time from Claude shows in red, for the 5-hour or the weekly limit.
- **Finish celebration.** When a session finishes, the island wobbles like jelly, a glass glint sweeps across it, and it shows ✓ *Done* with the project name.
- **One-click Compact.** Copies `/compact` and brings Claude to the front so you can paste it.
- **Follows Claude.** The island appears when Claude (desktop app or CLI) is running and fades away when it quits.
- **Private by design.** Lagoon only reads Claude Code's local transcript files. Nothing leaves your Mac.

## Screenshots

| Collapsed | Session finished |
| --- | --- |
| ![Collapsed island with status glyph](docs/images/collapsed.png) | ![Finish celebration](docs/images/finished.png) |

**Swipe to the next pair of sessions:**

![Second page of sessions](docs/images/expanded-page-2.png)

### Status glyph

| Glyph | Meaning |
| --- | --- |
| Dancing orange bars | Claude is working |
| Green check | Turn finished, it's your turn |
| Yellow hand | No activity for 90s+ mid-turn: likely waiting for your approval or an answer |
| Moon | Idle |

## Installation

### Requirements

- macOS 26 (Tahoe) or later. Liquid glass needs it.
- A MacBook with a notch is recommended. On other displays Lagoon draws a virtual island in the middle of the menu bar.
- Xcode Command Line Tools (`xcode-select --install`). Full Xcode is **not** required.

### Build from source

```bash
git clone https://github.com/furkanikaya/lagoon.git
cd lagoon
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

## Usage

| Action | What happens |
| --- | --- |
| Move the pointer into the notch | Island expands |
| Move the pointer away | Island collapses instantly |
| Two-finger swipe / drag / scroll wheel | Page between session pairs |
| **Compact** button | Copies `/compact` and focuses Claude. Paste with ⌘V and press Return |
| Hover the context ring | Exact token counts |
| Right-click the island | Open project folder · Context limit (Auto / 200K / 400K / 1M) · Start at login · Quit |

## How it works

Claude Code writes every session as a JSONL transcript under `~/.claude/projects/`, and this holds for the desktop app as well as the CLI. Every 1.5 seconds, Lagoon reads the tail of the transcripts that changed in the last 45 minutes and works out:

- **Context usage** from the token counts of the latest response (input + cache read + cache write)
- **Current activity** from the latest tool call
- **Task progress** from Claude's plan/todo tool calls
- **Prompt durations** from the time between each prompt and the last event of its turn
- **Status** from the last event and how recently the file changed

**Limit reset times** come from the same files. When a limit is hit, Claude records the exact reset time in the transcript. Before that, Lagoon estimates the 5-hour window: it opens with your first message after the previous window ended (rounded down to the hour) and closes five hours later.

Lagoon makes no network calls and needs no API key or account. If you use a custom config directory, it respects `CLAUDE_CONFIG_DIR`.

## Project layout

```
Sources/
  App.swift         Window, notch geometry, hover, swipe, menu, Claude lifecycle
  Model.swift       Transcript parser and session store
  Resets.swift      Limit reset times (exact when hit, 5-hour estimate otherwise)
  IslandView.swift  SwiftUI island, cards, charts and animations
  Demo.swift        Fictional sessions used to render the README screenshots
build.sh            Compiles and packages Lagoon.app with swiftc
```

Regenerate the screenshots with:

```bash
./build/Lagoon.app/Contents/MacOS/Lagoon --screenshots docs/images
```

## Known limitations

- **Compact is semi-automatic.** Claude has no external API for `/compact`, so you paste the command yourself. Make sure the right chat is open first.
- **"Waiting" is a guess.** A long-running command and a pending approval look the same from the transcript.
- **The 5-hour reset is an estimate** until a limit is actually hit. Messages sent from claude.ai on the web or phone count toward the same limit but aren't on your Mac, so the estimate can be off. The weekly reset only appears once the weekly limit is reached.
- **The context limit is inferred.** Nothing on disk records the window size, so Lagoon assumes 200K, then 400K once a session passes 200K, then 1M past 400K. Set your real size from the right-click menu.

## Roadmap

- [ ] Signed and notarized release + Homebrew cask
- [ ] Click a card to jump to that session
- [ ] Optional sound / notification on finish
- [ ] Settings window (active window, sizes, colors)

## Contributing

Issues and pull requests are welcome. To try a change, rebuild with `./build.sh` and relaunch the app.

## License

[MIT](LICENSE)

---

<sub>Lagoon is an independent open-source project and is not affiliated with or endorsed by Anthropic. "Claude" and "Claude Code" are trademarks of Anthropic.</sub>
