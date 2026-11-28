import AppKit
import Observation
import os
import PDFKit
import ReadAlongCore

/// User-facing error or diagnostic alert.
struct AppAlert: Identifiable {
    let id = UUID()
    var title: String
    var message: String
}

/// Text-input modal prompt request handled via `RootView` and `AppModel.submitPrompt()`.
struct PromptRequest: Identifiable {
    enum Kind {
        case renameArticle(String)
        case renameIssue
        case renameIssueInLibrary(String)
        case newArticle
        case goToPage
        case extractContentsPages
    }

    let id = UUID()
    var kind: Kind
    var title: String
    var message: String
    var confirmTitle: String
}

/// Top-level application state coordinator.
///
/// File I/O and pairing logic remain strictly delegated to `LibraryStore`, `AppStateStore`,
/// `IssueImporter`, and `ReadingSession`.
@MainActor
@Observable
final class AppModel {
    enum Stage: Equatable {
        case library, choosingPDF, importing, reviewing, reading
    }

    @ObservationIgnored let paths: AppPaths
    @ObservationIgnored private let library: LibraryStore
    @ObservationIgnored private let stateStore: AppStateStore

    private(set) var state: AppState
    private(set) var stage: Stage = .library
    private(set) var issues: [IssueSummary] = []
    /// Active reading session shared between pairing review and reading stages.
    private(set) var session: ReadingSession?
    private(set) var pdfDocument: PDFDocument?
    private(set) var importProgress: ImportProgress?
    /// Candidate PDFs awaiting user selection when a folder contains multiple PDFs.
    private(set) var pendingPDFs: [URL] = []
    /// Whether the floating article drawer is visible (`⌘K` / `Esc`).
    var isDrawerOpen = false
    var alert: AppAlert?
    var prompt: PromptRequest?
    var promptText = ""
    var deleteConfirmationIssue: IssueSummary?
    /// Transient non-blocking banner message (e.g. ignored unsupported files or backup warnings).
    var notice: String?

    @ObservationIgnored var mainWindowNumber: Int?
    @ObservationIgnored private var pendingAudio: [URL] = []
    @ObservationIgnored private var ignoredCount = 0
    @ObservationIgnored private var importTask: Task<Void, Never>?
    @ObservationIgnored private var returnStage: Stage = .library
    @ObservationIgnored private let skipRecognitionRequested = OSAllocatedUnfairLock(initialState: false)
    @ObservationIgnored private(set) var pdfScale: Double?
    @ObservationIgnored private var lastFitWidthScale: Double?
    @ObservationIgnored private var didRestore = false
    @ObservationIgnored private var notifications: [NSObjectProtocol] = []
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var pendingManifestSave: Task<Void, Never>?
    @ObservationIgnored private var pendingStateSave: Task<Void, Never>?
    @ObservationIgnored private var dirtyManifest: Manifest?

    init(paths: AppPaths = .standard()) {
        self.paths = paths
        library = LibraryStore(paths: paths)
        stateStore = AppStateStore(paths: paths)
        let loaded = stateStore.loadWithDiagnostics()
        state = loaded.state
        notice = loaded.warning
        issues = library.summaries()
        observeTermination()
        installKeyMonitor()
    }

    var settings: Settings { state.settings }

    func progress(for issueID: String) -> ReadingProgress? {
        state.progress[issueID]
    }

    // MARK: - Library Management

    func refreshIssues() { issues = library.summaries() }

    func openIssue(_ id: String, forceReview: Bool = false) {
        do {
            let manifest = try library.loadManifest(id: id)
            guard FileManager.default.fileExists(atPath: library.pdfURL(manifest).path) else {
                alert = AppAlert(title: Strings.pdfMissing, message: Strings.pdfMissingDetail)
                return
            }
            show(manifest, keeping: nil, forceReview: forceReview)
            verifyIntegrityInBackground(for: manifest)
        } catch {
            alert = AppAlert(title: Strings.cannotOpen, message: error.localizedDescription)
        }
    }

    func closeReader() {
        session?.stop()
        persistImmediately()
        session = nil
        pdfDocument = nil
        notice = nil
        isDrawerOpen = false
        stage = .library
        refreshIssues()
    }

