import Foundation

/// A deterministic, timer-free player. The scene supplies monotonic elapsed time.
/// Cancelling discards the entire sequence; no delayed completion can restart it.
final class PetAnimationPlayer {
    enum State: Equatable { case stopped, playing, finishing, finished, cancelled }
    private(set) var state: State = .stopped
    private(set) var generation: UInt64 = 0
    private(set) var revision: UInt64 = 0
    private(set) var sequence: PetAnimationSequence?
    private(set) var currentClip: PetClip?
    private(set) var frameIndex = 0
    private(set) var elapsedInFrame: TimeInterval = 0
    private var repeats = false
    private var finishRequested = false

    var frame: PetFrame? {
        guard let clip = currentClip, clip.frames.indices.contains(frameIndex) else { return nil }
        return clip.frames[frameIndex]
    }
    var phase: PetClipPhase? { currentClip?.phase }
    var elapsedInClip: TimeInterval {
        guard let currentClip else { return 0 }
        if state == .finished { return currentClip.duration }
        return currentClip.frames.prefix(frameIndex).reduce(0) { $0 + $1.duration } + elapsedInFrame
    }

    func play(_ sequence: PetAnimationSequence, repeating: Bool) {
        generation &+= 1
        self.sequence = sequence
        repeats = repeating
        finishRequested = false
        elapsedInFrame = 0
        guard let first = sequence.firstClip, !first.frames.isEmpty else {
            currentClip = nil
            state = .finished
            revision &+= 1
            return
        }
        state = .playing
        select(first)
    }

    /// Finish the current clip and play End exactly once when it is available.
    func requestFinish() {
        guard state == .playing || state == .finishing else { return }
        finishRequested = true
        state = .finishing
    }

    func cancel() {
        generation &+= 1
        sequence = nil
        currentClip = nil
        frameIndex = 0
        elapsedInFrame = 0
        finishRequested = false
        state = .cancelled
        revision &+= 1
    }

    func advance(by interval: TimeInterval) {
        guard interval.isFinite, interval > 0,
              state == .playing || state == .finishing,
              currentClip != nil else { return }
        elapsedInFrame += interval
        while let clip = currentClip, state == .playing || state == .finishing {
            // An arbitrarily long gap must not run a timer callback for every loop.
            if frameIndex == 0, repeats, !finishRequested,
               clip.loop,
               clip.duration > 0, elapsedInFrame >= clip.duration {
                elapsedInFrame.formTruncatingRemainder(dividingBy: clip.duration)
                revision &+= 1
            }
            let duration = clip.frames[frameIndex].duration
            guard duration > 0, elapsedInFrame + 0.000_000_001 >= duration else { return }
            elapsedInFrame = max(0, elapsedInFrame - duration)
            if frameIndex + 1 < clip.frames.count {
                frameIndex += 1
                revision &+= 1
            } else {
                nextClip()
            }
        }
    }

    private func select(_ clip: PetClip) {
        currentClip = clip
        frameIndex = 0
        revision &+= 1
    }

    private func nextClip() {
        guard let sequence, let currentClip else { return }
        switch currentClip.phase {
        case .start:
            if !finishRequested, let body = sequence.clip(.loop) ?? sequence.clip(.single) {
                select(body)
            } else if let ending = sequence.clip(.end) {
                select(ending)
            } else {
                finish()
            }
        case .loop, .single:
            if repeats, !finishRequested, currentClip.loop {
                select(currentClip)
            } else if let ending = sequence.clip(.end) {
                select(ending)
            } else {
                finish()
            }
        case .end:
            finish()
        }
    }

    private func finish() {
        state = .finished
        elapsedInFrame = 0
        revision &+= 1
        // Keep the final texture visible until the scene selects its next action.
    }
}
