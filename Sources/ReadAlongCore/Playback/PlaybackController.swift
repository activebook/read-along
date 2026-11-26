import Foundation
import Observation

/// 播放控制：管“哪个文件、播到第几秒、播不播、多快”。
///
/// 它和 `ReadingSession` 一起，是仅有的会改变音频位置的代码；界面只调用这里的意图，不直接碰引擎。
@MainActor
@Observable
public final class PlaybackController {
    public private(set) var track: AudioTrack?
    public private(set) var url: URL?
    /// 当前位置（秒）
    public private(set) var position: Double = 0
    /// 当前文件的时长（秒）
    public private(set) var duration: Double?
    public private(set) var isPlaying = false
    /// 倍速，0.5–2.0
    public var rate: Double {
        didSet { engine.rate = rate }
    }

    /// 当前文件播完了。由 `ReadingSession` 决定是接下一篇还是停住
    public var onTrackEnded: (() -> Void)?
    /// 位置变了（播放中约每 0.25 秒一次，定位后也会）
    public var onPositionChanged: (() -> Void)?

    private let engine: any AudioEngine
    /// 每次换文件或定位都加一；异步操作完成后如果编号变了，说明已被更新的操作取代
    private var generation = 0

    public init(engine: any AudioEngine, rate: Double = 1) {
        self.engine = engine
        self.rate = rate
        engine.rate = rate
        engine.onTick = { [weak self] seconds in self?.tick(seconds) }
        engine.onPlayingChanged = { [weak self] playing in self?.isPlaying = playing }
        engine.onEnded = { [weak self] in
            guard let self else { return }
            self.isPlaying = false
            self.onTrackEnded?()
        }
    }

    public var hasAudio: Bool { track != nil }

    public static let rateRange: ClosedRange<Double> = 0.5...2.0
    public static let skipInterval: Double = 10

    /// 播放某个文件，从 `sec` 秒开始。同一个文件只换位置，不重新加载。
    public func play(_ track: AudioTrack, at url: URL, from sec: Double, autoplay: Bool) async {
        generation += 1
        let mine = generation
        let isSameFile = self.url == url
        self.track = track
        self.url = url
        self.duration = track.durationSec
        if !isSameFile {
            try? await engine.load(url: url)
            guard mine == generation else { return }
        }
        let target = clamp(sec)
        await engine.seek(to: target)
        guard mine == generation else { return }
        position = target
        duration = track.durationSec ?? engine.duration
        engine.setPlaying(autoplay)
        isPlaying = autoplay
        // 位置变了要告诉外面：跳篇、接下一篇之后，会话靠这一次知道音频已经进了哪一篇
        onPositionChanged?()
    }

    public func toggle() {
        // 已经播到底：再按播放从头来
        if !isPlaying, let duration, position >= duration - 0.05 {
            Task { await seek(to: 0); setPlaying(true) }
            return
        }
        setPlaying(!isPlaying)
    }

    public func setPlaying(_ playing: Bool) {
        engine.setPlaying(playing)
        isPlaying = playing
    }

    /// 前进 / 后退若干秒，停在文件边界上
    public func skip(by delta: Double) async {
        await seek(to: position + delta)
    }

    public func seek(to seconds: Double) async {
        let target = clamp(seconds)
        await engine.seek(to: target)
        position = target
        onPositionChanged?()
    }

    private func clamp(_ seconds: Double) -> Double {
        guard seconds.isFinite else { return 0 }
        let upper = duration ?? .infinity
        return min(max(seconds, 0), max(upper, 0))
    }

    private func tick(_ seconds: Double) {
        position = seconds
        if let live = engine.duration { duration = live }
        onPositionChanged?()
    }
}
