# Product & Interaction Design

Status: v1.0 · 2026-11-26 · Decision log in [DECISIONS.md](DECISIONS.md), empirical basis in [SAMPLE-ANALYSIS.md](SAMPLE-ANALYSIS.md)

## 1. Problem Statement

When reading periodicals or books paired with audio narration, readers usually split their workflow across two applications: a PDF viewer and a media player. Switching windows, losing keyboard focus, and hunting through dozens of audio files breaks concentration. ReadAlong treats narration audio as an integrated voiceover attached directly to the reading canvas rather than a separate window to manage.

## 2. Goals & Non-Goals

**Goals**

- **G1**: Complete read + listen workflow inside a single macOS window.
- **G2**: Never sacrifice legibility: PDF content area takes precedence over every UI chrome element.
- **G3**: Instant resume: page number and audio timestamp restore together per issue.
- **G4**: Article-indexed timeline: selecting an article aligns both page and audio track.
- **G5**: Near-zero import friction: verify pairings once, never interrupt again.

**Non-Goals**

- **N1**: No PDF reflow or EPUB conversion.
- **N2**: No TTS audio generation.
- **N3**: No accounts, cloud sync, or multi-device backend.
- **N4**: No DRM decryption.
- **N5**: No annotation or note-taking suite.
- **N6**: No word-level/sentence-level forced alignment karaoke highlighting.
- **N7**: No full-document OCR on scanned PDFs (OCR is strictly limited to contents pages).

## 3. Core User Scenarios

| Scenario | User Intent | Design Guarantee |
|---|---|---|
| S1 Deep Reading | Read and listen at the same pace | Maximum page size; playback controls never steal focus |
| S2 Review & Reference | Flip back to inspect a chart or earlier page | Audio continues uninterrupted |
| S3 Audio-Only Focus | Look away from the screen while listening | Toggle pause/resume immediately without switching windows |
| S4 Selective Jumping | Jump straight to specific articles | Reach page and track in 1–2 clicks or shortcuts |
| S5 Flexible Import | Import a new issue whose PDF and audio live in different folders | Supports importing PDF first and audio later; progress visible and skippable |

## 4. Design Principles

1. **Page First**: Every chrome element competes with reading space. New controls must justify their footprint.
2. **Audio as Voiceover**: The player is a thin edge strip along the bottom, not a heavy sidebar or floating console.
3. **Never Interrupt**: Turning pages is a reading action, not a playback command.
4. **Sync Only on Explicit Jumps**: Clicking an article or pressing Previous/Next Article moves both dimensions; scrolling or flipping pages moves only the page.
5. **Progressive Disclosure**: The article drawer remains hidden until summoned (`⌘K`).
6. **Zero-Config Defaults, Fully Editable**: Works out of the box while allowing every pairing, title, and page anchor to be corrected.
7. **Ask Once When Uncertain**: Flag sequence-inferred pairings visibly, and preserve every user correction permanently.
8. **Visible & Skippable Latency**: Any task exceeding one second displays progress and supports cancellation or skipping.

## 5. Layout Specification

Reference mockup: [assets/mock-reading-state.png](assets/mock-reading-state.png).

![Reading state mockup](assets/mock-reading-state.png)

| Region | Specification | Constraint |
|---|---|---|
| Reading Canvas | Edge-to-edge PDF view | Reading area occupies ≥ 90% of window area when control bar is visible (`UI-01`) |
| Control Bar | 40px height, bottom-docked full width | Play/Pause, active article indicator, ±10s skip, prev/next article, scrubber, clock, speed, drawer button |
| Article Drawer | Floating overlay, width ≤ 320px (300px), dark translucent backing | Never shrinks or reflows the PDF canvas; grouped by section; auto-scrolls to the current page's article on open (falling back to playing audio) and distinguishes current-page vs. playing-audio rows; closes on select, outside click, or `Esc` |
| Title Bar | Native macOS window title bar + compact toolbar | Hidden in full screen; full shortcut set visible in menu bar |

**Zoom Modes**: Fit Width (default), Fit Page, and Custom 50%–300%. When zoomed beyond the viewport, trackpad pans within the page while arrow keys turn pages.

**Control Bar Auto-Hide**: During playback, after 3 seconds (configurable) of pointer inactivity, the control bar fades out into a subtle 2px progress line. Moving the pointer, opening the drawer, scrubbing, or pausing restores it. When an issue has no audio, the control bar is hidden.

## 6. UI States

```mermaid
stateDiagram-v2
    [*] --> Library
    Library --> Importing: Drop files or folders
    Library --> ChoosingPDF: Multiple PDFs dropped
    ChoosingPDF --> Importing: Select target PDF
    Importing --> PairingReview: Audio present & unconfirmed pairings
    Importing --> Reading: No audio or already confirmed
    PairingReview --> Reading: Confirm / Skip
    Reading --> Importing: Add audio or extract contents pages
    Reading --> PairingReview: Review pairing or PDF changed on disk
```

### 6.1 Library State

When empty, presents a clear drop zone ("Drop a PDF Here") alongside "Choose Files or Folder…". When populated, lists issues with page/article/audio counts, last-read badge, saved page progress, and quick actions (Open, Review Pairing, Rename, Show in Finder, Remove from Library).

### 6.2 Importing State

