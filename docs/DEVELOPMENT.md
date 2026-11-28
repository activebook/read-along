# Development & CLI Guide

Technical reference for building, testing, packaging, and scripting ReadAlong.

## Prerequisites

- **macOS 14+**
- **Swift 6.0+** (Xcode 16+ or matching Swift toolchain)

ReadAlong has **zero third-party package dependencies** and builds purely against Apple system frameworks (`PDFKit`, `Vision`, `AVFoundation`, `CryptoKit`). All targets compile with Swift 6 strict concurrency (`swiftLanguageMode(.v6)`).

## Build, Test & Packaging

The [Makefile](../Makefile) provides targets for common workflows:

```sh
# Run the full ReadAlongCore unit test suite
make test

# Debug build for all targets
make debug

# Release build (ReadAlong, readalong-cli, ReadAlongCore)
make build

# Package a double-clickable local bundle at build/ReadAlong.app
make app

# Package build/ReadAlong.app and launch it
make run

# Remove build artifacts and generated .icns
make clean
```

### Sample Integration Tests

Real-publication integration tests remain decoupled from the repository and run only when sample paths are supplied via environment variables (`READALONG_SAMPLE_*`). Never commit sample media files to the repository.

## Headless CLI (`readalong-cli`)

`readalong-cli` is a scriptable peer entrypoint built directly on `ReadAlongCore`. It shares the exact same library layout and `READALONG_TEST_ROOT` directory override as the macOS application, making it ideal for batch ingestion and inspecting OCR/pairing manifests.

```sh
# Import a PDF and/or audio folder (copies into library by default; pass --reference to link in place)
swift run readalong-cli import /path/to/issue-folder [--reference]

# List all issues in the library
swift run readalong-cli list

# Inspect articles and paired audio tracks for an issue
swift run readalong-cli show <issue-id>

# Remove an issue from the library
swift run readalong-cli delete <issue-id>
```

To target an isolated library directory for testing or scripts:

```sh
READALONG_TEST_ROOT=/tmp/readalong-sandbox swift run readalong-cli list
```

## Technical Documentation Index

| Document | Purpose |
|---|---|
| [AGENT.md](../AGENT.md) | Architectural boundaries, hard constraints (`R1`–`R13`), and engineering rules |
| [ARCHITECTURE.md](ARCHITECTURE.md) | System framework stack, module boundaries, concurrency model, and directory layout |
| [DESIGN.md](DESIGN.md) | Interaction design, stage flow, layout geometry, and visual palette |
| [SPEC.md](SPEC.md) | Functional requirements (`IMP`, `SRC`, `PAIR`, `READ`, `AUD`, `LINK`, `UI`, `NFR`) and JSON contracts |
| [DECISIONS.md](DECISIONS.md) | Architecture Decision Records (`ADR-001`–`ADR-009`) |
| [SAMPLE-ANALYSIS.md](SAMPLE-ANALYSIS.md) | Empirical findings from real multi-format PDF + audio issues |
