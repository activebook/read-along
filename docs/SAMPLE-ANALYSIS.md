# Empirical Sample Analysis

Dates: 2026-11-25 initial inspection; 2026-11-26 paired-issue validation.
Purpose: Measure real-world PDF packaging variants, audio file naming conventions, Vision OCR accuracy on contents pages, and pairing accuracy prior to locking core algorithms.

> Sample files are strictly read-only, stored outside the repository, and never committed or hardcoded (`SPEC §10`).
> Test machine: macOS 26.5.1 (x86_64 Intel).

## 1. Inspected Samples

| Sample | Format | Issue Date | Notes |
|---|---|---|---|
| A | 92-page PDF (**text layer present**) | 2026-07-04 | Selectable text, multi-column TOC on pages 3–4, no PDF bookmarks |
| B | 88-page PDF (**image-only**, 78.5 MB) | 2026-11-14 | Zero fonts, 88 raster JPEGs (1999×2669 px, ~254 dpi), TOC on pages 5–6 |
| C | 74 MP3 files (paired with Sample B) | 2026-11-14 | Mono 44.1 kHz, 56–128 kbps, 8.33 hours total (116s–1412s per track) |

## 2. Key Empirical Findings

### Audio Naming (`Sample C`)
- Standard pattern: `NNN Section - Theme-<32-hex-hash>.mp3` (e.g. `006 Leaders - South Africa-80859c….mp3`).
- Track numbering contains gaps (`002–092`, 17 skipped numbers) corresponding to un-narrated items.
- One unparseable track (`068.mp3`, track number only) demonstrated the mandatory requirement for a clean fallback to unassigned tracks rather than failing import.
- Audio titles are thematic descriptors (`Health care`, `Red states`) that frequently differ from print headlines.

### PDF Structure (`Sample A` vs `Sample B`)
- Neither issue included embedded PDF outlines (`bookmarks == 0`, `annotations == 0`), proving outline-only extraction cannot be the primary path.
- Contents page location shifted between issues (`pages 3–4` vs `pages 5–6`), requiring dynamic scanning rather than fixed page numbers.
- Multi-column contents layout requires column-clustered reading order (`ContentsParser.readingOrder`).
- Both PDFs included tiny 1pt edge version tags (`C002`) and running headers/footers that must be filtered via scale heuristics and page-margin guards.
- In `Sample B` (image-only), font height from Vision OCR bounding boxes varied substantially (`5–11 pt` depending on ascenders/descenders), whereas average character advance width (`width / nonWhitespaceCount`, ~`3.2–4.6`) cleanly separated body entries from small subscription footers.

### Vision OCR Accuracy (`Sample B`)
- Extracted 73 contents entries across 19 sections: **19/19 sections accurate**, **0 page-order inversions**, **10/10 sampled physical page numbers exact** against the target article pages.
- Minor character confusion (`AI` -> `Al`) and truncated print descriptions confirmed ADR-008: use OCR for `(section, page)` anchors and prefer cleaner audio filenames for display titles.
- Average OCR latency on Intel: ~1.8s–4.5s per page (~15–20s total during import, run once and cached in `contents.json`).

### Paired Issue Validation (`Sample B + Sample C`)
- Across 18 narrated sections: 17 sections had equal counts on both sides; 1 section combined two audio items under one contents summary.
- Section-scoped DP alignment matched **72 of 73 audio tracks** (only unparsed `068.mp3` remained unassigned).
- Only ~43% (`~31/72`) met `similarity >= 0.60` by title alone, confirming that section grouping plus monotonic positional alignment is essential alongside title matching.

## 3. Verification Methodology

Inspected read-only using Apple `PDFKit` (`PDFDocument`, `PDFPage.attributedString`), Apple `Vision` (`VNRecognizeTextRequest` with `.accurate` and `usesLanguageCorrection = false`), and `ffprobe` for audio stream parameters.
