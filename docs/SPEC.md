# Functional Specification

Status: v1.0 · 2026-11-26. Requirements are tracked by ID below; interaction details live in [DESIGN.md](DESIGN.md) and empirical measurements in [SAMPLE-ANALYSIS.md](SAMPLE-ANALYSIS.md). Target platform: native macOS (`macOS 14+`).

## 1. Scope

Defines ReadAlong's observable behavior, data schemas, pairing algorithm, keyboard contract, and non-functional guarantees. Technical module architecture is documented in [ARCHITECTURE.md](ARCHITECTURE.md).

## 2. Glossary

| Term | Definition |
|---|---|
| Issue | One imported unit: a single PDF plus zero or more audio tracks |
| Article | A logical unit within an issue with an optional page start and optional audio anchor |
| Section | Top-level grouping category (used for drawer grouping and scoped pairing) |
| Column | Named recurring feature/byline above an article title, acting as a strong title anchor |
| Marker / Anchor | Starting coordinate along one dimension: physical page number or track + second offset |
| Descriptor | Short summary phrase printed next to a page number on a contents page |
| Contents Page | Table-of-contents page(s) inside the PDF, whose location varies by issue |
| Text Layer | Embedded character data readable by PDFKit (absent in rasterized image-only PDFs) |
| Manifest | `manifest.json` describing an issue's PDF, audio tracks, and articles—the sole bridge between pages and audio |

## 3. Functional Requirements

### 3.1 Import (`IMP`)

| ID | Requirement | Acceptance Criteria |
|---|---|---|
| IMP-01 | Import PDFs, audio files, or folders via drag-and-drop or file chooser | Dropping a folder with 1 PDF and multiple audio files yields 1 issue |
| IMP-02 | Two-step import: import PDF first, add or replace audio later | Control bar hides when no audio is present; adding audio merges seamlessly |
| IMP-03 | One PDF per issue | Dropping multiple PDFs prompts the user to pick one rather than merging |
| IMP-04 | Supported audio formats: `mp3`, `m4a`, `m4b`, `aac`, `wav`, `aiff`, `caf` | Unsupported files are skipped and reported via a non-blocking notice |
| IMP-05 | Default issue ID derived from PDF SHA-256; title derived from filename and editable | Renaming updates Library and window title immediately |
| IMP-06 | Configurable import mode: Copy into library (default) or Reference original path | Copy mode preserves read-only source files untouched |
| IMP-07 | Compute SHA-256 for every imported PDF and audio file | Modified files on disk are detected when opening the issue |
| IMP-08 | PDF-only import works without audio | Opens directly into Reading view without forcing Pairing Review |
| IMP-09 | Parse audio filenames into track number, section, and title using configurable regex | Unparseable files (e.g. `068.mp3`) still import without failing |
| IMP-10 | Sort audio tracks by track number, then title and filename | Playback order matches track sequence |
| IMP-11 | Run all import work off the main thread with progress and cancellation | Cancelling mid-import leaves zero partial directories in the library |
| IMP-12 | Surface clear feedback for errors, partial imports, and ignored files | Alerts and notices report actionable diagnostics |

Default filename rule (`FilenameRule.standard`): `^(\d{1,4})\s*(?:[-_.]+\s*)?(.*?)\s+-\s+(.+?)(?:\s*-[0-9A-Fa-f]{8,})?$`, extracting track number, section, and title while ignoring trailing content hashes.

### 3.2 Article Sources (`SRC`)

| ID | Requirement | Acceptance Criteria |
|---|---|---|
| SRC-01 | Source hierarchy: 1. PDF outline → 2. Contents text layer → 3. Contents OCR → 4. Manual | Both text-layer and image-only PDFs yield article candidates |
| SRC-02 | Dynamically locate contents pages within leading pages | Detects contents regardless of exact page index across issues |
| SRC-03 | Allow manual page specification or skipping when auto-detection fails | Skipping opens reader cleanly; manual page extraction works anytime |
| SRC-04 | Parse contents lines into `(section, page, descriptor)` in column reading order | Handles multi-column layouts and filters headers/footers |
| SRC-05 | Run Vision OCR strictly on contents pages once during import | Never triggers OCR during reading |
| SRC-06 | Extract only section headings and page numbers from OCR; prefer audio titles | Protects display titles from OCR character typos or truncation |
| SRC-07 | Execute OCR asynchronously with progress and a Skip button | UI stays responsive throughout OCR |

