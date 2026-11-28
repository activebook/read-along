import SwiftUI
import ReadAlongCore

/// One-time pairing review screen grouped by section.
/// Uses lazy searchable popovers instead of eager per-row `Menu`s so rendering and opening
/// the track/article selector stays instantaneous even with 80+ tracks.
struct PairingReviewView: View {
    @Bindable var model: AppModel

    var body: some View {
        if let session = model.session {
            content(session)
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func content(_ session: ReadingSession) -> some View {
        let activeWithAudio = session.manifest.articles.filter { !$0.isIgnored && $0.hasAudio }
        let byOrder = activeWithAudio.filter { $0.pairingMethod == .order && $0.needsConfirmation }.count
        let suggested = activeWithAudio.filter { $0.pairingMethod == .title && $0.confirmedBy == nil }.count
        let confirmed = activeWithAudio.count - byOrder - suggested
        let usedAudioIDs = Set(session.manifest.articles.compactMap(\.audioStart?.audioId))
        let looseAudio = session.manifest.orderedAudio.filter { !usedAudioIDs.contains($0.id) }

        return VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Strings.reviewTitle).font(.title2.weight(.semibold)).foregroundStyle(Palette.primary)
                    Text(Strings.reviewDetail).font(.callout).foregroundStyle(Palette.secondary)
                }
                Spacer()
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        Text(Strings.pageOffsetLabel)
                            .font(.caption)
                            .foregroundStyle(Palette.secondary)
                        Button("−1") { session.shiftPages(by: -1) }
                        Button("+1") { session.shiftPages(by: 1) }
                    }
                    Button(Strings.specifyContentsPages) { model.askExtractContentsPages() }
                    Button(Strings.menuAddAudio) { model.chooseFilesToImport() }
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 48)
            .padding(.vertical, 20)

            Divider().overlay(Palette.separator)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(session.manifest.groupedSections) { group in
                        Text(group.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Palette.secondary)
                            .padding(.top, 18)
                            .padding(.bottom, 4)
                        ForEach(group.articles) { article in
                            ArticleReviewRow(
                                model: model,
                                session: session,
                                article: article,
                                usedAudioIDs: usedAudioIDs
                            )
                        }
                    }
                    if !looseAudio.isEmpty {
                        Text(Strings.unassignedAudio)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Palette.secondary)
                            .padding(.top, 18)
                            .padding(.bottom, 4)
                        ForEach(looseAudio) { track in
                            UnassignedTrackRow(session: session, track: track)
                        }
                    }
                    ignoredArticles(session)
                }
                .padding(.horizontal, 48)
                .padding(.bottom, 24)
            }

            Divider().overlay(Palette.separator)
            HStack {
                Text(Strings.reviewSummary(order: byOrder, suggested: suggested, confirmed: confirmed))
                    .font(.callout)
                    .foregroundStyle(byOrder == 0 ? Palette.secondary : Palette.accent)
                Spacer()
                Button(Strings.backToLibrary) { model.closeReader() }
                Button(Strings.skipReview) { model.skipPairing() }
                Button(Strings.confirm) { model.confirmPairing() }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.accent)
            }
            .padding(.horizontal, 48)
            .padding(.vertical, 16)
        }
    }

    private func ignoredArticles(_ session: ReadingSession) -> some View {
        let ignored = session.manifest.articles.filter(\.isIgnored)
        return Group {
            if !ignored.isEmpty {
                Text(Strings.ignoredArticles)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.secondary)
                    .padding(.top, 18)
                    .padding(.bottom, 4)
                ForEach(ignored) { article in
                    HStack {
                        Text(article.title).lineLimit(1).foregroundStyle(Palette.secondary)
                        Spacer()
                        Button(Strings.unignore) { session.setIgnored(article, false) }
                    }
                    .font(.callout)
                    .padding(.vertical, 6)
                }
            }
        }
    }
}

private struct UnassignedTrackRow: View {
    let session: ReadingSession
    let track: AudioTrack

    @State private var showArticlePicker = false

