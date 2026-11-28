import AppKit
import SwiftUI
import ReadAlongCore

@main
struct ReadAlongApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        Window(Strings.appName, id: "main") {
            RootView(model: model)
                .frame(minWidth: 720, minHeight: 480)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1280, height: 800)
        .commands { ReadAlongCommands(model: model) }

        Settings {
            SettingsView(model: model)
                .preferredColorScheme(.dark)
        }
    }
}

/// Top-level stage router with global drag-and-drop and modal alerts.
struct RootView: View {
    @Bindable var model: AppModel

    var body: some View {
        stageView
            .animation(.easeInOut(duration: 0.18), value: model.stage)
            .background(Palette.window.ignoresSafeArea())
            .background(WindowNumberReader { number in
                model.mainWindowNumber = number
            })
            .dropDestination(for: URL.self) { items, _ in
                model.importURLs(items)
                return true
            }
            .alert(
                model.alert?.title ?? "",
                isPresented: Binding(
                    get: { model.alert != nil },
                    set: { if !$0 { model.alert = nil } }
                )
            ) {
                Button(Strings.ok, role: .cancel) { model.alert = nil }
            } message: {
                Text(model.alert?.message ?? "")
            }
            .alert(
                model.prompt?.title ?? "",
                isPresented: Binding(
                    get: { model.prompt != nil },
                    set: { if !$0 { model.prompt = nil } }
                )
            ) {
                TextField("", text: $model.promptText)
                Button(model.prompt?.confirmTitle ?? Strings.ok) { model.submitPrompt() }
                Button(Strings.cancel, role: .cancel) { model.prompt = nil }
            } message: {
                Text(model.prompt?.message ?? "")
            }
            .confirmationDialog(
                Strings.removeIssueTitle,
                isPresented: Binding(
                    get: { model.deleteConfirmationIssue != nil },
                    set: { if !$0 { model.deleteConfirmationIssue = nil } }
                ),
                presenting: model.deleteConfirmationIssue
            ) { _ in
                Button(Strings.remove, role: .destructive) { model.confirmDeleteIssue() }
                Button(Strings.cancel, role: .cancel) { model.deleteConfirmationIssue = nil }
            } message: { issue in
                Text(Strings.removeIssueMessage(issue.title))
            }
    }

    @ViewBuilder
    private var stageView: some View {
        switch model.stage {
        case .library: LibraryView(model: model)
        case .choosingPDF: ChoosingPDFView(model: model)
        case .importing: ImportingView(model: model)
        case .reviewing: PairingReviewView(model: model)
        case .reading: ReadingView(model: model)
        }
    }
}

/// Captures the hosting `NSWindow.windowNumber` so the local key monitor targets only the main reader window.
private struct WindowNumberReader: NSViewRepresentable {
    let onWindow: (Int?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = ObserverView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? ObserverView)?.onWindow = onWindow
        onWindow(nsView.window?.windowNumber)
    }

    private final class ObserverView: NSView {
        var onWindow: ((Int?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindow?(window?.windowNumber)
        }
    }
}

/// Menu bar commands and modified keyboard shortcuts.
struct ReadAlongCommands: Commands {
    let model: AppModel

    private var isReading: Bool { model.stage == .reading }
    private var hasIssue: Bool { model.stage == .reading || model.stage == .reviewing }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(Strings.menuImport) { model.chooseFilesToImport() }
                .keyboardShortcut("o")
            Button(Strings.menuAddAudio) { model.chooseFilesToImport() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(!hasIssue)
            Divider()
            Button(Strings.menuRenameIssue) { model.askRenameIssue() }.disabled(!hasIssue)
            Button(Strings.menuSpecifyContents) { model.askExtractContentsPages() }.disabled(!hasIssue)
            Button(Strings.menuReview) { model.reviewPairingAgain() }.disabled(!hasIssue)
            Divider()
            Button(Strings.backToLibrary) { model.closeReader() }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(model.stage == .library)
        }
        CommandMenu(Strings.menuReading) {
            Button(Strings.menuTogglePlay) { model.session?.togglePlay() }.disabled(!isReading)
            Divider()
            Button(Strings.menuPreviousPage) { model.session?.previousPage() }.disabled(!isReading)
            Button(Strings.menuNextPage) { model.session?.nextPage() }.disabled(!isReading)
            Button(Strings.menuGoToPage) { model.askGoToPage() }
                .keyboardShortcut("g")
                .disabled(!isReading)
            Divider()
            Button(Strings.menuRewind) { model.session?.skipAudio(by: -PlaybackController.skipInterval) }
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .disabled(!isReading)
            Button(Strings.menuForward) { model.session?.skipAudio(by: PlaybackController.skipInterval) }
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .disabled(!isReading)
            Button(Strings.menuPreviousArticle) { model.session?.previousArticle() }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .shift])
                .disabled(!isReading)
            Button(Strings.menuNextArticle) { model.session?.nextArticle() }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .shift])
                .disabled(!isReading)
            Button(Strings.menuReturnToPlaying) { model.session?.returnToAudioArticle() }
                .keyboardShortcut("j")
                .disabled(!(model.session?.isPageOutsideAudioArticle ?? false))
            Divider()
            Button(Strings.menuDrawer) { model.isDrawerOpen.toggle() }
                .keyboardShortcut("k")
                .disabled(!isReading)
            Button(Strings.menuMarkStart) { model.session?.markCurrentPageAsStart() }
                .keyboardShortcut("p")
                .disabled(!isReading)
            Button(Strings.menuNewArticle) { model.askNewArticle() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(!isReading)
            Divider()
            Button(Strings.menuZoomIn) { model.zoomIn() }
                .keyboardShortcut("=")
                .disabled(!isReading)
            Button(Strings.menuZoomOut) { model.zoomOut() }
                .keyboardShortcut("-")
                .disabled(!isReading)
            Button(Strings.menuZoomFitWidth) { model.setZoom(.fitWidth) }
                .keyboardShortcut("0")
                .disabled(!isReading)
            Button(Strings.menuZoomFitPage) { model.setZoom(.fitPage) }
                .keyboardShortcut("9")
                .disabled(!isReading)
        }
    }
}
