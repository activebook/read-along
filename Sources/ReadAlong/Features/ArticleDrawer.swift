import SwiftUI
import ReadAlongCore

/// Floating article drawer (`UI-04`): overlays without resizing the PDF surface.
/// Automatically scrolls to center the chapter matching the current PDF page on open
/// and tracks page changes while open, while clearly marking both the current-page
/// chapter and the currently playing audio chapter.
struct ArticleDrawer: View {
    @Bindable var model: AppModel
    let session: ReadingSession

    @State private var filter = ""

    var body: some View {
        let pageArticleID = session.pageArticle?.id
        let audioArticleID = session.audioArticle?.id
        let focusID = pageArticleID ?? audioArticleID
        let isAudioPlaying = session.player.isPlaying
        let groups = filteredGroups

        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Palette.secondary)
                    TextField(Strings.searchArticles, text: $filter)
                        .textFieldStyle(.plain)
                        .font(.callout)
                    if let audioArticleID, audioArticleID != pageArticleID, filter.isEmpty {
                        IconButton(symbol: "waveform", help: Strings.locatePlayingAudio) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                proxy.scrollTo(audioArticleID, anchor: .center)
                            }
                        }
                    }
                    if let contentsPage = session.manifest.contentsPages.first {
                        IconButton(symbol: "list.number", help: Strings.jumpToContents) {
                            session.goToPage(contentsPage)
                            model.isDrawerOpen = false
                        }
                    }
                    IconButton(symbol: "plus", help: Strings.newArticleShort) {
                        model.askNewArticle()
                    }
                    IconButton(symbol: "xmark", help: Strings.close) { model.isDrawerOpen = false }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                Divider().overlay(Palette.separator)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if groups.isEmpty {
                            Text(Strings.noMatches)
                                .font(.callout)
                                .foregroundStyle(Palette.secondary)
                                .padding(12)
                        }
                        ForEach(groups) { group in
                            Text(group.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Palette.secondary)
                                .padding(.horizontal, 12)
                                .padding(.top, 12)
                                .padding(.bottom, 2)
                            ForEach(group.articles) { article in
                                ArticleDrawerRow(
                                    article: article,
                                    isOnCurrentPage: article.id == pageArticleID,
                                    isAudioArticle: article.id == audioArticleID,
                                    isAudioPlaying: isAudioPlaying,
                                    onJump: {
                                        session.jump(to: article)
                                        model.isDrawerOpen = false
                                    },
                                    onMarkStart: { session.markPageAsStart(for: article) },
                                    onGoToPage: article.pageStart.map { page in
                                        {
                                            session.goToPage(page)
                                            model.isDrawerOpen = false
                                        }
                                    },
                                    onRename: { model.askRenameArticle(article) },
                                    onUnlink: article.hasAudio ? { session.link(article, to: nil) } : nil,
                                    onIgnore: { session.setIgnored(article, true) }
                                )
                                .id(article.id)
                            }
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
            .onAppear {
                scrollToTarget(focusID, using: proxy, animated: false)
            }
            .onChange(of: pageArticleID) { _, newPageArticleID in
                guard filter.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                scrollToTarget(newPageArticleID ?? audioArticleID, using: proxy, animated: true)
            }
            .onChange(of: filter) { _, newFilter in
                if newFilter.trimmingCharacters(in: .whitespaces).isEmpty {
                    scrollToTarget(focusID, using: proxy, animated: false)
                }
            }
        }
        .frame(width: Palette.drawerWidth)
        .frame(maxHeight: .infinity)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.separator))
    }

    private func scrollToTarget(_ id: String?, using proxy: ScrollViewProxy, animated: Bool) {
        guard let id else { return }
        if animated {
            withAnimation(.easeInOut(duration: 0.2)) {
                proxy.scrollTo(id, anchor: .center)
            }
        } else {
            proxy.scrollTo(id, anchor: .center)
            // Ensure LazyVStack has realized rows far down the list on initial open.
            Task { @MainActor in
                await Task.yield()
                proxy.scrollTo(id, anchor: .center)
            }
        }
    }

    private var filteredGroups: [SectionGroup] {
        let keyword = filter.trimmingCharacters(in: .whitespaces)
        return session.manifest.groupedSections.compactMap { group in
            let articles = keyword.isEmpty
                ? group.articles
                : group.articles.filter { article in
                    article.title.localizedCaseInsensitiveContains(keyword)
                        || (article.section?.localizedCaseInsensitiveContains(keyword) ?? false)
                        || (article.descriptor?.localizedCaseInsensitiveContains(keyword) ?? false)
                        || (article.pageStart.map { String($0) == keyword } ?? false)
                }
            return articles.isEmpty ? nil : SectionGroup(title: group.title, articles: articles)
        }
    }
}

private struct ArticleDrawerRow: View {
    let article: Article
    let isOnCurrentPage: Bool
    let isAudioArticle: Bool
    let isAudioPlaying: Bool
    let onJump: () -> Void
    let onMarkStart: () -> Void
    let onGoToPage: (() -> Void)?
    let onRename: () -> Void
    let onUnlink: (() -> Void)?
    let onIgnore: () -> Void

    private var isHighlighted: Bool { isOnCurrentPage || isAudioArticle }

    var body: some View {
        Button(action: onJump) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(isOnCurrentPage ? Palette.paper.opacity(0.85) : .clear)
                    .frame(width: 2.5, height: 22)

                VStack(alignment: .leading, spacing: 2) {
                    Text(article.title)
                        .font(.callout.weight(isOnCurrentPage ? .medium : .regular))
                        .foregroundStyle(isHighlighted ? Palette.primary : Palette.primary.opacity(0.85))
                        .lineLimit(1)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if isAudioArticle {
                    if isAudioPlaying {
                        Image(systemName: "waveform")
                            .font(.caption)
                            .foregroundStyle(Palette.accent)
                    } else {
                        Circle().fill(Palette.accent).frame(width: 6, height: 6)
                    }
                } else if article.audioStart == nil {
                    Image(systemName: "speaker.slash")
                        .font(.caption2)
                        .foregroundStyle(Palette.secondary)
                }
            }
            .padding(.leading, 6)
            .padding(.trailing, 12)
            .padding(.vertical, 7)
            .background(
                isOnCurrentPage
                    ? Palette.hover.opacity(1.6)
                    : (isAudioArticle ? Palette.hover.opacity(0.85) : .clear),
                in: RoundedRectangle(cornerRadius: 6)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
        .contextMenu {
            Button(Strings.menuMarkStart, action: onMarkStart)
            if let page = article.pageStart, let onGoToPage {
                Button("Go to \(Strings.page(page))", action: onGoToPage)
            }
            Button(Strings.rename, action: onRename)
            if let onUnlink {
                Button(Strings.unlink, action: onUnlink)
            }
            Divider()
            Button(Strings.ignore, action: onIgnore)
        }
    }

    private var detail: String {
        var parts: [String] = []
        if let page = article.pageStart { parts.append(Strings.page(page)) }
        if isOnCurrentPage { parts.append(Strings.currentPageBadge) }
        if article.audioStart == nil { parts.append(Strings.unmatched) }
        if parts.isEmpty { parts.append(Strings.audioOnlyArticle) }
        return parts.joined(separator: " · ")
    }
}
