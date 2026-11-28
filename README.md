<div align="center">
  <img src="Support/AppIcon.png" alt="ReadAlong app icon" width="112" />
  <h1>ReadAlong</h1>
  <p><strong>The page is the canvas. The audio is the voiceover.</strong></p>
  <p>
    <img src="https://img.shields.io/badge/platform-macOS%2014%2B-111827?style=flat-square" alt="macOS 14+" />
    <img src="https://img.shields.io/badge/privacy-100%25%20Offline-0f766e?style=flat-square" alt="100% Offline" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-2563eb?style=flat-square" alt="MIT License" /></a>
  </p>
</div>

ReadAlong is a native macOS reader designed for magazines, newspapers, journals, and books that come with companion narration audio. It brings your PDF pages and article-level audio tracks together inside one calm, distraction-free window—keeping original print typography intact while giving you effortless control over playback.

![ReadAlong reading view](docs/assets/mock-reading-state.png)

## Why ReadAlong?

Reading a long-form publication alongside narrated audio usually means juggling two separate apps—switching windows, losing keyboard focus, and hunting through folders of audio files to find the right track. ReadAlong unifies the experience without getting in the way of the page.

| Workflow | Two Separate Apps | ReadAlong |
|---|---|---|
| **Workspace** | PDF viewer + media player | One focused window |
| **`Space` bar** | Scrolls the page or requires refocusing | Always plays or pauses audio |
| **Jumping to an article** | Find the page and hunt for the track | One click in the Articles drawer (`⌘K`) |
| **Resuming later** | Track page and timestamp separately | Restores page and audio position together |

## Highlights

- **Original Print Fidelity**: Pages render cleanly as designed—multi-column layouts, charts, and typography stay untouched without jarring text reflow.
- **Smart Import & Pairing**: Drop in a PDF, audio files (`mp3`, `m4a`, `m4b`, `aac`, `wav`, `aiff`, `caf`), or an entire folder. ReadAlong discovers articles from outlines, selectable contents pages, or scanned contents images, pairs them with your audio tracks, and lets you fine-tune anything visually.
- **Independent Page & Audio Flow**: Flip through pages freely without interrupting narration, or scrub audio without losing your place. Jump back to the currently playing article anytime with `⌘J`.
- **Calm, Distraction-Free Design**: An auto-hiding bottom bar keeps playback, speed (`0.5×–2.0×`), and progress at your fingertips while leaving nearly the entire window to the page.
- **Private & 100% Offline**: No accounts, no cloud sync, and no telemetry—your library stays completely local on your Mac.

## Getting Started

Requires **macOS 14+** and Xcode / Swift command-line tools.

```sh
git clone https://github.com/activebook/read-along.git
cd read-along
make run
```

1. **Import**: Drag and drop a PDF and its audio files (or an issue folder) anywhere onto the window, or press `⌘O`.
2. **Review**: Confirm or adjust suggested article-to-track pairings if needed, then start reading.
3. **Read & Listen**: Press `Space` to play or pause, use `←` / `→` to turn pages, and open the Articles drawer anytime with `⌘K`.

## Keyboard Shortcuts

| Shortcut | Action |
|---|---|
| `Space` | Play / Pause audio |
| `←` / `→`, `PageUp` / `PageDown` | Previous / Next page |
| `⌘G` | Go to page |
| `⌘←` / `⌘→` | Rewind / Forward 10 seconds |
| `⇧⌘←` / `⇧⌘→` | Previous / Next article with audio |
| `⌘J` | Return to the currently playing article's page |
| `⌘K` / `Esc` | Toggle / Close the Articles drawer |
| `⌘P` | Set the current page as the active article's start page |
| `⇧⌘N` | Create a new article on the current page |
| `⌘=` / `⌘-` / `⌘0` / `⌘9` | Zoom In / Zoom Out / Fit Width / Fit Page |
| `⌘O` / `⇧⌘O` | Import PDF or Audio / Add Audio to current issue |
| `⇧⌘L` | Back to Library |
| `⌘,` | Open Settings |

## Documentation

Looking to build from source, run the headless CLI, or explore the internals?

- [Development & CLI Guide](docs/DEVELOPMENT.md) — Build targets, tests, app bundling, and `readalong-cli` usage
- [Architecture](docs/ARCHITECTURE.md) — System frameworks, module boundaries, and concurrency model
- [Design](docs/DESIGN.md) — Interaction principles, layout specs, and visual system
- [Specification](docs/SPEC.md) — Functional requirements and manifest data schemas
- [Architecture Decisions](docs/DECISIONS.md) — Key engineering ADRs

## License

ReadAlong is released under the [MIT License](LICENSE).
