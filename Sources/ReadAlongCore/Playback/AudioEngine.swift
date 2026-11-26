import AVFoundation
import Foundation

/// 播放引擎的最小接口。播放状态机只依赖它，测试时换成假引擎。
@MainActor
public protocol AudioEngine: AnyObject {
    var isPlaying: Bool { get }
    /// 当前播放位置（秒）；没有加载文件时为 0
    var position: Double { get }
    /// 已加载文件的时长（秒）；还读不到时为 nil
    var duration: Double? { get }
    /// 倍速。只改变快慢，不改变音调
    var rate: Double { get set }
    /// 打开一个文件
    func load(url: URL) async throws
    func setPlaying(_ playing: Bool)
    /// 定位到某一秒
    func seek(to seconds: Double) async
    /// 播放中的位置回调，约每 0.25 秒一次
    var onTick: (@MainActor (Double) -> Void)? { get set }
    /// 播放 / 暂停状态被外部改变时（系统媒体键等）
    var onPlayingChanged: (@MainActor (Bool) -> Void)? { get set }
    /// 播到文件末尾
    var onEnded: (@MainActor () -> Void)? { get set }
}

/// 用 AVPlayer 播放本地文件。
///
/// 快慢直接通过 `rate` 设置而不是调用 `play()`：`play()` 会把速率重置为 1 倍速，
/// 而 AVPlayer 改变速率时默认保持音调不变。
@MainActor
public final class AVPlayerEngine: NSObject, AudioEngine {
    private var player: AVPlayer?
    private var timeObserver: Any?
    private var rateObservation: NSKeyValueObservation?
    private var endedObserver: NSObjectProtocol?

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

    /// 记住“应该在播”。`rate` 会因为临时缓冲短暂归零，不能拿它当播放意图
    private var wantsPlaying = false

    public override init() {
        super.init()
    }

    public func load(url: URL) async throws {
        tearDown()
        let item = AVPlayerItem(url: url)
        item.audioTimePitchAlgorithm = .spectral
        let player = AVPlayer(playerItem: item)
        self.player = player

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            // 回调固定在主队列上派发
            MainActor.assumeIsolated { self?.onTick?(time.seconds) }
        }
        endedObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.onEnded?() }
        }
        rateObservation = player.observe(\.rate, options: [.new]) { [weak self] observed, _ in
            let playing = observed.rate > 0
            Task { @MainActor in self?.onPlayingChanged?(playing) }
        }
        applyRate()
        // 先把时长读出来，这样加载完就能判断边界
        _ = try? await item.asset.load(.duration)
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
            toleranceAfter: CMTime(seconds: 0.05, preferredTimescale: 600))
    }

    private func applyRate() {
        player?.rate = wantsPlaying ? Float(rate) : 0
    }

    private func tearDown() {
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        if let endedObserver { NotificationCenter.default.removeObserver(endedObserver) }
        timeObserver = nil
        endedObserver = nil
        rateObservation = nil
        player?.pause()
        player = nil
    }
}
