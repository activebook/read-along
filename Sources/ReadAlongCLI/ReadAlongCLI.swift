import Foundation
import ReadAlongCore

/// Headless CLI utility for importing, listing, and inspecting issues in the ReadAlong library.
///
///     readalong-cli import <pdf-or-folder>... [--reference]   Import issue (copies by default; --reference links in place)
///     readalong-cli list                                     List issues in the library
///     readalong-cli show <issue-id>                          Print articles and paired audio tracks for an issue
///     readalong-cli delete <issue-id>                        Remove an issue from the library
///
/// Honors `READALONG_TEST_ROOT` identically to the GUI application.
@main
struct ReadAlongCLI {
    static let usage = """
    Usage:
      readalong-cli import <pdf-or-folder>... [--reference]
      readalong-cli list
      readalong-cli show <issue-id>
      readalong-cli delete <issue-id>
      readalong-cli --help
    """

    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        let paths = AppPaths.standard()
        let library = LibraryStore(paths: paths)

        switch arguments.first {
        case "--help", "-h":
            print(usage)
            return
        case "import":
            await runImport(arguments.dropFirst(), paths: paths, library: library)
        case "list":
            let issues = library.summaries()
            guard !issues.isEmpty else {
                print("Library is empty.")
                return
            }
            for issue in issues {
                let status = issue.pdfIsReachable ? "" : " [PDF missing]"
                print("\(issue.id)  \(issue.title)  \(issue.pageCount) pages · \(issue.articleCount) articles · \(issue.audioCount) audio\(status)")
            }
        case "show":
            guard arguments.count > 1 else {
                fail("Usage: readalong-cli show <issue-id> (run `readalong-cli list` to see issue IDs)")
            }
            do {
                let manifest = try library.loadManifest(id: arguments[1])
                print("\(manifest.title)  \(manifest.pdf.pageCount) pages  \(manifest.audio.count) audio tracks")
                for article in manifest.orderedArticles {
                    let page = article.pageStart.map(String.init) ?? "-"
                    let audio = article.audioStart.flatMap { manifest.track(id: $0.audioId)?.displayName } ?? "-"
                    let marker = article.isIgnored ? " [ignored]" : ""
                    print("  p\(page)\t\(article.section ?? "-")\t\(article.title)\(marker)\t<- \(audio)")
                }
            } catch {
                fail(error.localizedDescription)
            }
        case "delete":
            guard arguments.count > 1 else {
                fail("Usage: readalong-cli delete <issue-id>")
            }
            do {
                try library.deleteIssue(id: arguments[1])
                print("Removed issue \(arguments[1]).")
            } catch {
                fail(error.localizedDescription)
            }
        default:
            fail(usage)
        }
    }

    private static func runImport(_ arguments: ArraySlice<String>, paths: AppPaths, library: LibraryStore) async {
        var inputs: [URL] = []
        var copy = true
        for argument in arguments {
            if argument == "--reference" {
                copy = false
            } else {
                inputs.append(URL(fileURLWithPath: argument))
            }
        }
        guard !inputs.isEmpty else { fail("import requires at least one PDF or folder path") }

        let settings = ImportSettings()
        let candidates = await ImportCandidates.scan(inputs, audioExtensions: settings.audioExtensions)
        guard candidates.pdfs.count == 1 else {
            fail("Expected exactly 1 PDF file, found \(candidates.pdfs.count)")
        }
        let importer = IssueImporter(paths: paths, settings: settings)
        let report: @Sendable (ImportProgress) -> Void = { progress in
            var line = progress.stage
            if let current = progress.current, let total = progress.total { line += " \(current)/\(total)" }
            if !progress.detail.isEmpty { line += " · \(progress.detail)" }
            FileHandle.standardError.write(Data((line + "\n").utf8))
        }
        do {
            let pdf = try await importer.importPDF(
                url: candidates.pdfs[0], copy: copy, progress: report, skipRecognition: { false }
            )
            var manifest = pdf.manifest
            if !candidates.audio.isEmpty {
                let audio = try await importer.importAudio(
                    files: candidates.audio, into: manifest, extraction: pdf.extraction, copy: copy, progress: report
                )
                manifest = audio.manifest
            }
            try library.saveManifest(manifest)
            print("Imported \(manifest.title): \(manifest.visibleArticles.count) articles, \(manifest.audio.count) audio tracks, id = \(manifest.id)")
            if !candidates.unsupported.isEmpty {
                print("Ignored \(candidates.unsupported.count) unsupported file(s)")
            }
        } catch {
            fail("Import failed: \(error.localizedDescription)")
        }
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(64)
    }
}