### 3.3 Pairing (`PAIR`)

| ID | Requirement | Acceptance Criteria |
|---|---|---|
| PAIR-01 | Map one audio file per article (primary) or explicit offsets within a file | Multiple articles can share one file or each own a dedicated file |
| PAIR-02 | Run deterministic §5 algorithm producing matched, unmatched entries, and unassigned audio | Identical inputs always yield identical outputs |
| PAIR-03 | Section-grouped Pairing Review with click confirmation, dropdown linking, drag-and-drop, and ignore | Articles and tracks can be freely linked, unlinked, or ignored |
| PAIR-04 | Single shortcut (`⌘P`) sets current page as active article's start page | Immediately enables page jumps and updates derived end bounds |
| PAIR-05 | Create manual articles at current page (`⇧⌘N`) | New article enters reading order and updates adjacent page ranges |
| PAIR-06 | Offset markers within a single track (model support) | `AudioAnchor(audioId, sec)` supports arbitrary start times |
| PAIR-07 | Configurable section normalization and aliases | `&` equals `and`; user aliases map arbitrary variants together |
| PAIR-08 | Persisted confirmations prevent re-prompting on reopen | Restarting the app opens confirmed issues straight into Reading |
| PAIR-09 | Detect changed files, back up `manifest.json` (`manifest.backup.json`), and preserve user edits | Confirmed articles (`confirmedBy == .user`) are never overwritten |
| PAIR-10 | Skip Pairing Review and revisit anytime (`Review Pairing…`) | Accessible from both the Library menu and File menu |

### 3.4 Reading (`READ`)

| ID | Requirement | Acceptance Criteria |
|---|---|---|
| READ-01 | Render at native HiDPI resolution with Fit Width (default), Fit Page, and 50%–300% custom zoom | Sharp vector text; crisp page scaling |
| READ-02 | Navigate pages with `←`/`→`, `PageUp`/`PageDown`, `⌘G`, and drawer jumps | Clamped strictly to `1...pageCount` |
| READ-03 | Persist and restore last viewed page per issue | Restored automatically across restarts |
| READ-04 | Allow native text selection and copy on PDFs with a text layer | Selecting text never triggers playback or page turns |
| READ-05 | Preserve current page during window resize | Layout reflow restores active page automatically |
| READ-06 | Display the currently playing article in the control bar | Updates live as audio advances across tracks or intra-track anchors |
| READ-07 | Virtualized/on-demand rendering via `PDFView` | Smooth scrolling on 100+ page documents |

### 3.5 Audio (`AUD`)

| ID | Requirement | Acceptance Criteria |
|---|---|---|
| AUD-01 | `Space` toggles play/pause unless focus is in a text input | Never scrolls the PDF viewport |
| AUD-02 | Interactive progress slider seeks audio without changing pages | Smooth dragging and single-click seeking |
| AUD-03 | Playback speed `0.5×–2.0×` in `0.1` increments, persisted globally, pitch-preserved | Uses `AVPlayerItem.audioTimePitchAlgorithm = .timeDomain` |
| AUD-04 | Skip backward / forward 10 seconds (`⌘←` / `⌘→`) | Clamped safely to `[0, duration]` |
| AUD-05 | Previous / Next article (`⇧⌘←` / `⇧⌘→`) | Jumps both audio and start page simultaneously |
| AUD-06 | Restore saved audio track and offset on open without auto-playing | Restored alongside page position |
| AUD-07 | Automatically advance to next playable article at track end; stop after final article | Never wraps around or jumps to another issue |

### 3.6 Synchronization (`LINK`)

| ID | Rule |
|---|---|
| LINK-01 | Turning or scrolling pages never seeks audio |
| LINK-02 | Scrubbing or skipping audio never turns pages |
| LINK-03 | Article jumps (Previous/Next Article, clicking in drawer) align both page and audio |
| LINK-04 | Continuous playback advancing across articles keeps the page unchanged by default (toggleable in Settings) |
| LINK-05 | When the current page is outside the playing article's page range, show an indicator; clicking returns to the last-viewed page in that article |
| LINK-06 | Jumping to an article without a start page starts audio only and prompts to press `⌘P` |

### 3.7 User Interface (`UI`)

