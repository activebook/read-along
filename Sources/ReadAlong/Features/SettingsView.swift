import SwiftUI
import ReadAlongCore

/// Native macOS Settings window (`⌘,`).
struct SettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        TabView {
            generalTab
                .tabItem { Label(Strings.settingsGeneralTab, systemImage: "gearshape") }
            playbackTab
                .tabItem { Label(Strings.settingsPlaybackTab, systemImage: "headphones") }
            matchingTab
                .tabItem { Label(Strings.settingsMatchingTab, systemImage: "link") }
        }
        .frame(width: 540, height: 420)
    }

    private var generalTab: some View {
        Form {
            Toggle(Strings.settingsCopyOnImport, isOn: Binding(
                get: { model.settings.copyOnImport },
                set: { value in model.updateSettings { $0.copyOnImport = value } }
            ))
            Text(Strings.settingsCopyOnImportHelp)
                .font(.caption)
                .foregroundStyle(.secondary)

            LabeledContent(Strings.settingsLibraryFolder) {
                HStack(spacing: 10) {
                    Text(model.paths.libraryDirectory.path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button(Strings.showInFinder) {
                        model.revealLibraryFolderInFinder()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    private var playbackTab: some View {
        Form {
            Picker(Strings.settingsDefaultSpeed, selection: Binding(
                get: { model.settings.playbackRate },
                set: { rate in model.setRate(rate) }
            )) {
                ForEach(RateMenu.rates, id: \.self) { value in
                    Text(Strings.rateLabel(value)).tag(value)
                }
            }

            Picker(Strings.settingsDefaultZoom, selection: Binding(
                get: { defaultZoomChoice },
                set: { choice in
                    model.setZoom(choice == .fitPage ? .fitPage : .fitWidth)
                }
            )) {
                Text(Strings.menuZoomFitWidth).tag(DefaultZoomChoice.fitWidth)
                Text(Strings.menuZoomFitPage).tag(DefaultZoomChoice.fitPage)
            }

            Toggle(Strings.settingsAutoHideBar, isOn: Binding(
                get: { model.settings.autoHideBar },
                set: { value in model.updateSettings { $0.autoHideBar = value } }
            ))

            if model.settings.autoHideBar {
                Stepper(
                    "\(Strings.settingsAutoHideDelay): \(Int(model.settings.autoHideBarSeconds))s",
                    value: Binding(
                        get: { Int(model.settings.autoHideBarSeconds.rounded()) },
                        set: { value in model.updateSettings { $0.autoHideBarSeconds = Double(value) } }
                    ),
                    in: 2...10
                )
            }

            Toggle(Strings.settingsAutoTurnPage, isOn: Binding(
                get: { model.settings.autoTurnPage },
                set: { value in model.updateSettings { $0.autoTurnPage = value } }
            ))
        }
        .formStyle(.grouped)
        .padding()
    }

    private var matchingTab: some View {
        MatchingSettingsTab(model: model)
    }

    private enum DefaultZoomChoice: Hashable {
        case fitWidth, fitPage
    }

    private var defaultZoomChoice: DefaultZoomChoice {
        if case .fitPage = model.settings.zoomMode { return .fitPage }
        return .fitWidth
    }
}

private struct MatchingSettingsTab: View {
    @Bindable var model: AppModel

    @State private var regexInput: String = ""
    @State private var keywordsInput: String = ""
    @State private var aliasSource: String = ""
    @State private var aliasTarget: String = ""

    private var isRegexValid: Bool {
        (try? NSRegularExpression(pattern: regexInput)) != nil
    }

    var body: some View {
        Form {
            Section(Strings.settingsFilenameRegex) {
                TextField(Strings.settingsFilenameRegex, text: $regexInput)
                    .font(.system(.body, design: .monospaced))
                    .onChange(of: regexInput) { _, newValue in
                        if (try? NSRegularExpression(pattern: newValue)) != nil {
                            model.updateSettings { $0.filenamePattern = newValue }
                        }
                    }
                HStack {
                    Label(
                        isRegexValid ? Strings.settingsRegexValid : Strings.settingsRegexInvalid,
                        systemImage: isRegexValid ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(isRegexValid ? Color.green : Color.orange)
                    Spacer()
                    Button(Strings.reset) {
                        regexInput = FilenameRule.standard.pattern
                        model.updateSettings { $0.filenamePattern = FilenameRule.standard.pattern }
                    }
                    .font(.caption)
                }
            }

            Section(Strings.settingsContentsKeywords) {
                TextField(Strings.settingsContentsKeywords, text: $keywordsInput)
                    .onSubmit(commitKeywords)
                HStack {
                    Text(Strings.settingsContentsKeywordsHelp)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(Strings.reset) {
                        let defaults = Settings.defaultContentsKeywords
                        keywordsInput = defaults.joined(separator: ", ")
                        model.updateSettings { $0.contentsKeywords = defaults }
                    }
                    .font(.caption)
                }
            }

            Section(Strings.settingsSectionAliases) {
                HStack {
                    TextField(Strings.settingsAliasSourcePlaceholder, text: $aliasSource)
                    Text("→").foregroundStyle(.secondary)
                    TextField(Strings.settingsAliasTargetPlaceholder, text: $aliasTarget)
                    Button(Strings.settingsAddAlias) { addAlias() }
                        .disabled(aliasSource.trimmingCharacters(in: .whitespaces).isEmpty
                                  || aliasTarget.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                ForEach(model.settings.sectionAliases.keys.sorted(), id: \.self) { key in
                    if let target = model.settings.sectionAliases[key] {
                        HStack {
                            Text(key)
                            Text("→").foregroundStyle(.secondary)
                            Text(target)
                            Spacer()
                            Button {
                                model.updateSettings { $0.sectionAliases.removeValue(forKey: key) }
                            } label: {
                                Image(systemName: "trash").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .font(.callout)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            regexInput = model.settings.filenamePattern
            keywordsInput = model.settings.contentsKeywords.joined(separator: ", ")
        }
        .onDisappear { commitKeywords() }
    }

    private func commitKeywords() {
        let parsed = keywordsInput
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !parsed.isEmpty else { return }
        model.updateSettings { $0.contentsKeywords = parsed }
    }

    private func addAlias() {
        let src = aliasSource.trimmingCharacters(in: .whitespacesAndNewlines)
        let dst = aliasTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !src.isEmpty, !dst.isEmpty else { return }
        model.updateSettings { $0.sectionAliases[src] = dst }
        aliasSource = ""
        aliasTarget = ""
    }
}
