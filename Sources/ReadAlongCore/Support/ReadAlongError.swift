import Foundation

/// 可预期、会直接展示给用户的错误。关联值只是路径或名称，仅用于展示。
public enum ReadAlongError: Error, LocalizedError, Sendable, Equatable {
    case fileNotFound(String)
    case pdfUnreadable(String)
    case noAudioFiles(String)
    case invalidPattern(String)
    case malformedFile(String)
    case ioFailed(String)

    public var errorDescription: String? {
        switch self {
        case .fileNotFound(let path): "找不到文件：\(path)"
        case .pdfUnreadable(let path): "无法读取 PDF：\(path)"
        case .noAudioFiles(let path): "这个文件夹里没有音频文件：\(path)"
        case .invalidPattern(let pattern): "文件名规则不是合法的正则表达式：\(pattern)"
        case .malformedFile(let path): "文件内容无法解析：\(path)"
        case .ioFailed(let message): message
        }
    }
}
