import SwiftUI
import ReadAlongCore

/// Centralized user-facing UI strings for the macOS app.
enum Strings {
    // App & Common
    static let appName = "ReadAlong"
    static let ok = "OK"
    static let cancel = "Cancel"
    static let close = "Close"
    static let dismiss = "Dismiss"
    static let reset = "Reset to Default"

    // Library
    static let issuesHeader = "Library"
    static let emptyTitle = "Drop a PDF Here"
    static let emptyDetail = "Drop a PDF together with an audio folder, or import a PDF first and add audio later."
    static let chooseFiles = "Choose Files or Folder…"
    static let openPanelMessage = "Choose a PDF, audio files, or a folder containing both"
    static let supportedFormats = "Supports PDF and mp3, m4a, m4b, wav, aiff, caf audio. Everything runs locally."
    static let pdfMissing = "PDF File Not Found"
    static let pdfMissingDetail = "If this issue was imported by reference, the original PDF may have been moved or renamed. Drop the PDF onto ReadAlong to relink it."
    static let cannotOpen = "Unable to Open Issue"
    static let continueReading = "Last Read"
    static let open = "Open"
    static let showInFinder = "Show in Finder"
    static let removeFromLibrary = "Remove from Library…"
    static let removeIssueTitle = "Remove Issue from Library?"
    static func removeIssueMessage(_ title: String) -> String {
        "Removes “\(title)” from ReadAlong's library folder. Referenced original files outside the library are never modified or deleted."
    }
    static let remove = "Remove"
    static func pageProgress(_ page: Int, total: Int) -> String {
        "Page \(page) of \(total)"
    }

    // Import
    static let importingTitle = "Importing"
    static let preparingImport = "Preparing import…"
    static let cancelImport = "Cancel Import"
    static let skipRecognition = "Skip OCR for Now"
    static let skipRecognitionHint = "Opens the PDF without contents entries. Re-import the same PDF later to run recognition."
    static let choosePDFTitle = "Multiple PDFs Found"
    static let choosePDFDetail = "ReadAlong imports one PDF per issue. Choose which PDF to import (any audio files will be paired with it)."
    static let importFailed = "Import Failed"
    static let nothingToImport = "No Supported Files Found"
    static let audioWithoutPDF = "Import a PDF First"
    static let audioWithoutPDFDetail = "Drop or select a PDF to create an issue, then add audio files to it."
    static func ignored(_ count: Int) -> String {
        count == 1 ? "Ignored 1 unsupported file" : "Ignored \(count) unsupported files"
    }
    static let reconciledAfterChange = "The PDF file changed on disk. Articles were updated while preserving your confirmed pairings (previous manifest saved as manifest.backup.json)."
    static func audioFilesChanged(missing: Int, changed: Int) -> String {
        var parts: [String] = []
        if missing > 0 { parts.append("\(missing) missing") }
        if changed > 0 { parts.append("\(changed) modified") }
        return "Audio files changed on disk (\(parts.joined(separator: ", ")))."
    }

    // Pairing Review
    static let reviewTitle = "Review Article & Audio Pairing"
    static let reviewDetail = "Verify pairings once before reading. Highlighted rows were matched by section order—click their badge or drag tracks to adjust."
    static let confirm = "Confirm & Start Reading"
    static let skipReview = "Skip for Now"
    static let reviewAllClear = "All articles are ready."
    static func reviewSummary(order: Int, suggested: Int, confirmed: Int) -> String {
        var parts: [String] = []
        if order > 0 { parts.append("\(order) by order") }
        if suggested > 0 { parts.append("\(suggested) suggested") }
        if confirmed > 0 { parts.append("\(confirmed) matched") }
        return parts.isEmpty ? reviewAllClear : parts.joined(separator: " · ")
    }
    static let pendingOrderBadge = "By order"
    static let pendingSuggestedBadge = "Suggested"
    static let confirmedBadge = "Confirmed"
    static let noPage = "No page"
    static let pagePlaceholder = "Page"
    static let unmatched = "No Audio"
    static let pickAudio = "Choose Audio…"
    static let unlink = "Unlink Audio"
    static let ignore = "Ignore"
    static let unignore = "Restore"
    static let ignoredArticles = "Ignored Articles"
    static let unassignedAudio = "Unassigned Audio Tracks"
    static let assignTo = "Assign to…"
    static let rename = "Rename…"
    static let renameTitle = "Rename Article"
    static let renameIssueTitle = "Rename Issue"
    static let pageOffsetLabel = "Page Offset"
    static let specifyContentsPages = "Contents Pages…"
    static let contentsPagesTitle = "Extract Contents from Pages"
    static let contentsPagesPrompt = "Enter 1-based page numbers or ranges (for example: 3, 4 or 5-6)."
    static let invalidPageInput = "Invalid Page Number"
    static func invalidPageRange(_ maxPage: Int) -> String {
        "Enter page numbers between 1 and \(maxPage)."
    }

    // Reading
    static let backToLibrary = "Back to Library"
    static let play = "Play / Pause (Space)"
    static let previousArticle = "Previous Article (⇧⌘←)"
    static let nextArticle = "Next Article (⇧⌘→)"
    static let rewind = "Back 10 Seconds (⌘←)"
    static let forward = "Forward 10 Seconds (⌘→)"
    static let articles = "Articles (⌘K)"
    static let pageFormat = "Page %d"
    static func pageOfTotal(_ page: Int, _ total: Int) -> String { "Page \(page) / \(total)" }
    static let noAudioYet = "Ready to play"
    static let audioOnlyArticle = "Audio only"
    static let returnToArticle = "Viewing a different page — click to return to playing article"
    static let rate = "Playback Speed"
    static let zoomIn = "Zoom In (⌘=)"
    static let zoomOut = "Zoom Out (⌘−)"
    static let zoomFitWidth = "Fit Width (⌘0)"
    static let zoomFitPage = "Fit Page (⌘9)"
    static let searchArticles = "Search articles…"
    static let searchTracks = "Search tracks…"
    static let noMatches = "No matching articles"
    static let noMatchingTracks = "No matching tracks"
    static let unassignedBadge = "Unassigned"
    static let unsectioned = "General"
    static let goToPageTitle = "Go to Page"
    static func goToPagePrompt(_ maxPage: Int) -> String { "Enter a page number from 1 to \(maxPage)." }
    static let jumpToContents = "Jump to Contents"
    static let locatePlayingAudio = "Locate Playing Article"
    static let currentPageBadge = "On page"
    static let newArticleShort = "New Article"

