import Foundation

/// Keeps the seek bar on a seek's target while the player catches up.
///
/// After `AVPlayer.seek`, the player first reports the old position, then the spot it landed on
/// (HLS lands on a segment start, often seconds before the target). Showing both moves the bar
/// forward, back and forward again. The bar stays on the target until playback reaches it, the
/// player is paused after landing, or a time limit passes.
struct SeekBarHold {
    /// Longest the bar stays on a target without the player reaching it.
    static let maxHoldSeconds: TimeInterval = 6
    /// How close the player has to be to the target to count as arrived.
    static let arrivedWithinSeconds: Double = 1

    private var target: Double?
    private var deadline: Date = .distantPast
    private var seekFinished = false

    mutating func begin(target: Double, now: Date) {
        self.target = target
        deadline = now.addingTimeInterval(Self.maxHoldSeconds)
        seekFinished = false
    }

    mutating func finishSeek() {
        seekFinished = true
    }

    /// The position to show for the player's real position `actual`.
    mutating func displayedPosition(actual: Double, paused: Bool, now: Date) -> Double {
        guard let target else { return actual }
        let arrived = abs(actual - target) <= Self.arrivedWithinSeconds
        if arrived || now >= deadline || (seekFinished && paused) {
            self.target = nil
            return actual
        }
        return target
    }
}