    func renameIssue(_ title: String) {
        session?.rename(to: title)
    }

    func askDeleteIssue(_ issue: IssueSummary) {
        deleteConfirmationIssue = issue
    }

    func confirmDeleteIssue() {
        guard let issue = deleteConfirmationIssue else { return }
        deleteConfirmationIssue = nil
        do {
            if session?.manifest.id == issue.id { closeReader() }
            try library.deleteIssue(id: issue.id)
            state.progress.removeValue(forKey: issue.id)
            if state.recentIssueID == issue.id { state.recentIssueID = nil }
            persist()
            refreshIssues()
        } catch {
            alert = AppAlert(title: Strings.cannotOpen, message: error.localizedDescription)
        }
    }

    func revealIssueInFinder(_ id: String) {
        NSWorkspace.shared.activateFileViewerSelecting([paths.issueDirectory(id)])
    }

    func revealLibraryFolderInFinder() {
        try? FileManager.default.createDirectory(at: paths.libraryDirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([paths.libraryDirectory])
    }

    // MARK: - Importing

    func chooseFilesToImport() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = Strings.openPanelMessage
        guard panel.runModal() == .OK else { return }
        importURLs(panel.urls)
    }

    /// Scans dropped or selected files/folders and dispatches PDF, multi-PDF selection, or audio-only import.
    func importURLs(_ urls: [URL]) {
        let origin = stage
        let audioExtensions = ImportSettings().audioExtensions
        Task {
            let candidates = await ImportCandidates.scan(urls, audioExtensions: audioExtensions)
            guard !candidates.isEmpty else {
                alert = AppAlert(title: Strings.nothingToImport, message: Strings.supportedFormats)
                return
            }
            ignoredCount = candidates.unsupported.count
            if candidates.pdfs.count > 1 {
                pendingAudio = candidates.audio
                returnStage = origin
                pendingPDFs = candidates.pdfs
                stage = .choosingPDF
            } else if let pdf = candidates.pdfs.first {
                importIssue(pdf: pdf, audio: candidates.audio, returningTo: origin)
            } else {
                importAudio(candidates.audio, returningTo: origin)
            }
        }
    }

    func choosePDF(_ url: URL) {
        let audio = pendingAudio
        pendingPDFs = []
        pendingAudio = []
        importIssue(pdf: url, audio: audio, returningTo: returnStage)
    }

    func cancelChoosing() {
        pendingPDFs = []
        pendingAudio = []
        resume(returnStage)
    }

    func cancelImport() { importTask?.cancel() }

    func skipRecognition() { skipRecognitionRequested.withLock { $0 = true } }

    private func importAudio(_ files: [URL], returningTo origin: Stage) {
        guard let current = session else {
            alert = AppAlert(title: Strings.audioWithoutPDF, message: Strings.audioWithoutPDFDetail)
            return
        }
        returnStage = origin
        stage = .importing
        importProgress = ImportProgress(.importingAudio)
        current.flushProgress()
        let manifest = current.manifest
        let extraction = library.loadContents(id: manifest.id)
        let importer = IssueImporter(paths: paths, settings: importSettings)
        let copy = settings.copyOnImport
        importTask = Task {
            do {
                let result = try await importer.importAudio(
                    files: files, into: manifest, extraction: extraction, copy: copy, progress: reporter()
                )
                try commitImportedManifest(result.manifest)
                show(result.manifest, keeping: current.player)
            } catch is CancellationError {
                resume(origin)
            } catch {
                alert = AppAlert(title: Strings.importFailed, message: error.localizedDescription)
                resume(origin)
            }
        }
    }

