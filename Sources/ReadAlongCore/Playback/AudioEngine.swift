import AVFoundation
import Foundation

/// Minimal playback engine abstraction. `PlaybackController` depends only on this protocol so tests can inject a mock.
@MainActor
public protocol AudioEngine: AnyObject {
    var isPlaying: Bool { get }
    /// Current playback position in seconds (0 when no file is loaded).
    var position: Double { get }
    /// Loaded track duration in seconds, or `nil` while unavailable.
    var duration: Double? { get }
    /// Playback speed; alters tempo without shifting pitch.
    var rate: Double { get set }
    func load(url: URL) async throws
    func setPlaying(_ playing: Bool)
    func seek(to seconds: Double) async
    func stop()
    /// Periodic playback position callback (~every 0.25s while playing).
    var onTick: (@MainActor (Double) -> Void)? { get set }
    /// Invoked when playback state changes externally (e.g. system media keys).
    var onPlayingChanged: (@MainActor (Bool) -> Void)? { get set }
    /// Invoked when playback reaches the end of the loaded file.
    var onEnded: (@MainActor () -> Void)? { get set }
}

/// Local audio playback engine backed by `AVPlayer`.
///
/// Speed is applied via `player.rate` rather than `player.play()`, since `play()` resets speed to 1.0x.
@MainActor
public final class AVPlayerEngine: NSObject, AudioEngine {
    private var player: AVPlayer?
    private var timeObserver: Any?
    private var rateObservation: NSKeyValueObservation?
    private var endedObserver: NSObjectProtocol?
    private var loadGeneration = 0

    public var onTick: (@MainActor (Double) -> Void)?
    public var onPlayingChanged: (@MainActor (Bool) -> Void)?
    public var onEnded: (@MainActor () -> Void)?

    public var isPlaying: Bool { (player?.rate ?? 0) > 0 }

    public var position: Double {
        let seconds = player?.currentTime().seconds ?? 0
        return seconds.isFinite ? seconds : 0
    }

    public var duration: Double? {
        let seconds = player?.currentItem?.duration.seconds ?? .nan
        return seconds.isFinite && seconds > 0 ? seconds : nil
    }

    public var rate: Double = 1 {
        didSet { applyRate() }
    }

    /// Tracks intended playback state independently from transient buffering pauses.
    private var wantsPlaying = false

    public override init() {
        super.init()
    }

    public func load(url: URL) async throws {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ReadAlongError.fileNotFound(url.path)
        }
        loadGeneration += 1
        let currentLoad = loadGeneration

        let asset = AVURLAsset(url: url)
        let playable: Bool
        do {
            (playable, _) = try await asset.load(.isPlayable, .duration)
        } catch {
            throw ReadAlongError.malformedFile(url.path)
        }
        guard playable else {
            throw ReadAlongError.malformedFile(url.path)
        }
        // Ignore superseded loads if another track was requested or stopped while inspecting the asset.
        guard currentLoad == loadGeneration else { return }

        tearDown()
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .timeDomain
        let player = AVPlayer(playerItem: item)
        self.player = player

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.onTick?(time.seconds) }
        }
        endedObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.onEnded?() }
        }
        rateObservation = player.observe(\.rate, options: [.new]) { [weak self] observed, _ in
            let playing = observed.rate > 0
            Task { @MainActor in self?.onPlayingChanged?(playing) }
        }
        applyRate()
    }

    public func setPlaying(_ playing: Bool) {
        wantsPlaying = playing
        applyRate()
    }

    public func seek(to seconds: Double) async {
        guard let player else { return }
        let clamped = max(0, seconds)
        await player.seek(
            to: CMTime(seconds: clamped, preferredTimescale: 600),
            toleranceBefore: CMTime(seconds: 0.05, preferredTimescale: 600),
            toleranceAfter: CMTime(seconds: 0.05, preferredTimescale: 600)
        )
    }

    public func stop() {
        loadGeneration += 1
        wantsPlaying = false
        tearDown()
    }

    private func applyRate() {
        player?.rate = wantsPlaying ? Float(rate) : 0
    }

    private func tearDown() {
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        if let endedObserver { NotificationCenter.default.removeObserver(endedObserver) }
        timeObserver = nil
        endedObserver = nil
        rateObservation?.invalidate()
        rateObservation = nil
        player?.pause()
        player = nil
    }
}