    var body: some View {
        HStack {
            Image(systemName: "waveform").foregroundStyle(Palette.secondary)
            Text(track.displayName).lineLimit(1)
            Spacer()
            Button {
                showArticlePicker = true
            } label: {
                HStack(spacing: 6) {
                    Text(Strings.assignTo)
                    Image(systemName: "chevron.down").font(.caption2)
                }
                .font(.caption)
                .foregroundStyle(Palette.primary)
                .frame(width: 200, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Palette.hover, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .disabled(session.manifest.visibleArticles.isEmpty)
            .popover(isPresented: $showArticlePicker, arrowEdge: .bottom) {
                ArticlePickerPopover(articles: session.manifest.visibleArticles) { article in
                    session.link(article, to: track)
                    showArticlePicker = false
                }
            }
        }
        .font(.callout)
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(Palette.hover.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
        .draggable(track.id)
    }
}

struct ArticleReviewRow: View {
    @Bindable var model: AppModel
    let session: ReadingSession
    let article: Article
    let usedAudioIDs: Set<String>

    @State private var pageText: String
    @State private var isDropTargeted = false
    @State private var showAudioPicker = false
    @FocusState private var pageFocused: Bool

    init(model: AppModel, session: ReadingSession, article: Article, usedAudioIDs: Set<String>) {
        self.model = model
        self.session = session
        self.article = article
        self.usedAudioIDs = usedAudioIDs
        _pageText = State(initialValue: article.pageStart.map(String.init) ?? "")
    }

    private var track: AudioTrack? {
        article.audioStart.flatMap { session.manifest.track(id: $0.audioId) }
    }

    var body: some View {
        HStack(spacing: 12) {
            status
            Text(article.title)
                .font(.body)
                .lineLimit(1)
                .help(article.title)
                .frame(maxWidth: .infinity, alignment: .leading)
            TextField(Strings.pagePlaceholder, text: $pageText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 64)
                .focused($pageFocused)
                .onSubmit(commitPage)
                .onChange(of: pageFocused) { _, focused in
                    if !focused { commitPage() }
                }
            audioPickerButton
            Button(article.isIgnored ? Strings.unignore : Strings.ignore) {
                session.setIgnored(article, !article.isIgnored)
            }
            .font(.caption)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 6)
        .background(
            isDropTargeted ? Palette.accent.opacity(0.25) : .clear,
            in: RoundedRectangle(cornerRadius: 6)
        )
        .opacity(article.isIgnored ? 0.45 : 1)
        .contextMenu {
            Button(Strings.rename) { model.askRenameArticle(article) }
            if track != nil {
                Button(Strings.unlink) { session.link(article, to: nil) }
            }
        }
        .dropDestination(for: String.self) { items, _ in
            guard let trackID = items.first, let dropped = session.manifest.track(id: trackID) else {
                return false
            }
            session.link(article, to: dropped)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .onChange(of: article.pageStart) { _, page in
            pageText = page.map(String.init) ?? ""
        }
    }

    @ViewBuilder
    private var status: some View {
        if article.hasAudio, article.pairingMethod == .order, article.needsConfirmation {
            Button {
                session.confirm(article)
            } label: {
                HStack(spacing: 5) {
                    Circle().fill(Palette.accent).frame(width: 6, height: 6)
                    Text(Strings.pendingOrderBadge).font(.caption)
                }
                .foregroundStyle(Palette.accent)
            }
            .buttonStyle(.plain)
            .help("Click to confirm pairing")
            .frame(width: 78, alignment: .leading)
        } else if article.hasAudio, article.pairingMethod == .title, article.confirmedBy == nil {
            Button {
                session.confirm(article)
            } label: {
                HStack(spacing: 5) {
                    Circle().fill(Color.orange).frame(width: 6, height: 6)
                    Text(Strings.pendingSuggestedBadge).font(.caption)
                }
                .foregroundStyle(Color.orange)
            }
            .buttonStyle(.plain)
            .help("Click to confirm pairing")
            .frame(width: 78, alignment: .leading)
        } else if article.hasAudio {
            HStack(spacing: 5) {
                Image(systemName: "checkmark").font(.caption2)
                Text(Strings.confirmedBadge).font(.caption)
            }
            .foregroundStyle(Palette.secondary)
            .frame(width: 78, alignment: .leading)
        } else {
            Color.clear.frame(width: 78, height: 1)
        }
    }

    private var audioPickerButton: some View {
        Button {
            showAudioPicker = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "waveform")
                Text(track?.displayName ?? Strings.unmatched).lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
                    .foregroundStyle(Palette.secondary)
            }
            .font(.caption)
            .foregroundStyle(track == nil ? Palette.secondary : Palette.primary)
            .frame(width: 230, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Palette.hover, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showAudioPicker, arrowEdge: .bottom) {
            AudioTrackPickerPopover(
                tracks: session.manifest.orderedAudio,
                currentTrackID: track?.id,
                usedAudioIDs: usedAudioIDs,
                onSelect: { candidate in
                    session.link(article, to: candidate)
                    showAudioPicker = false
                }
            )
        }
    }

    private func commitPage() {
        let trimmed = pageText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if article.pageStart != nil {
                session.setPage(article, to: nil)
            }
            return
        }
        guard let parsed = Int(trimmed) else {
            pageText = article.pageStart.map(String.init) ?? ""
            return
        }
        let maxPage = max(session.manifest.pdf.pageCount, 1)
        let clamped = min(max(parsed, 1), maxPage)
        pageText = String(clamped)
        if article.pageStart != clamped {
            session.setPage(article, to: clamped)
        }
    }
}

/// Lazy searchable popover for choosing an audio track without eager `NSMenu` construction.
private struct AudioTrackPickerPopover: View {
    let tracks: [AudioTrack]
    let currentTrackID: String?
    let usedAudioIDs: Set<String>
    let onSelect: (AudioTrack?) -> Void

    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var filteredTracks: [AudioTrack] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return tracks }
        return tracks.filter { track in
            track.displayName.localizedCaseInsensitiveContains(trimmed)
                || (track.section?.localizedCaseInsensitiveContains(trimmed) ?? false)
                || (track.track.map { String($0) == trimmed } ?? false)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.secondary)
                TextField(Strings.searchTracks, text: $query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider().overlay(Palette.separator)

            if currentTrackID != nil {
                Button {
                    onSelect(nil)
                } label: {
                    HStack {
                        Image(systemName: "link.badge.plus")
                        Text(Strings.unlink)
                        Spacer()
                    }
                    .font(.callout)
                    .foregroundStyle(Palette.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Divider().overlay(Palette.separator)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    let matches = filteredTracks
                    if matches.isEmpty {
                        Text(Strings.noMatchingTracks)
                            .font(.callout)
                            .foregroundStyle(Palette.secondary)
                            .padding(12)
                    } else {
                        ForEach(matches) { candidate in
                            trackRow(candidate)
                        }
                    }
                }
                .padding(6)
            }
        }
        .frame(width: 360, height: 340)
        .background(Palette.panel)
        .onAppear { searchFocused = true }
    }

    private func trackRow(_ candidate: AudioTrack) -> some View {
        let isSelected = candidate.id == currentTrackID
        let isUnassigned = !usedAudioIDs.contains(candidate.id)
        return Button {
            onSelect(candidate)
        } label: {
            HStack(spacing: 8) {
                if let number = candidate.track {
                    Text(String(format: "%03d", number))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Palette.secondary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(candidate.displayName)
                        .font(.callout)
                        .foregroundStyle(Palette.primary)
                        .lineLimit(1)
                    if let meta = trackMetadata(candidate) {
                        Text(meta)
                            .font(.caption)
                            .foregroundStyle(Palette.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if isUnassigned {
                    Text(Strings.unassignedBadge)
                        .font(.caption2)
                        .foregroundStyle(Palette.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Palette.hover, in: Capsule())
                }
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Palette.accent)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(isSelected ? Palette.hover : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func trackMetadata(_ track: AudioTrack) -> String? {
        var parts: [String] = []
        if let section = track.section { parts.append(section) }
        if let duration = track.durationSec { parts.append(TimeFormat.clock(duration)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Lazy searchable popover for assigning an unassigned audio track to an article.
private struct ArticlePickerPopover: View {
    let articles: [Article]
    let onSelect: (Article) -> Void

    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var filteredArticles: [Article] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return articles }
        return articles.filter { article in
            article.title.localizedCaseInsensitiveContains(trimmed)
                || (article.section?.localizedCaseInsensitiveContains(trimmed) ?? false)
                || (article.pageStart.map { String($0) == trimmed } ?? false)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.secondary)
                TextField(Strings.searchArticles, text: $query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider().overlay(Palette.separator)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    let matches = filteredArticles
                    if matches.isEmpty {
                        Text(Strings.noMatches)
                            .font(.callout)
                            .foregroundStyle(Palette.secondary)
                            .padding(12)
                    } else {
                        ForEach(matches) { article in
                            Button {
                                onSelect(article)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(article.title)
                                        .font(.callout)
                                        .foregroundStyle(Palette.primary)
                                        .lineLimit(1)
                                    Text(articleMeta(article))
                                        .font(.caption)
                                        .foregroundStyle(Palette.secondary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(6)
            }
        }
        .frame(width: 340, height: 320)
        .background(Palette.panel)
        .onAppear { searchFocused = true }
    }

    private func articleMeta(_ article: Article) -> String {
        var parts: [String] = []
        if let section = article.section { parts.append(section) }
        if let page = article.pageStart { parts.append(Strings.page(page)) }
        if parts.isEmpty { parts.append(Strings.noPage) }
        return parts.joined(separator: " · ")
    }
}
