import Foundation
import CryptoKit

/// Streaming SHA-256 checksum used for stable issue/track IDs and file integrity checks.
public enum Hashing {
    public static func sha256(of url: URL, chunkSize: Int = 1 << 20) throws -> String {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ReadAlongError.fileNotFound(url.path)
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try handle.read(upToCount: chunkSize), !data.isEmpty {
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
