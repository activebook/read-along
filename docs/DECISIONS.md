# Architecture Decision Records (ADRs)

Status: v1.0 · 2026-11-26

## Decision Log

### ADR-001: Manifest-Only Association Between Pages and Audio

- **Status**: Accepted
- **Context**: Pages and audio can be linked either via real-time word/sentence forced alignment or via an article-level manifest.
- **Decision**: Associate pages and audio solely through `manifest.json` article start anchors. Do not run forced alignment or track spoken word positions.
- **Consequences**: Simple, deterministic, 100% offline, and naturally keeps page turns and audio playback independent (`LINK-01`, `LINK-02`).

---

### ADR-002: Render Original PDF Pages Without Reflow

- **Status**: Accepted
- **Context**: Converting PDFs to plain text or EPUB breaks multi-column layouts, tables, and charts.
- **Decision**: Render PDFs verbatim via `PDFKit` (`PDFView`).
- **Consequences**: Preserves print fidelity; zooming scales the entire page rather than re-wrapping text.

---

### ADR-003: Store Start Anchors Only; Derive End Bounds

- **Status**: Accepted
- **Decision**: Persist only `pageStart` and `audioStart` per article; derive `pageEnd` and `audioEnd` dynamically from the next article in each sorted dimension.
- **Consequences**: Manual anchoring (`⌘P`) requires a single keystroke per article, and adjusting one start boundary automatically updates the previous article's range.

---

### ADR-004: Plain Files + Atomic JSON Persistence

- **Status**: Accepted
- **Decision**: Store library manifests (`manifest.json`), extracted contents (`contents.json`), and application state (`state.json`) as pretty-printed, key-sorted JSON files written atomically—no SQLite or CoreData database.
- **Consequences**: Human-readable, trivially inspectable, easy to back up (`manifest.backup.json`), and clean to test.

---

### ADR-005: Native macOS Swift App Over Electron or Tauri

- **Status**: Accepted
- **Context**: Real-world PDFs include rasterized image-only scans where contents pages require macOS Vision OCR.
- **Decision**: Build a pure Swift 6 native macOS app calling `PDFKit`, `Vision`, `AVFoundation`, and `CryptoKit` directly with zero third-party dependencies.
- **Consequences**: Zero bundled browser runtime, zero IPC helper processes, small footprint, macOS-exclusive.

---

### ADR-006: Section-Scoped Alignment with Title Similarity + Order Fallback

- **Status**: Accepted (validated on empirical sample data)
- **Context**: Periodical audio tracks follow section order rather than page order, and audio filenames often name columns or themes rather than print headlines.
- **Decision**: Group both contents entries and audio tracks by normalized section title, then run order-preserving dynamic-programming alignment inside each section. Classify low-similarity matches as `.order` and require user review; forbid `.order` fallback on unsectioned tracks.
- **Consequences**: High pairing coverage even when titles diverge, while preventing false matches on unparsed/unsectioned tracks.

---

### ADR-007: Per-Article Audio Files as Primary Flow

- **Status**: Accepted
- **Decision**: Target one audio file per article as the P1 primary path while modeling intra-track time offsets (`AudioAnchor.sec`) cleanly in `Manifest` and `ReadingSession` for multi-article tracks.

---

### ADR-008: Hierarchical Extraction with OCR Strictly as Contents Fallback

- **Status**: Accepted
- **Decision**: Extract articles via `PDF Outline -> Contents Text Layer -> Contents Vision OCR -> Manual`. Run Vision OCR once at import time solely on contents pages to recover sections and page numbers while preferring cleaner audio filenames for display titles.
- **Consequences**: Avoids expensive full-book OCR while automating 70+ article anchors on scanned PDFs in seconds.

---

### ADR-009: SwiftUI Shell Hosting `NSViewRepresentable` `PDFView`

- **Status**: Accepted
- **Decision**: Implement application scenes, Settings, Library, Pairing Review, Control Bar, and Article Drawer in SwiftUI, wrapping `PDFView` via `PDFPageView` (`NSViewRepresentable`) for HiDPI rendering, scroll-area page detection, and layout resize anchoring.

## Resolved Open Questions

| ID | Question | Resolution |
|---|---|---|
| Q1 | Single-file vs per-article audio? | **Resolved**: Per-article audio files primary; `AudioAnchor.sec` supports multi-article files. |
| Q2, Q5 | Tech stack & platform? | **Resolved**: Native macOS (`macOS 14+`), Swift 6, zero external dependencies. |
| Q3 | Copy vs reference on import? | **Resolved**: Default to Copy into Library (`copyOnImport = true`), toggleable in Settings. |
| Q4 | Auto-turn page on article advance? | **Resolved**: Off by default (`LINK-04`), toggleable via `autoTurnPage` in Settings. |
| Q7 | Article drawer shortcut? | **Resolved**: `⌘K` (keeps `Tab` free for macOS keyboard focus navigation). |
| Q10, Q11, Q12 | Phase scope, local non-sandboxed execution, OCR fallback? | **Resolved**: Shipped in v1.0 with strict path scoping (`R8`, `R13`) and skippable contents-only OCR (`R11`). |
