import Foundation

/// Recoverable, user-facing errors. Associated values contain only paths, patterns, or messages for display.
public enum ReadAlongError: Error, LocalizedError, Sendable, Equatable {
    case fileNotFound(String)
    case pdfUnreadable(String)
    case noAudioFiles(String)
    case invalidPattern(String)
    case malformedFile(String)
    case unsupportedSchema(String, Int)
    case ioFailed(String)

    public var errorDescription: String? {
        switch self {
        case .fileNotFound(let path):
            "File not found: \(path)"
        case .pdfUnreadable(let path):
            "Unable to read PDF: \(path)"
        case .noAudioFiles(let path):
            path.isEmpty
                ? "No supported audio files were found."
                : "No supported audio files found in folder: \(path)"
        case .invalidPattern(let pattern):
            "Invalid filename regular expression: \(pattern)"
        case .malformedFile(let path):
            "Corrupted or unsupported file: \(path)"
        case .unsupportedSchema(let path, let version):
            "Unsupported manifest schema version (\(version)): \(path)"
        case .ioFailed(let message):
            message
        }
    }
}
