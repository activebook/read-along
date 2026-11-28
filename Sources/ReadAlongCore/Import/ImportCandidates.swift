import Foundation

/// Categorizes dropped or selected URLs into PDFs, supported audio files, and unsupported items.
/// Expands regular folders (skipping packages and hidden files) and deduplicates symlinked paths.
public struct ImportCandidates: Hashable, Sendable {
    public var pdfs: [URL]
    public var audio: [URL]
    /// Non-hidden files/packages that are neither PDFs nor supported audio formats.
    public var unsupported: [URL]

    public init(pdfs: [URL] = [], audio: [URL] = [], unsupported: [URL] = []) {
        self.pdfs = pdfs
        self.audio = audio
        self.unsupported = unsupported
    }

    public static let pdfExtension = "pdf"
    /// Recursion cap to avoid deep traversal if a user drops a home or root folder.
    public static let maxDepth = 4

    public var isEmpty: Bool { pdfs.isEmpty && audio.isEmpty }

    public static func scan(_ urls: [URL], audioExtensions: Set<String>) async -> ImportCandidates {
        await Task.detached(priority: .userInitiated) {
            scanSynchronously(urls, audioExtensions: audioExtensions)
        }.value
    }

    public static func scanSynchronously(_ urls: [URL], audioExtensions: Set<String>) -> ImportCandidates {
        var result = ImportCandidates()
        var seen = Set<String>()
        let fm = FileManager.default

        func visit(_ url: URL, depth: Int) {
            guard depth <= maxDepth, !url.lastPathComponent.hasPrefix(".") else { return }
            guard seen.insert(url.resolvingSymlinksInPath().standardizedFileURL.path).inserted else { return }

            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            if values?.isDirectory == true, values?.isPackage != true {
                let children = (try? fm.contentsOfDirectory(
                    at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                for child in children.sorted(by: { $0.path < $1.path }) { visit(child, depth: depth + 1) }
                return
            }
            let ext = url.pathExtension.lowercased()
            if ext == pdfExtension {
                result.pdfs.append(url)
            } else if audioExtensions.contains(ext) {
                result.audio.append(url)
            } else {
                result.unsupported.append(url)
            }
        }

        for url in urls.sorted(by: { $0.path < $1.path }) { visit(url, depth: 0) }
        return result
    }
}