Displays live stage and determinate track progress, plus **"Skip OCR for Now"** during slow scanned-PDF recognition and **"Cancel Import"** at any step. If multiple PDFs exist in a dropped folder, prompts the user to select one rather than guessing.

### 6.3 Pairing Review State

A one-time confirmation workspace grouped by section:

- **Matched / Suggested**: Shows status badge (`By order` in accent color, `Suggested` in amber, or `Confirmed`), article title, editable start page field, audio selector menu, and Ignore button. Clicking a pending badge confirms that pairing immediately.
- **Unmatched Articles**: Can be linked to any track via dropdown menu or drag-and-drop, assigned a page number, or ignored.
- **Unassigned Audio**: Listed below sections; tracks can be dragged directly onto any article row or assigned from a menu.
- **Batch Adjustments**: Includes `−1` / `+1` Page Offset buttons and **Contents Pages…** to extract from explicit page numbers.

### 6.4 Reading State

Distraction-free PDF canvas plus the 40px bottom bar.

- **Off-Article Indicator (`LINK-05`)**: When the viewed page falls outside the playing article's page range, an accent dot appears beside the bar title; clicking the title (or pressing `⌘J`) returns to the last-viewed page of the playing article without disturbing audio.
- **Missing Start Page (`LINK-06`)**: Jumping to an audio-only article plays the audio and shows a non-blocking pill reminding the user to scroll to its first page and press `⌘P`.

## 7. Interaction & Shortcuts

### 7.1 Keyboard Shortcuts

| Key | Action | Notes |
|---|---|---|
| `Space` | Play / Pause | Suspended inside text fields; never scrolls the page |
| `←` / `→`, `PageUp` / `PageDown` | Previous / Next page | Does not seek audio |
| `⌘G` | Go to Page… | Prompts for 1-based page number |
| `⌘←` / `⌘→` | Back / Forward 10 seconds | Clamped to track bounds |
| `⇧⌘←` / `⇧⌘→` | Previous / Next playable article | Aligns both page and audio |
| `⌘J` | Return to playing article | Restores page without altering audio |
| `⌘K` / `Esc` | Toggle / Close Articles drawer | `Tab` reserved for accessibility focus traversal |
| `⌘P` | Set current page as article start | Updates manifest immediately |
| `⇧⌘N` | Create new article at current page | Prompts for title |
| `⌘=` / `⌘-` / `⌘0` / `⌘9` | Zoom In / Out / Fit Width / Fit Page | — |
| `⌘O` / `⇧⌘O` | Import PDF or Audio / Add Audio | — |
| `⇧⌘L` | Back to Library | — |
| `⌃⌘F` | Toggle Full Screen | Standard macOS shortcut |
| `⌘,` | Open Settings | General, Reading & Audio, Matching |

### 7.2 Synchronization Matrix

| User Action | Audio | Page |
|---|---|---|
| Turn / scroll page | Unchanged | Moves |
| Scrub progress slider | Seeks | Unchanged |
| Previous / Next article | Jumps to article start | Jumps to start page (if set) |
| Click article in drawer | Jumps to article start | Jumps to start page (if set) |
| Click "Return to playing article" (`⌘J`) | Unchanged | Jumps to last-viewed page in article |
| Press `⌘P` | Unchanged | Unchanged (records start page) |
| Audio crosses into next article | Continues | Unchanged by default (optional setting `autoTurnPage`) |

## 8. Visual Design

| Token | Value | Usage |
|---|---|---|
| Window Background | `#1E1E1E` | Neutral dark canvas framing pages |
| Paper Reference | `#F5F1E8` | Design reference tint; PDFs render unaltered |
| Accent Color | `#8C2F39` | Play button, active progress, pending-order indicator |
| Panel Overlay | `#181818` @ 92% opacity | Ensures white text stays crisp over white PDF pages |

Typography uses native macOS system fonts, with monospaced tabular digits for clocks and zoom readouts.

## 9. Rejected Alternatives

- **Persistent Right Sidebar**: Rejected because multi-column periodicals lose too much width on 13-inch screens. Replaced with a floating drawer (`⌘K`).
- **Single-File Manual Timestamping as Primary Flow**: Rejected because real audio releases are split per article (70+ MP3s per issue).
- **Electron**: Rejected to avoid bundling Chromium alongside a Swift helper binary for offline Vision OCR.

## 10. Edge Cases & Error Handling

| Edge Case | Handling |
|---|---|
| Image-only PDF (no text layer) | Scans early pages via Vision OCR once during import; progress visible and skippable |
| Selectable-text PDF | Reads PDF text layer directly without triggering OCR |
| Varying contents page positions | Scans early pages dynamically; manual page specification available (`Contents Pages…`) |
| Misread OCR page number | Editable inline in Pairing Review or live while reading via `⌘P` |
| Unparseable audio filename | Preserved as an unassigned audio track for manual assignment |
| Mismatched article/track counts | Unmatched articles and unassigned tracks are surfaced separately; neither is dropped |
| Section spelling variations (`&` vs `and`) | Normalized automatically; custom aliases configurable in Settings |
| Systematic page offset | `−1` / `+1` batch page offset buttons in Pairing Review |
| Modified file on disk (hash mismatch) | Automatic backup (`manifest.backup.json`) and re-review preserving user-confirmed edits |
| PDF without audio | Hides bottom control bar; audio can be added anytime via `⌘O` / `⇧⌘O` |
