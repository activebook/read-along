# Technical Architecture

Status: v1.0 · 2026-11-26 · Native macOS Swift 6 architecture. Empirical rationale documented in [SAMPLE-ANALYSIS.md](SAMPLE-ANALYSIS.md).

## 1. Architectural Drivers

- Local-only access to PDFs and audio files located anywhere on disk.
- Native HiDPI PDF rendering at original typography without reflow.
- Hierarchical article discovery (`Outline -> Text Layer -> Vision OCR -> Manual`) supporting rasterized image-only PDFs.
- Decoupled manifest linking between PDF pages and per-article audio tracks.
- Zero runtime network dependencies and zero third-party packages.

## 2. System Framework Stack

| Capability | Apple Framework | Rationale |
|---|---|---|
| PDF rendering, text layer, outline | `PDFKit` | Native `PDFView` zoom modes, continuous scrolling, text selection |
| Contents page OCR | `Vision` | Offline `VNRecognizeTextRequest` (accurate mode, no language correction) |
| Audio playback & pitch-preserved speed | `AVFoundation` | `AVPlayer` with `AVURLAsset` async metadata loading & `.timeDomain` pitch algorithm |
| File checksums | `CryptoKit` | Streaming SHA-256 (`1 MiB` chunks) |

## 3. Module Architecture

```mermaid
graph TD
  subgraph App["UI Layer (ReadAlong · SwiftUI + AppKit)"]
    WIN["ReadAlongApp · RootView · Commands · SettingsView"]
    LIB["LibraryView · ImportingView · ChoosingPDFView"]
    REV["PairingReviewView"]
    READ["ReadingView · ControlBar · ArticleDrawer · PDFPageView"]
  end
  subgraph Core["Domain Core (ReadAlongCore · Pure Swift 6)"]
    SESSION["ReadingSession · PlaybackController"]
    PAIR["PairingEngine · ManifestBuilder"]
    PARSE["AudioFilenameParser · ContentsParser · SectionNormalizer · TextSimilarity"]
    PDF["PDFInspector · ContentsExtractor · VisionTextRecognizer"]
    STORE["LibraryStore · AppStateStore · IssueImporter · Hashing"]
  end
  subgraph CLI["Headless CLI (ReadAlongCLI)"]
    CLIMAIN["readalong-cli"]
  end
  WIN --> LIB
  WIN --> REV
  WIN --> READ
  LIB --> STORE
  REV --> SESSION
  READ --> SESSION
  STORE --> PDF
  STORE --> PARSE
  STORE --> PAIR
  CLIMAIN --> STORE
```

### Layer Responsibilities

| Layer | Owns | Forbidden |
|---|---|---|
| `ReadAlong` (UI) | Stage presentation, window/toolbar chrome, menus, keyboard routing | Direct file I/O, pairing math, direct `AVPlayer` control |
| `ReadAlongCore` (Core) | Data models, JSON persistence, hashing, PDF/OCR inspection, pairing DP, playback state machine | Importing `SwiftUI`, hardcoded UI styling |
| `ReadAlongCLI` | Scriptable headless import, listing, inspection, and deletion | Duplicating core logic |

## 4. Concurrency & Safety Model

- **Swift 6 Strict Concurrency**: All four SPM targets compile under `.swiftLanguageMode(.v6)` with zero concurrency warnings.
- **MainActor Isolation**: `AppModel`, `ReadingSession`, `PlaybackController`, and `AVPlayerEngine` run on `@MainActor`.
- **Detached Background Work**: `Hashing.sha256`, `ImportCandidates.scan`, `PDFInspector`, `VisionTextRecognizer`, and `IssueImporter.verifyIntegrity` execute off the main thread via `Task.detached`, passing only `Sendable` value structs across actor boundaries.
- **`PDFDocument` Isolation**: Because `PDFDocument` is not thread-safe, `PDFInspector` opens and releases its own document instance inside each detached task, while `ReadingView` holds a single UI-bound `PDFDocument` for `PDFPageView`.
- **Cancellation & Generation Guards**: `PlaybackController` and `AVPlayerEngine` track monotonic generation counters so superseded async track loads never overwrite active playback state.

## 5. Directory Structure

```
readalong/
├── AGENT.md
├── Makefile
├── Package.swift
├── README.md
├── Support/
│   └── Info.plist
├── docs/
│   ├── ARCHITECTURE.md
│   ├── DECISIONS.md
│   ├── DESIGN.md
│   ├── SAMPLE-ANALYSIS.md
│   ├── SPEC.md
│   └── assets/mock-reading-state.png
├── Sources/
│   ├── ReadAlongCore/
│   │   ├── Import/       Hashing, ImportCandidates, IssueImporter
│   │   ├── Models/       Manifest, Article, AudioTrack, PDFReference
│   │   ├── Pairing/      PairingEngine, ManifestBuilder
│   │   ├── Parsing/      AudioFilenameParser, ContentsParser, SectionNormalizer, TextSimilarity
│   │   ├── PDF/          PDFInspector, ContentsExtractor, VisionTextRecognizer
│   │   ├── Playback/     AudioEngine, PlaybackController, ReadingSession
│   │   ├── Storage/      AppPaths, FileStore, AppStateStore, LibraryStore
│   │   └── Support/      ReadAlongError, TimeFormat
│   ├── ReadAlong/
│   │   ├── App/          ReadAlongApp, AppModel, Theme
│   │   └── Features/     LibraryAndImportViews, PairingReviewView, ReadingView, ArticleDrawer, PDFPageView, SettingsView
│   └── ReadAlongCLI/
│       └── ReadAlongCLI.swift
└── Tests/ReadAlongCoreTests/
    ├── ImportTests.swift
    ├── IntegrationTests.swift
    ├── ModelTests.swift
    ├── PairingTests.swift
    ├── ParsingTests.swift
    └── PlaybackTests.swift
```
