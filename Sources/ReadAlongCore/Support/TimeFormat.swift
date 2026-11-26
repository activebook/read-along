import Foundation

/// 所有写进数据文件的时间都从这里取。
///
/// 落盘用的是 ISO-8601 毫秒精度，而 `Date()` 带到微秒：直接用的话，“内存里的值”和“读回来的值”
/// 永远差一点点，任何“保存后读回应当相等”的保证都做不到。所以在入口处就统一到毫秒。
public enum Timestamp {
    /// 当前时间，精确到毫秒
    public static func now(_ date: Date = Date()) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded() / 1000)
    }
}

public enum TimeFormat {
    /// 秒数 → `m:ss`，满一小时用 `h:mm:ss`。非有限值与负数按 0 处理。
    public static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