    private func importIssue(pdf: URL, audio: [URL], returningTo origin: Stage) {
        returnStage = origin
        stage = .importing
        importProgress = ImportProgress(.readingPDF)
        skipRecognitionRequested.withLock { $0 = false }
        let importer = IssueImporter(paths: paths, settings: importSettings)
        let copy = settings.copyOnImport
        let skip = skipRecognitionRequested
        importTask = Task {
            do {
                let pdfResult = try await importer.importPDF(
                    url: pdf, copy: copy, progress: reporter(), skipRecognition: { skip.withLock { $0 } }
                )
                try commitImportedManifest(pdfResult.manifest)
                if audio.isEmpty {
                    show(pdfResult.manifest, keeping: nil)
                } else {
                    let audioResult = try await importer.importAudio(
                        files: audio, into: pdfResult.manifest, extraction: pdfResult.extraction,
                        copy: copy, progress: reporter()
                    )
                    try commitImportedManifest(audioResult.manifest)
                    show(audioResult.manifest, keeping: nil)
                }
            } catch is CancellationError {
                resume(origin)
            } catch {
                alert = AppAlert(title: Strings.importFailed, message: error.localizedDescription)
                resume(origin)
            }
        }
    }

    private func extractManualContents(pages: [Int]) {
        guard let current = session else { return }
        let origin = stage
        returnStage = origin
        stage = .importing
        importProgress = ImportProgress(.analyzingPDF)
        current.flushProgress()
        let manifest = current.manifest
        let importer = IssueImporter(paths: paths, settings: importSettings)
        importTask = Task {
            do {
                let result = try await importer.extractContents(pages: pages, for: manifest, progress: reporter())
                try commitImportedManifest(result.manifest)
                show(result.manifest, keeping: current.player, forceReview: !result.manifest.audio.isEmpty)
            } catch is CancellationError {
                resume(origin)
            } catch {
                alert = AppAlert(title: Strings.importFailed, message: error.localizedDescription)
                resume(origin)
            }
        }
    }

    private func verifyIntegrityInBackground(for manifest: Manifest) {
        let importer = IssueImporter(paths: paths, settings: importSettings)
        let expectedID = manifest.id
        Task {
            let report = await importer.verifyIntegrity(of: manifest)
            guard self.session?.manifest.id == expectedID, report.hasIssues else { return }
            if report.pdfMissing {
                self.alert = AppAlert(title: Strings.pdfMissing, message: Strings.pdfMissingDetail)
                return
            }
            if report.pdfChanged {
                do {
                    let reconciled = try await importer.reconcileChangedPDF(of: manifest, progress: reporter())
                    guard self.session?.manifest.id == expectedID else { return }
                    try commitImportedManifest(reconciled.manifest)
                    self.show(reconciled.manifest, keeping: nil, forceReview: !reconciled.manifest.audio.isEmpty)
                    self.notice = Strings.reconciledAfterChange
                } catch {
                    self.alert = AppAlert(title: Strings.importFailed, message: error.localizedDescription)
                }
                return
            }
            if !report.missingAudioIDs.isEmpty || !report.changedAudioIDs.isEmpty {
                self.notice = Strings.audioFilesChanged(
                    missing: report.missingAudioIDs.count,
                    changed: report.changedAudioIDs.count
                )
            }
        }
    }

    private func reporter() -> @Sendable (ImportProgress) -> Void {
        { [weak self] progress in
            Task { @MainActor in self?.importProgress = progress }
        }
    }

    private var importSettings: ImportSettings {
        var settings = ImportSettings()
        settings.extraction.keywords = self.settings.contentsKeywords
        settings.filenameRule = FilenameRule(
            pattern: self.settings.filenamePattern, trackGroup: 1, sectionGroup: 2, titleGroup: 3
        )
        settings.sectionAliases = self.settings.sectionAliases
        return settings
    }

    private func resume(_ stage: Stage) {
        importTask = nil
        importProgress = nil
        switch stage {
        case .reviewing, .reading: self.stage = session == nil ? .library : stage
        default: self.stage = .library
        }
        refreshIssues()
    }

    // MARK: - Pairing Review

    func confirmPairing() {
        session?.confirmAll()
        enterReading()
    }

    func skipPairing() { enterReading() }

    func reviewPairingAgain() {
        guard session != nil else { return }
        session?.flushProgress()
        isDrawerOpen = false
        stage = .reviewing
    }

    // MARK: - Reading & Settings

    func setRate(_ rate: Double) {
        session?.player.rate = rate
        updateSettings { $0.playbackRate = rate }
    }