    // Menus
    static let menuImport = "Import PDF or Audio…"
    static let menuAddAudio = "Add Audio…"
    static let menuReading = "Reading"
    static let menuTogglePlay = "Play / Pause (Space)"
    static let menuPreviousPage = "Previous Page (←)"
    static let menuNextPage = "Next Page (→)"
    static let menuGoToPage = "Go to Page…"
    static let menuRewind = "Back 10 Seconds"
    static let menuForward = "Forward 10 Seconds"
    static let menuPreviousArticle = "Previous Article"
    static let menuNextArticle = "Next Article"
    static let menuReturnToPlaying = "Return to Playing Article"
    static let menuDrawer = "Articles"
    static let menuMarkStart = "Set Current Page as Article Start"
    static let menuNewArticle = "New Article on Current Page…"
    static let menuRenameIssue = "Rename Issue…"
    static let menuReview = "Review Pairing…"
    static let menuSpecifyContents = "Specify Contents Pages…"
    static let menuZoomIn = "Zoom In"
    static let menuZoomOut = "Zoom Out"
    static let menuZoomFitWidth = "Fit Width"
    static let menuZoomFitPage = "Fit Page"

    // Prompt Explanations
    static let promptRenameArticleMessage = "Changes the display title only; does not alter audio matching."
    static let promptRenameIssueMessage = "Shown in the Library list and window title bar."
    static let promptNewArticleMessage = "Creates an article starting on the current page. You can link audio to it later in Review Pairing."

    // Settings
    static let settingsGeneralTab = "General"
    static let settingsPlaybackTab = "Reading & Audio"
    static let settingsMatchingTab = "Matching"
    static let settingsCopyOnImport = "Copy imported files into library folder"
    static let settingsCopyOnImportHelp = "When off, ReadAlong references original files in place without copying."
    static let settingsLibraryFolder = "Library Location"
    static let settingsDefaultSpeed = "Default Playback Speed"
    static let settingsDefaultZoom = "Default Page Zoom"
    static let settingsAutoHideBar = "Auto-hide control bar during playback"
    static let settingsAutoHideDelay = "Hide control bar after"
    static let settingsAutoTurnPage = "Turn page automatically when audio advances to next article"
    static let settingsFilenameRegex = "Audio Filename Regex"
    static let settingsRegexValid = "Valid regular expression"
    static let settingsRegexInvalid = "Invalid regular expression"
    static let settingsContentsKeywords = "Contents Heading Keywords"
    static let settingsContentsKeywordsHelp = "Comma-separated headings used to detect contents pages."
    static let settingsSectionAliases = "Section Aliases"
    static let settingsAliasSourcePlaceholder = "Contents or audio section"
    static let settingsAliasTargetPlaceholder = "Canonical section name"
    static let settingsAddAlias = "Add Alias"

    static func page(_ number: Int) -> String { String(format: pageFormat, number) }

    static func issueLine(_ issue: IssueSummary, progress: ReadingProgress?) -> String {
        var parts = ["\(issue.pageCount) pages", "\(issue.articleCount) articles"]
        if issue.audioCount > 0 { parts.append("\(issue.audioCount) audio") }
        if let progress, progress.page > 1 {
            parts.append("p.\(progress.page)")
        }
        if !issue.pdfIsReachable { parts.append("PDF missing") }
        return parts.joined(separator: " · ")
    }

    static func rateLabel(_ rate: Double) -> String {
        rate == rate.rounded() ? String(format: "%.0f×", rate) : String(format: "%.1f×", rate)
    }
}

/// Centralized palette and layout constants aligned with `docs/DESIGN.md`.
enum Palette {
    static let window = Color(red: 30 / 255, green: 30 / 255, blue: 30 / 255)
    static let paper = Color(red: 245 / 255, green: 241 / 255, blue: 232 / 255)
    static let accent = Color(red: 140 / 255, green: 47 / 255, blue: 57 / 255)
    static let bar = Color.black.opacity(0.76)
    /// Solid dark translucent surface so floating drawers and pills stay legible over bright PDF pages.
    static let panel = Color(red: 24 / 255, green: 24 / 255, blue: 24 / 255).opacity(0.92)
    static let primary = Color.white
    static let secondary = Color.white.opacity(0.62)
    static let separator = Color.white.opacity(0.12)
    static let hover = Color.white.opacity(0.08)

    /// Control bar height (`UI-02`).
    static let controlHeight: CGFloat = 40
    /// Floating article drawer width, capped <= 320 (`UI-04`).
    static let drawerWidth: CGFloat = 300
}

/// Section grouping for article lists and pairing review.
struct SectionGroup: Identifiable {
    let title: String
    let articles: [Article]
    var id: String { "\(title)-\(articles.first?.id ?? "empty")" }
}

extension Manifest {
    var groupedSections: [SectionGroup] {
        sections.map { SectionGroup(title: $0.title ?? Strings.unsectioned, articles: $0.articles) }
    }
}
