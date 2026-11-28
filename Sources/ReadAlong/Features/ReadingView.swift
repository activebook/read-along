import PDFKit
import SwiftUI
import ReadAlongCore

/// Non-observable pointer timestamp tracker so 120 Hz hover movement never invalidates SwiftUI view trees.
private final class PointerTracker {
    var lastActivity: ContinuousClock.Instant = .now
}

/// Primary reading view: full-bleed PDF surface, auto-hiding 40px control bar, and floating article drawer.
struct ReadingView: View {
    @Bindable var model: AppModel

    /// Control bar fades out during playback after idle pointer timeout (`UI-03`).
    @State private var barHidden = false
    @State private var isScrubbing = false
    @State private var pointerTracker = PointerTracker()
    @State private var hintVisible = false
    @State private var hintToken: UUID?

    var body: some View {
        if let document = model.pdfDocument, let session = model.session {
            content(document: document, session: session)
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func content(document: PDFDocument, session: ReadingSession) -> some View {
        let hasAudio = !session.manifest.audio.isEmpty
        return ZStack(alignment: .bottom) {
            PDFPageView(
                document: document,
                zoomMode: model.settings.zoomMode,
                page: session.currentPage,
                onPageChanged: { session.viewChangedPage($0) },
                onScaleChanged: { model.notePDFScale($0) }
            )
            .id(session.manifest.id)
            .ignoresSafeArea()

            if hasAudio {
                if barHidden {
                    ProgressBarLine(player: session.player)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 6)
                        .transition(.opacity)
                } else {
                    ControlBar(model: model, session: session, isScrubbing: $isScrubbing)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }

            if let hint = session.hint, hintVisible {
                Text(hint.text)
                    .font(.callout)
                    .foregroundStyle(Palette.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Palette.panel, in: Capsule())
                    .overlay(Capsule().strokeBorder(Palette.separator))
                    .padding(.bottom, hasAudio ? Palette.controlHeight + 12 : 16)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.25), value: barHidden)
        .overlay(alignment: .top) { noticeCapsule }
        .overlay(alignment: .leading) {
            if model.isDrawerOpen {
                ZStack(alignment: .leading) {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture { model.isDrawerOpen = false }
                    ArticleDrawer(model: model, session: session)
                        .padding(.leading, 12)
                        .padding(.top, 8)
                        .padding(.bottom, hasAudio ? Palette.controlHeight + 8 : 12)
                }
                .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.isDrawerOpen)
        .navigationTitle(session.manifest.title)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    model.closeReader()
                } label: {
                    Label(Strings.backToLibrary, systemImage: "chevron.left")
                }
                .help(Strings.backToLibrary)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    model.askGoToPage()
                } label: {
                    Text(Strings.pageOfTotal(session.currentPage, session.manifest.pdf.pageCount))
                        .font(.system(size: 12, design: .monospaced))
                }
                .help(Strings.menuGoToPage)

                Menu {
                    Button(Strings.menuZoomFitWidth) { model.setZoom(.fitWidth) }
                    Button(Strings.menuZoomFitPage) { model.setZoom(.fitPage) }
                    Divider()
                    Button(Strings.menuZoomIn) { model.zoomIn() }
                    Button(Strings.menuZoomOut) { model.zoomOut() }
                } label: {
                    Text(model.settings.zoomMode.displayName)
                        .font(.system(size: 12, design: .monospaced))
                }
                .help("Zoom Mode")

                if !hasAudio {
                    Button(Strings.menuAddAudio) { model.chooseFilesToImport() }
                }

                Button {
                    model.isDrawerOpen.toggle()
                } label: {
                    Label(Strings.menuDrawer, systemImage: "list.bullet")
                }
                .help(Strings.articles)
            }
        }
        .onAppear { pointerTracker.lastActivity = .now }
        .onContinuousHover { phase in
            guard case .ended = phase else {
                pointerTracker.lastActivity = .now
                if barHidden { barHidden = false }
                return
            }
        }
        .task(id: session.player.isPlaying) { await autoHideLoop(session: session) }
        .onChange(of: session.hint?.id) { _, id in showHint(id) }
    }

    private func autoHideLoop(session: ReadingSession) async {
        while !Task.isCancelled {
            let delay = Duration.seconds(max(model.settings.autoHideBarSeconds, 0.5))
            let elapsed = pointerTracker.lastActivity.duration(to: .now)
            let remaining = delay - elapsed
            if remaining > .zero {
                try? await Task.sleep(for: max(remaining, .milliseconds(250)))
                continue
            }
            let shouldHide = model.settings.autoHideBar
                && session.player.isPlaying
                && !model.isDrawerOpen
                && !isScrubbing
            if barHidden != shouldHide {
                barHidden = shouldHide
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    private func showHint(_ id: UUID?) {
        guard let id else { return }
        hintVisible = true
        hintToken = id
        Task {
            try? await Task.sleep(for: .seconds(4))
            if hintToken == id { hintVisible = false }
        }
    }

    @ViewBuilder
    private var noticeCapsule: some View {
        if let notice = model.notice {
            HStack(spacing: 10) {
                Image(systemName: "info.circle")
                Text(notice)
                Button(Strings.dismiss) { model.notice = nil }
                    .font(.caption.weight(.semibold))
            }
            .font(.caption)
            .foregroundStyle(Palette.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Palette.panel, in: Capsule())
            .overlay(Capsule().strokeBorder(Palette.separator))
            .padding(.top, 10)
        }
    }
}

/// Thin progress indicator remaining visible while the control bar is auto-hidden.
private struct ProgressBarLine: View {
    let player: PlaybackController

    var body: some View {
        GeometryReader { geometry in
            let progress = (player.duration ?? 0) > 0 ? player.position / player.duration! : 0
            Capsule()
                .fill(Palette.separator)
                .overlay(alignment: .leading) {
                    Capsule().fill(Palette.accent).frame(width: geometry.size.width * progress)
                }
        }
        .frame(height: 2)
    }
}

/// 40px bottom playback control bar (`UI-02`).
struct ControlBar: View {
    @Bindable var model: AppModel
    let session: ReadingSession
    @Binding var isScrubbing: Bool

    private var player: PlaybackController { session.player }
    private var title: String {
        session.audioArticle?.title ?? session.pageArticle?.title ?? session.manifest.title
    }

    var body: some View {
        let outside = session.isPageOutsideAudioArticle
        HStack(spacing: 12) {
            Button { session.togglePlay() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Palette.accent))
            }
            .buttonStyle(.plain)
            .help(Strings.play)

            titleBlock(outside: outside)
                .contentShape(Rectangle())
                .onTapGesture { if outside { session.returnToAudioArticle() } }
                .help(outside ? Strings.returnToArticle : "")

            Spacer(minLength: 4)

            IconButton(symbol: "gobackward.10", help: Strings.rewind) { session.skipAudio(by: -PlaybackController.skipInterval) }
            IconButton(symbol: "goforward.10", help: Strings.forward) { session.skipAudio(by: PlaybackController.skipInterval) }
            IconButton(symbol: "backward.end", help: Strings.previousArticle) { session.previousArticle() }
            IconButton(symbol: "forward.end", help: Strings.nextArticle) { session.nextArticle() }

            PlaybackScrubberView(player: player, isScrubbing: $isScrubbing) { seconds in
                session.seekAudio(to: seconds)
            }

            RateMenu(rate: player.rate) { model.setRate($0) }
            IconButton(symbol: "list.bullet", help: Strings.articles) { model.isDrawerOpen.toggle() }
        }
        .padding(.horizontal, 14)
        .frame(height: Palette.controlHeight)
        .frame(maxWidth: .infinity)
        .background(Palette.bar)
        .overlay(alignment: .top) { Palette.separator.frame(height: 1) }
    }

    private func titleBlock(outside: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                if outside { Circle().fill(Palette.accent).frame(width: 6, height: 6) }
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.primary)
                    .lineLimit(1)
            }
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: 280, alignment: .leading)
    }

    private var subtitle: String {
        guard let article = session.audioArticle else { return Strings.noAudioYet }
        var parts: [String] = []
        if let section = article.section { parts.append(section) }
        if let page = article.pageStart { parts.append(Strings.page(page)) } else { parts.append(Strings.audioOnlyArticle) }
        return parts.joined(separator: " · ")
    }
}