    func updateSettings(_ change: (inout Settings) -> Void) {
        change(&state.settings)
        session?.player.rate = state.settings.playbackRate
        session?.autoTurnPageOnArticleAdvance = state.settings.autoTurnPage
        persist()
    }

    func setZoom(_ mode: ZoomMode) { updateSettings { $0.zoomMode = mode } }

    func zoomIn() { zoom(by: ZoomMode.customStep) }
    func zoomOut() { zoom(by: 1 / ZoomMode.customStep) }

    private func zoom(by factor: Double) {
        let base: Double
        switch settings.zoomMode {
        case .fitWidth, .fitPage:
            base = pdfScale ?? 1
            if case .fitWidth = settings.zoomMode { lastFitWidthScale = base }
        case .custom(let scale):
            base = scale
        }
        let next = min(max(base * factor, ZoomMode.customRange.lowerBound), ZoomMode.customRange.upperBound)
        if let fit = lastFitWidthScale, abs(next / fit - 1) < 0.03 {
            setZoom(.fitWidth)
        } else {
            setZoom(.custom((next * 1000).rounded() / 1000))
        }
    }

    func notePDFScale(_ scale: Double) {
        pdfScale = scale
        if case .fitWidth = settings.zoomMode { lastFitWidthScale = scale }
    }

    // MARK: - Prompts

    func askRenameArticle(_ article: Article) {
        prompt = PromptRequest(
            kind: .renameArticle(article.id),
            title: Strings.renameTitle,
            message: Strings.promptRenameArticleMessage,
            confirmTitle: Strings.ok
        )
        promptText = article.title
    }

    func askRenameIssue() {
        prompt = PromptRequest(
            kind: .renameIssue,
            title: Strings.renameIssueTitle,
            message: Strings.promptRenameIssueMessage,
            confirmTitle: Strings.ok
        )
        promptText = session?.manifest.title ?? ""
    }

    func askRenameIssueInLibrary(_ issue: IssueSummary) {
        prompt = PromptRequest(
            kind: .renameIssueInLibrary(issue.id),
            title: Strings.renameIssueTitle,
            message: Strings.promptRenameIssueMessage,
            confirmTitle: Strings.ok
        )
        promptText = issue.title
    }

    func askNewArticle() {
        prompt = PromptRequest(
            kind: .newArticle,
            title: Strings.menuNewArticle,
            message: Strings.promptNewArticleMessage,
            confirmTitle: Strings.ok
        )
        promptText = ""
    }

    func askGoToPage() {
        guard let session else { return }
        prompt = PromptRequest(
            kind: .goToPage,
            title: Strings.goToPageTitle,
            message: Strings.goToPagePrompt(session.manifest.pdf.pageCount),
            confirmTitle: Strings.ok
        )
        promptText = "\(session.currentPage)"
    }

    func askExtractContentsPages() {
        guard let session else { return }
        prompt = PromptRequest(
            kind: .extractContentsPages,
            title: Strings.contentsPagesTitle,
            message: Strings.contentsPagesPrompt,
            confirmTitle: Strings.ok
        )
        promptText = session.manifest.contentsPages.map(String.init).joined(separator: ", ")
    }

    func submitPrompt() {
        let text = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let prompt else { return }
        self.prompt = nil
        switch prompt.kind {
        case .renameArticle(let id):
            guard let session, let article = session.manifest.article(id: id) else { return }
            session.renameArticle(article, to: text)
        case .renameIssue:
            guard !text.isEmpty else { return }
            renameIssue(text)
        case .renameIssueInLibrary(let id):
            guard !text.isEmpty else { return }
            do {
                var manifest = try library.loadManifest(id: id)
                manifest.title = text
                manifest.modifiedAt = Timestamp.now()
                try library.saveManifest(manifest)
                refreshIssues()
            } catch {
                alert = AppAlert(title: Strings.cannotOpen, message: error.localizedDescription)
            }
        case .newArticle:
            guard let session else { return }
            session.createArticle(title: text, atPage: session.currentPage)
        case .goToPage:
            guard let session else { return }
            let maxPage = max(session.manifest.pdf.pageCount, 1)
            guard let page = Int(text), (1...maxPage).contains(page) else {
                alert = AppAlert(title: Strings.invalidPageInput, message: Strings.goToPagePrompt(maxPage))
                return
            }
            session.goToPage(page)
        case .extractContentsPages:
            guard let session else { return }
            let maxPage = max(session.manifest.pdf.pageCount, 1)
            let pages = Self.parsePageNumbers(text, maxPage: maxPage)
            guard !pages.isEmpty else {
                alert = AppAlert(title: Strings.invalidPageInput, message: Strings.invalidPageRange(maxPage))
                return
            }
            extractManualContents(pages: pages)
        }
    }