| ID | Requirement | Acceptance Criteria |
|---|---|---|
| UI-01 | Reading canvas occupies ≥ 90% of window area when control bar is visible | Verified at 1280×800 and 2560×1440 |
| UI-02 | Control bar height is 40px | Constant fixed height |
| UI-03 | Control bar auto-hides after idle pointer delay during playback; restores on hover/pause | Configurable in Settings |
| UI-04 | Article drawer floats over the left edge (`width ≤ 320px`) without resizing the canvas | Instant open/close via `⌘K` / `Esc` |
| UI-05 | Full-screen support with system title bar auto-hide | `⌃⌘F` |
| UI-06 | All core actions and shortcuts discoverable in menu bar | Standard macOS menus |

## 4. Data Contracts

### 4.1 Library Layout

```
~/Documents/ReadAlong/           # Configurable or overridden via READALONG_TEST_ROOT
  <issue-id>/                    # issue-<first 12 hex chars of PDF SHA-256>
    manifest.json
    manifest.backup.json         # Created automatically before integrity reconciliation
    contents.json                # Cached text lines & extracted entries
    <original-filename>.pdf      # Present when copied on import
    audio/
      <track-files>              # Present when copied on import
```

In Reference mode (`copyOnImport = false`), asset locations store absolute file paths (`"isReferenced": true`) and files remain untouched in their original directories.

### 4.2 `manifest.json` Schema (v1)

- **Start anchors only**: `pageEnd` is derived from the next visible article's `pageStart - 1` (or `pdf.pageCount`), and `audioEnd` from the next visible article in the same track (or `durationSec`).
- **Independent dimensions**: Page order and audio order can differ freely.
- **`releasedAudioIDs`**: Tracks explicitly unlinked by the user so re-builds never re-attach them automatically.
- **`schemaVersion`**: Must equal `1`; unsupported versions fail safely with `ReadAlongError.unsupportedSchema` without corrupting data.

### 4.3 Application State (`state.json`)

Stored at `~/Library/Application Support/ReadAlong/state.json`:
- `recentIssueID`: Last opened issue ID.
- `progress`: Map of `issueID -> { issueID, page, audioID, audioSec, updatedAt }`.
- `settings`: `copyOnImport`, `playbackRate`, `zoomMode`, `contentsKeywords`, `filenamePattern`, `sectionAliases`, `autoHideBar`, `autoHideBarSeconds`, `autoTurnPage`.
- **Persistence**: Atomic file replacement (`Data.write(..., options: .atomic)`), throttled every 1 second during playback and flushed immediately on page turns, pause, issue close, and app termination. Corrupted `state.json` files are backed up to `state.corrupted.json` with a user-visible notice.

## 5. Pairing Algorithm

1. **Normalize & Group by Section**: Fold case, diacritics, width, and punctuation; convert `&` to `and`; apply `Settings.sectionAliases`. Pair strictly within identical normalized section keys.
2. **Unsectioned Guard**: Items with `section == nil` pair only when `TextSimilarity.score >= titleSimilarity` (`0.60`), never purely by sequence order.
3. **Score Matrix**: `score = 0.40 * textSimilarity + 0.60 * relativePositionPrior`.
4. **Monotonic Alignment**: Dynamic programming finds the maximum-weight order-preserving 1-to-1 matching (`minPairScore = 0.45`, `skipPenalty = 0.05`).
5. **Confidence Classification**:
   - `similarity >= 0.90` -> `.title`, `confirmedBy = .auto`
   - `0.60 <= similarity < 0.90` -> `.title`, `confirmedBy = nil` (Suggested)
   - `< 0.60` (within named section) -> `.order`, `confirmedBy = nil` (By order)
6. **Preservation**: Any article with `confirmedBy == .user` is pinned across future rebuilds.

## 6. Non-Functional Requirements

| ID | Requirement |
|---|---|
| NFR-01 | Zero network requests at runtime |
| NFR-02 | Writes strictly restricted to Library and Application Support directories |
| NFR-03 | Responsive startup, page rendering, and seeking on Intel & Apple Silicon Macs |
| NFR-04 | Resilient JSON handling: corrupted state backs up cleanly instead of crashing or overwriting silently |
| NFR-05 | Zero publication-specific strings, hardcoded pages, or usernames in code/defaults |
| NFR-06 | Zero WebViews or remote content |
| NFR-07 | Single self-contained macOS process; no background daemons |
| NFR-08 | Zero third-party dependencies |
| NFR-09 | Non-blocking main actor; all heavy I/O, hashing, and Vision OCR run on detached tasks |
| NFR-10 | Strict path hygiene even when running non-sandboxed |
