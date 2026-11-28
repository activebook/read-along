# ReadAlong

> A timeline-aware local PDF reader for macOS: **the page is the canvas, the audio is the voiceover.**

ReadAlong is a **native macOS application** built in Swift using exclusively Apple system frameworks (`PDFKit`, `Vision`, `AVFoundation`, `CryptoKit`) with zero third-party dependencies. It brings a PDF issue/book and its corresponding narration audio into a single distraction-free window: read original print typography without reflow while controlling article-indexed audio from a sleek 40px bottom bar.

- **100% Local & Offline**: Zero network requests, no accounts, no telemetry—your files stay on your Mac.
- **Original PDF Rendering**: Never reflows or re-typesets pages (`PDFView` native rendering).
- **Publication-Agnostic**: Works with any PDF + audio bundle—embedded PDF outlines, selectable contents pages, scanned image-only PDFs (via offline Vision OCR), or manual article anchors.

## Why ReadAlong?

Reading periodicals or long-form documents alongside narration typically splits across two separate apps—switching windows, fighting keyboard focus, and hunting through dozens of MP3s to find the matching track.

| Workflow | Two Separate Apps | ReadAlong |
|---|---|---|
| Windows | 2 (PDF viewer + media player) | 1 unified window |
| `Space` bar | Must refocus player window | Always toggles audio (never scrolls the PDF) |
| Jump to an article | Manually locate audio track + page | Click once in Articles drawer (`⌘K`) |
| Resume reading | Page and audio progress saved separately | Restored together per issue |

## Key Features

- **Flexible Import (`IMP-01`–`IMP-12`)**: Drag and drop PDFs, audio files (`mp3`, `m4a`, `m4b`, `aac`, `wav`, `aiff`, `caf`), or nested folders. Supports importing the PDF first and adding audio later, with a choice between copying into the library or referencing files in place.
- **Hierarchical Contents Extraction (`SRC-01`–`SRC-07`)**: Automatically extracts articles from PDF outlines, selectable contents-page text layers, or offline Apple Vision OCR (with progress display, skip button, and manual page-range fallback).
- **Section-Scoped Pairing Engine (`PAIR-01`–`PAIR-10`)**: Normalizes section titles (customizable aliases in Settings), aligns articles and tracks within each section via order-preserving dynamic programming, and lets you review/adjust pairings once by clicking badges, dragging tracks, shifting page offsets, or pressing `⌘P` while reading.
- **Independent Page & Audio Synchronization (`LINK-01`–`LINK-06`)**: Turning PDF pages never interrupts playback; scrubbing audio never jumps pages; explicit article jumps align both; a subtle accent dot lets you return to the playing article with one click (`⌘J`).
- **Focused UI (`UI-01`–`UI-06`)**: Auto-hiding 40px control bar during playback, floating 300px article drawer (`⌘K`), pitch-preserved `0.5×–2.0×` playback speed, and full Settings window (`⌘,`).

## Keyboard Shortcuts

| Shortcut | Action |
|---|---|
| `Space` | Play / Pause (never scrolls the page) |
| `←` / `→`, `PageUp` / `PageDown` | Previous / Next PDF page (audio keeps playing) |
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

## Build, Run & Test

Requires **macOS 14+** and **Swift 6.0+** (Xcode 16+ / Swift toolchain).

```sh
# Run the full test suite (Swift 6 strict concurrency)
make test

# Build release binaries (ReadAlong, readalong-cli, ReadAlongCore)
make build

# Package build/ReadAlong.app and launch it
make run
```

### Headless CLI (`readalong-cli`)

`readalong-cli` shares the exact same library format and `READALONG_TEST_ROOT` override as the macOS app:

```sh
swift run readalong-cli import /path/to/issue-folder [--reference]
swift run readalong-cli list
swift run readalong-cli show <issue-id>
swift run readalong-cli delete <issue-id>
```

## Documentation

| Document | Purpose |
|---|---|
| [AGENT.md](AGENT.md) | Architectural boundaries, hard constraints (`R1`–`R13`), and engineering rules |
| [docs/DESIGN.md](docs/DESIGN.md) | Product goals, UX principles, layout specs, states, and visual palette |
| [docs/SPEC.md](docs/SPEC.md) | Functional requirements (`IMP`, `SRC`, `PAIR`, `READ`, `AUD`, `LINK`, `UI`, `NFR`) and JSON contracts |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | System framework choices, module boundaries, concurrency model, and risk log |
| [docs/DECISIONS.md](docs/DECISIONS.md) | Architecture Decision Records (`ADR-001`–`ADR-009`) |
| [docs/SAMPLE-ANALYSIS.md](docs/SAMPLE-ANALYSIS.md) | Empirical findings from real multi-format PDF + audio issues |