    static func parsePageNumbers(_ input: String, maxPage: Int) -> [Int] {
        let tokens = input
            .replacingOccurrences(of: ",", with: " ")
            .replacingOccurrences(of: ";", with: " ")
            .split(whereSeparator: \.isWhitespace)
        var pages: [Int] = []
        for token in tokens {
            let str = String(token)
            if str.contains("-") {
                let bounds = str.split(separator: "-", maxSplits: 1).compactMap { Int($0) }
                guard bounds.count == 2,
                      bounds[0] <= bounds[1],
                      (1...maxPage).contains(bounds[0]),
                      (1...maxPage).contains(bounds[1]),
                      bounds[1] - bounds[0] <= 20
                else { return [] }
                pages.append(contentsOf: bounds[0]...bounds[1])
            } else {
                guard let page = Int(str), (1...maxPage).contains(page) else { return [] }
                pages.append(page)
            }
        }
        return Array(Set(pages)).sorted()
    }

    // MARK: - Internal Helpers

    private func show(_ manifest: Manifest, keeping player: PlaybackController?, forceReview: Bool = false) {
        if player == nil {
            self.session?.stop()
        } else {
            self.session?.flushProgress()
        }
        let nextSession = makeSession(manifest: manifest, player: player)
        self.session = nextSession
        pdfDocument = PDFDocument(url: library.pdfURL(manifest))
        guard pdfDocument != nil else {
            alert = AppAlert(
                title: Strings.cannotOpen,
                message: ReadAlongError.pdfUnreadable(library.pdfURL(manifest).path).localizedDescription
            )
            closeReader()
            return
        }
        isDrawerOpen = false
        importTask = nil
        importProgress = nil
        refreshIssues()
        if ignoredCount > 0 {
            notice = Strings.ignored(ignoredCount)
            ignoredCount = 0
        }
        if forceReview || nextSession.needsConfirmation {
            stage = .reviewing
        } else {
            enterReading()
        }
    }

    private func enterReading() {
        guard let session else { return }
        session.autoTurnPageOnArticleAdvance = settings.autoTurnPage
        stage = .reading
        if state.recentIssueID != session.manifest.id {
            state.recentIssueID = session.manifest.id
            persist()
        }
        if !didRestore {
            didRestore = true
            let saved = state.progress[session.manifest.id]
            session.restore(from: saved ?? ReadingProgress(issueID: session.manifest.id, page: session.currentPage))
        }
    }

    private func makeSession(manifest: Manifest, player existing: PlaybackController?) -> ReadingSession {
        let player = existing ?? PlaybackController(engine: AVPlayerEngine(), rate: settings.playbackRate)
        if existing == nil { didRestore = false }
        player.rate = settings.playbackRate
        let library = library
        let session = ReadingSession(manifest: manifest, player: player) { library.audioURL($0, in: manifest.id) }
        session.autoTurnPageOnArticleAdvance = settings.autoTurnPage
        session.onManifestEdited = { [weak self, weak session] in
            guard let self, let session else { return }
            self.saveManifest(session.manifest)
        }
        session.onProgressChanged = { [weak self] progress in self?.record(progress) }
        return session
    }

    private func commitImportedManifest(_ manifest: Manifest) throws {
        pendingManifestSave?.cancel()
        pendingManifestSave = nil
        if dirtyManifest?.id == manifest.id { dirtyManifest = nil }
        try library.saveManifest(manifest)
    }

