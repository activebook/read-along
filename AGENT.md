# AGENT.md

Entry guide for AI assistants and contributors working in the ReadAlong repository. Read this file and the `docs/` specifications before modifying architecture or user-facing behavior.

## Project Summary

ReadAlong is a **native macOS application** (Swift 6, zero third-party dependencies): a local, offline, timeline-aware PDF reader where the PDF page occupies the window, narration audio plays from a minimal 40px bottom bar, and an article manifest bridges page numbers with audio track anchors.

## Reading Order

1. [README.md](README.md) — Product overview, shortcuts, and quick start
2. [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) — Build, test, packaging, and headless CLI guide
3. [docs/DESIGN.md](docs/DESIGN.md) — Interaction design and visual layout
4. [docs/SPEC.md](docs/SPEC.md) — Functional requirements, JSON schemas, and pairing rules
5. [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — Technical architecture and module boundaries
6. [docs/DECISIONS.md](docs/DECISIONS.md) — Architecture Decision Records (ADRs)
7. [docs/SAMPLE-ANALYSIS.md](docs/SAMPLE-ANALYSIS.md) — Empirical findings from real publication samples

## Hard Constraints

Do not violate any constraint below without updating `docs/SPEC.md` and recording an ADR:

| ID | Constraint | Source |
|---|---|---|
| R1 | **Page First**: Reading area occupies ≥ 90% of window area when control bar is visible; no permanent sidebars | UI-01 |
| R2 | **Space Controls Audio Only**: Unless focus is inside a text input, `Space` always toggles playback and never scrolls the PDF | AUD-01 |
| R3 | **Paging Never Seeks Audio**: Only explicit jump actions alter audio position | LINK-01 |
| R4 | **Original PDF Rendering**: Never reflow, re-typeset, or convert PDF pages | ADR-002 |
| R5 | **100% Offline**: Zero runtime network requests, no uploads, no WebViews | NFR-01, NFR-06 |
| R6 | **Publication-Agnostic**: No publication names, hardcoded page numbers, hardcoded TOC pages, or fixed article structures in code or defaults | NFR-05 |
| R7 | **System Frameworks Only**: No third-party packages without an explicit ADR | NFR-08 |
| R8 | **Two Write Locations Only**: Write exclusively to the library directory and Application Support directory | NFR-02 |
| R9 | **Read-Only Source Files**: Never move, rename, or delete user source files outside the library directory | IMP-06 |
| R10 | **No Sample Paths in Repo**: Integration sample paths come from environment variables (`READALONG_SAMPLE_*`); never commit sample files | SPEC §10 |
| R11 | **Fallback OCR Only**: Run Vision OCR strictly on contents pages once during import for section/page extraction; never run full-book OCR; keep results editable | SRC-05, SRC-06, ADR-008 |
| R12 | **Non-Blocking Main Thread**: Hashing, PDF probing, file copying, text extraction, and OCR run off the main actor | NFR-09 |
| R13 | **Strict Path Scoping**: Access only user-selected URLs, the library directory, and the application support directory | NFR-10 |

## Engineering Rules

- **Single Source of Truth**: Behavior follows `docs/SPEC.md`, UX follows `docs/DESIGN.md`, and module layout follows `docs/ARCHITECTURE.md`.
- **Swift 6 Strict Concurrency**: All targets compile with `.swiftLanguageMode(.v6)` and zero warnings.
- **Layer Isolation**: `ReadAlongCore` must never depend on SwiftUI; `Sources/ReadAlong/Features` and `App` must delegate all file I/O, parsing, pairing, and playback mutations to `ReadAlongCore`.
- **Pure Testable Core**: Filename parsing, contents parsing, section normalization, similarity scoring, DP pairing, and manifest serialization remain pure functions with comprehensive unit tests.
- **Configurable Publication Rules**: Filename regexes, contents heading keywords, and section aliases live in `Settings`, not hardcoded branches.
- **Preserve User Corrections**: Any article confirmed or edited by the user (`confirmedBy == .user`) must survive re-extraction and re-pairing.

## Non-Goals

Do not introduce accounts, cloud sync, annotation/highlighting suites, TTS generation, forced word-level alignment, EPUB reflow, or full-document OCR (see `docs/DESIGN.md §2`).

## Project Status

- [x] Phase 0: Product design, functional specification, architecture, ADRs, and empirical sample analysis
- [x] Phase 1: Complete `ReadAlongCore`, native macOS `ReadAlong` app, `readalong-cli`, and pure English unit test suite
