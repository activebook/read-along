import Foundation

/// All persisted timestamps originate here.
///
/// JSON persistence uses ISO-8601 with millisecond precision whereas `Date()` carries microseconds.
/// Truncating at creation guarantees that in-memory values round-trip identically through disk.
public enum Timestamp {
    /// Current time truncated/rounded to millisecond precision.
    public static func now(_ date: Date = Date()) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded() / 1000)
    }
}

public enum TimeFormat {
    /// Formats seconds as `m:ss`, or `h:mm:ss` when at least one hour. Non-finite or negative values render as `0:00`.
    public static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