    private func saveManifest(_ manifest: Manifest) {
        let existingReachable = issues.first(where: { $0.id == manifest.id })?.pdfIsReachable ?? true
        let summary = IssueSummary(
            id: manifest.id,
            title: manifest.title,
            pageCount: manifest.pdf.pageCount,
            audioCount: manifest.audio.count,
            articleCount: manifest.visibleArticles.count,
            modifiedAt: manifest.modifiedAt,
            pdfIsReachable: existingReachable
        )
        if let idx = issues.firstIndex(where: { $0.id == manifest.id }) {
            issues[idx] = summary
        } else {
            issues.insert(summary, at: 0)
        }
        issues.sort { $0.modifiedAt != $1.modifiedAt ? $0.modifiedAt > $1.modifiedAt : $0.id < $1.id }

        dirtyManifest = manifest
        let store = library
        pendingManifestSave?.cancel()
        pendingManifestSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            do {
                try await Task.detached(priority: .utility) {
                    try store.saveManifest(manifest)
                }.value
                await MainActor.run {
                    if self?.dirtyManifest?.modifiedAt == manifest.modifiedAt {
                        self?.dirtyManifest = nil
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                await MainActor.run {
                    self?.alert = AppAlert(title: Strings.importFailed, message: error.localizedDescription)
                }
            }
        }
    }

    private func record(_ progress: ReadingProgress) {
        state.progress[progress.issueID] = progress
        persist()
    }

    private func persist() {
        let snapshot = state
        let store = stateStore
        pendingStateSave?.cancel()
        pendingStateSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            do {
                try await Task.detached(priority: .utility) {
                    try store.save(snapshot)
                }.value
            } catch is CancellationError {
                return
            } catch {
                await MainActor.run {
                    self?.alert = AppAlert(title: Strings.importFailed, message: error.localizedDescription)
                }
            }
        }
    }

    private func persistImmediately() {
        pendingManifestSave?.cancel()
        pendingManifestSave = nil
        pendingStateSave?.cancel()
        pendingStateSave = nil
        if let dirty = dirtyManifest {
            dirtyManifest = nil
            do { try library.saveManifest(dirty) } catch {
                alert = AppAlert(title: Strings.importFailed, message: error.localizedDescription)
            }
        }
        do { try stateStore.save(state) } catch {
            alert = AppAlert(title: Strings.importFailed, message: error.localizedDescription)
        }
    }

    private func shutdown() {
        session?.stop()
        persistImmediately()
    }

    private func observeTermination() {
        notifications.append(NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.shutdown() }
        })
    }

    // MARK: - Keyboard Handling

    /// Unmodified keys (Space, Left/Right, PageUp/PageDown, Esc) are intercepted only in the main reading window
    /// when no modal sheet or text editor has focus, ensuring `Space` never scrolls the PDF (`AUD-01`).
    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let keyCode = event.keyCode
            let modifiers = event.modifierFlags
            let windowNumber = event.windowNumber
            let swallowed = MainActor.assumeIsolated {
                self?.swallow(keyCode: keyCode, modifiers: modifiers, windowNumber: windowNumber) ?? false
            }
            return swallowed ? nil : event
        }
    }

    private func swallow(keyCode: UInt16, modifiers rawModifiers: NSEvent.ModifierFlags, windowNumber: Int) -> Bool {
        guard stage == .reading,
              let session,
              alert == nil,
              prompt == nil,
              deleteConfirmationIssue == nil
        else { return false }
        guard let keyWindow = NSApp.keyWindow,
              keyWindow.windowNumber == windowNumber,
              !keyWindow.isSheet,
              (mainWindowNumber == nil || mainWindowNumber == windowNumber)
        else { return false }

        let modifiers = rawModifiers.intersection([.command, .option, .control])
        guard modifiers.isEmpty else { return false }
        if let responder = keyWindow.firstResponder, responder is NSText || responder is NSTextField {
            return false
        }
        switch keyCode {
        case 49:
            session.togglePlay()
            return true
        case 123, 116:
            session.previousPage()
            return true
        case 124, 121:
            session.nextPage()
            return true
        case 53 where isDrawerOpen:
            isDrawerOpen = false
            return true
        default:
            return false
        }
    }
}
