import Foundation
import AVFoundation
import Observation

@MainActor
@Observable
final class PlayerModel {
    private(set) var player: AVPlayer?
    var currentTime: Double = 0
    var duration: Double = 0
    var isPlaying = false
    var rate: Float = 1.0
    private var observer: Any?

    func load(_ url: URL, duration: Double) {
        guard player == nil else { return }
        let p = AVPlayer(url: url)
        player = p
        self.duration = duration
        observer = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                self?.currentTime = t.seconds
                self?.isPlaying = (self?.player?.rate ?? 0) > 0
            }
        }
    }

    func toggle() {
        guard let p = player else { return }
        if p.rate > 0 { p.pause(); isPlaying = false } else { p.playImmediately(atRate: rate); isPlaying = true }
    }

    func seek(_ seconds: Double) {
        let s = min(max(0, seconds), max(duration, 0))
        player?.seek(to: CMTime(seconds: s, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = s
    }

    func skip(_ delta: Double) { seek(currentTime + delta) }

    func setRate(_ r: Float) {
        rate = r
        if isPlaying { player?.rate = r }
    }

    func stop() {
        player?.pause()
        if let observer { player?.removeTimeObserver(observer) }
        observer = nil
        player = nil
    }
}
