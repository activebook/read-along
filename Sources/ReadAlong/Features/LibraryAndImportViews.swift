import SwiftUI
import ReadAlongCore

/// Library view: displays a single drop zone when empty, or the imported issue list.
struct LibraryView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(Strings.issuesHeader).font(.title2.weight(.semibold))
                Spacer()
                Button(Strings.chooseFiles) { model.chooseFilesToImport() }
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 20)

            if let notice = model.notice {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle").foregroundStyle(Palette.accent)
                    Text(notice).font(.callout).foregroundStyle(Palette.primary)
                    Spacer()
                    Button(Strings.dismiss) { model.notice = nil }
                        .font(.caption.weight(.semibold))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Palette.hover, in: RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal, 40)
                .padding(.bottom, 12)
            }

            if model.issues.isEmpty {
                emptyState
            } else {
                issueList
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "doc.richtext")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(Palette.secondary)
            Text(Strings.emptyTitle).font(.title.weight(.medium)).foregroundStyle(Palette.primary)
            Text(Strings.emptyDetail)
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Button(Strings.chooseFiles) { model.chooseFilesToImport() }
                .buttonStyle(.borderedProminent)
                .tint(Palette.accent)
                .padding(.top, 4)
            Text(Strings.supportedFormats).font(.caption).foregroundStyle(Palette.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 60)
    }

    private var issueList: some View {
        List {
            ForEach(model.issues) { issue in
                let isRecent = model.state.recentIssueID == issue.id
                let saved = model.progress(for: issue.id)
                HStack(spacing: 12) {
                    Button { model.openIssue(issue.id) } label: {
                        HStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 8) {
                                    Text(issue.title).font(.headline).foregroundStyle(Palette.primary)
                                    if isRecent {
                                        Text(Strings.continueReading)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Palette.accent, in: Capsule())
                                    }
                                }
                                Text(Strings.issueLine(issue, progress: saved))
                                    .font(.caption)
                                    .foregroundStyle(issue.pdfIsReachable ? Palette.secondary : Color.orange)
                            }
                            Spacer()
                            Text(issue.modifiedAt.formatted(date: .abbreviated, time: .omitted))
                                .font(.caption)
                                .foregroundStyle(Palette.secondary)
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(Palette.secondary)
                        }
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Menu {
                        issueMenuItems(issue)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .foregroundStyle(Palette.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
                .listRowSeparator(.hidden)
                .contextMenu {
                    issueMenuItems(issue)
                }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .padding(.horizontal, 24)
    }

    @ViewBuilder
    private func issueMenuItems(_ issue: IssueSummary) -> some View {
        Button(Strings.open) { model.openIssue(issue.id) }
        if issue.audioCount > 0 {
            Button(Strings.menuReview) { model.openIssue(issue.id, forceReview: true) }
        }
        Button(Strings.rename) { model.askRenameIssueInLibrary(issue) }
        Button(Strings.showInFinder) { model.revealIssueInFinder(issue.id) }
        Divider()
        Button(Strings.removeFromLibrary, role: .destructive) { model.askDeleteIssue(issue) }
    }
}

/// Import progress view with determinate bar, OCR skip control, and cancel action.
struct ImportingView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 18) {
            if let progress = model.importProgress {
                if let current = progress.current, let total = progress.total {
                    ProgressView(value: Double(current), total: Double(total)).frame(width: 280)
                } else {
                    ProgressView().controlSize(.large)
                }
                Text(progress.stage).font(.title3.weight(.semibold)).foregroundStyle(Palette.primary)
                Text(progress.detail)
                    .font(.callout)
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                    .opacity(progress.detail.isEmpty ? 0 : 1)

                HStack(spacing: 16) {
                    if progress.canSkip {
                        Button(Strings.skipRecognition) { model.skipRecognition() }
                            .help(Strings.skipRecognitionHint)
                    }
                    Button(Strings.cancelImport, role: .cancel) { model.cancelImport() }
                }
                .padding(.top, 4)
            } else {
                ProgressView().controlSize(.large)
                Text(Strings.preparingImport)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Palette.primary)
                Button(Strings.cancelImport, role: .cancel) { model.cancelImport() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(48)
    }
}

/// Prompts the user to select a single PDF when multiple PDFs are dropped together.
struct ChoosingPDFView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(Strings.choosePDFTitle).font(.title2.weight(.semibold)).foregroundStyle(Palette.primary)
            Text(Strings.choosePDFDetail).foregroundStyle(Palette.secondary)
            VStack(spacing: 0) {
                ForEach(model.pendingPDFs, id: \.absoluteString) { url in
                    Button { model.choosePDF(url) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "doc.richtext").foregroundStyle(Palette.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(url.lastPathComponent).foregroundStyle(Palette.primary)
                                Text(url.deletingLastPathComponent().path)
                                    .font(.caption)
                                    .foregroundStyle(Palette.secondary)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().overlay(Palette.separator)
                }
            }
            .background(Palette.hover, in: RoundedRectangle(cornerRadius: 8))
            .frame(maxWidth: 560)
            Button(Strings.cancel, role: .cancel) { model.cancelChoosing() }
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(64)
    }
}
