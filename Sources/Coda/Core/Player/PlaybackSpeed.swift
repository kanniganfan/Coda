import Foundation

/// Host patch (倍速): one playback-speed preference shared by every `AudioPlayer`.
///
/// `AudioPlayer.rate` assignments are multiplied by `multiplier`, so existing
/// play (1), pause (0) and AutoMix transition values keep working unchanged.
final class PlaybackSpeed: @unchecked Sendable {
    static let shared = PlaybackSpeed()
    /// Offered multipliers, in the order the menu lists them.
    static let options: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3]
    private static let key = "player.playbackSpeed"

    private let lock = NSLock()
    private var stored: Float = 1

    private init() {
        let saved = UserDefaults.standard.double(forKey: Self.key)
        if saved >= 0.5, saved <= 3 { stored = Float(saved) }
    }

    var multiplier: Float {
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    func set(_ value: Double) {
        let clamped = min(max(value, 0.5), 3)
        lock.lock(); stored = Float(clamped); lock.unlock()
        UserDefaults.standard.set(clamped, forKey: Self.key)
    }

    static func title(_ value: Double) -> String {
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text + "×"
    }
}
