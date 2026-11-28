import Foundation
import Observation

/// Manages audio playback state: loaded track, current position, duration, play/pause, and playback speed.
///
/// Together with `ReadingSession`, this is the sole mutator of audio position so UI views never manipulate the engine directly.
@MainActor
@Observable
public final class PlaybackController {
    public private(set) var track: AudioTrack?
    public private(set) var url: URL?
    /// Current playback position in seconds.
    public private(set) var position: Double = 0
    /// Duration of the currently loaded track in seconds.
    public private(set) var duration: Double?
    public private(set) var isPlaying = false

    /// Playback speed clamped to `rateRange` (0.5x to 2.0x).
    public var rate: Double {
        didSet {
            let clamped = Self.clampedRate(rate)
            if rate != clamped {
                rate = clamped
                return
            }
            engine.rate = clamped
        }
    }

    /// Invoked when the current track finishes playing to its end.
    public var onTrackEnded: (() -> Void)?
    /// Invoked periodically during playback and after seeks.
    public var onPositionChanged: (() -> Void)?
    /// Invoked whenever `isPlaying` changes via user action or external media controls.
    public var onPlayStateChanged: ((Bool) -> Void)?
    /// Invoked when loading an audio track fails.
    public var onError: ((String) -> Void)?

    private let engine: any AudioEngine
    /// Monotonically incremented whenever playback switches tracks, seeks, or stops so stale async completions bail out.
    private var generation = 0

    public init(engine: any AudioEngine, rate: Double = 1) {
        let initialRate = Self.clampedRate(rate)
        self.engine = engine
        self.rate = initialRate
        engine.rate = initialRate
        engine.onTick = { [weak self] seconds in self?.tick(seconds) }
        engine.onPlayingChanged = { [weak self] playing in
            guard let self, self.track != nil else { return }
            let changed = (self.isPlaying != playing)
            self.isPlaying = playing
            if changed { self.onPlayStateChanged?(playing) }
        }
        engine.onEnded = { [weak self] in
            guard let self else { return }
            self.isPlaying = false
            self.onTrackEnded?()
        }
    }

    public var hasAudio: Bool { track != nil }

    public static let rateRange: ClosedRange<Double> = 0.5...2.0
    public static let skipInterval: Double = 10

    /// Starts loading/seeking asynchronously while updating track & play intent synchronously so rapid actions never drop state.
    @discardableResult
    public func startPlay(_ track: AudioTrack, at url: URL, from sec: Double, autoplay: Bool) -> Task<Void, Never> {
        generation += 1
        let mine = generation
        let isSameFile = self.url == url
        self.track = track
        self.url = url
        self.duration = track.durationSec
        self.isPlaying = autoplay
        return Task { [weak self] in
            await self?.performPlay(
                track,
                at: url,
                from: sec,
                autoplay: autoplay,
                isSameFile: isSameFile,
                generation: mine
            )
        }
    }

    /// Loads `track` (if different from the currently loaded URL), seeks to `sec`, and applies `autoplay`.
    public func play(_ track: AudioTrack, at url: URL, from sec: Double, autoplay: Bool) async {
        await startPlay(track, at: url, from: sec, autoplay: autoplay).value
    }

    private func performPlay(
        _ track: AudioTrack,
        at url: URL,
        from sec: Double,
        autoplay: Bool,
        isSameFile: Bool,
        generation mine: Int
    ) async {
        if !isSameFile {
            do {
                try await engine.load(url: url)
            } catch {
                guard mine == generation else { return }
                self.track = nil
                self.url = nil
                self.duration = nil
                self.position = 0
                self.isPlaying = false
                onError?(error.localizedDescription)
                return
            }
            guard mine == generation else { return }
        }
        let target = clamp(sec)
        await engine.seek(to: target)
        guard mine == generation else { return }
        position = target
        duration = track.durationSec ?? engine.duration
        engine.setPlaying(autoplay)
        isPlaying = autoplay
        onPositionChanged?()
    }

    public func toggle() {
        guard track != nil else {
            isPlaying = false
            return
        }
        // If already at the end of the track, restart from 0s on play.
        if !isPlaying, let duration, position >= duration - 0.05 {
            Task {
                await seek(to: 0)
                setPlaying(true)
            }
            return
        }
        setPlaying(!isPlaying)
    }

    public func setPlaying(_ playing: Bool) {
        guard !playing || track != nil else {
            isPlaying = false
            return
        }
        let changed = (isPlaying != playing)
        engine.setPlaying(playing)
        isPlaying = playing
        if changed { onPlayStateChanged?(playing) }
    }

    /// Skips forward or backward by `delta` seconds, clamped to track boundaries.
    public func skip(by delta: Double) async {
        await seek(to: position + delta)
    }

    public func seek(to seconds: Double) async {
        guard track != nil else { return }
        let target = clamp(seconds)
        await engine.seek(to: target)
        position = target
        onPositionChanged?()
    }

    public func stop() {
        generation += 1
        engine.stop()
        isPlaying = false
        track = nil
        url = nil
        position = 0
        duration = nil
    }

    private func clamp(_ seconds: Double) -> Double {
        guard seconds.isFinite else { return 0 }
        let upper = duration ?? .infinity
        return min(max(seconds, 0), max(upper, 0))
    }

    private static func clampedRate(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        return min(max(value, rateRange.lowerBound), rateRange.upperBound)
    }

    private func tick(_ seconds: Double) {
        position = seconds
        if let live = engine.duration { duration = live }
        onPositionChanged?()
    }
}