/// Isolated 4 Hz scrubber & clock view so periodic playback ticks never re-render the rest of `ControlBar`.
private struct PlaybackScrubberView: View {
    let player: PlaybackController
    @Binding var isScrubbing: Bool
    let onCommit: (Double) -> Void

    @State private var scrub: Double?

    var body: some View {
        HStack(spacing: 10) {
            time(TimeFormat.clock(scrub ?? player.position))
            Slider(
                value: Binding(get: { scrub ?? player.position }, set: { scrub = $0 }),
                in: 0...max(player.duration ?? 1, 1),
                onEditingChanged: { editing in
                    isScrubbing = editing
                    if !editing, let target = scrub {
                        scrub = nil
                        onCommit(target)
                    }
                }
            )
            .tint(Palette.accent)
            .frame(maxWidth: 520)
            .disabled(player.duration == nil)
            .accessibilityLabel(Strings.forward)
            time(TimeFormat.clock(player.duration ?? 0))
        }
    }

    private func time(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(Palette.secondary)
            .frame(width: 44, alignment: .leading)
    }
}

struct IconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.primary.opacity(0.75))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Playback speed selector menu (`0.5x` to `2.0x` in `0.1` steps, `AUD-03`).
struct RateMenu: View {
    let rate: Double
    let choose: (Double) -> Void

    static let rates = (1...16).map { Double($0) / 10 + 0.4 }

    var body: some View {
        Menu(Strings.rateLabel(rate)) {
            ForEach(Self.rates, id: \.self) { value in
                Button(value == rate ? "✓ \(Strings.rateLabel(value))" : Strings.rateLabel(value)) { choose(value) }
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .font(.system(size: 11, design: .monospaced))
        .foregroundStyle(Palette.primary)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(Palette.hover, in: RoundedRectangle(cornerRadius: 4))
        .help(Strings.rate)
    }
}
