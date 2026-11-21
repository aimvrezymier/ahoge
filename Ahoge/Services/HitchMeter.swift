import QuartzCore

/// Turns display-link callbacks into hitch figures. Pure, so it is tested without a screen.
struct HitchMeter {
    struct LongFrame: Equatable {
        let at: CFTimeInterval        // timestamp of the late frame
        let duration: CFTimeInterval  // time since the previous frame
        let expected: CFTimeInterval  // targetTimestamp − timestamp of this callback (the current frame interval)
    }
    struct Second: Equatable {
        let at: CFTimeInterval            // end of the window
        let hitchMilliseconds: Double     // late time in the window, per second of window
        let frames: Int
    }

    private var previous: CFTimeInterval?
    private var windowStart: CFTimeInterval?
    private var lateSeconds: Double = 0
    private var frames: Int = 0

    init() {}

    /// One display-link callback. The first call (or the first after reset) only records its
    /// timestamp as the previous frame and the window start, counts no frame and returns (nil, nil).
    /// A later frame is late when its duration is at least 1.5 × expected, long when over 2 ×.
    /// Once the window is a second old, `second` is returned and a new window starts.
    mutating func frame(timestamp: CFTimeInterval, targetTimestamp: CFTimeInterval) -> (long: LongFrame?, second: Second?) {
        guard let last = previous, let start = windowStart else {
            previous = timestamp
            windowStart = timestamp
            return (nil, nil)
        }
        previous = timestamp
        let duration = timestamp - last
        let expected = targetTimestamp - timestamp
        guard expected.isFinite, expected > 0 else { return (nil, nil) }

        frames += 1
        if duration >= 1.5 * expected {
            lateSeconds += duration - expected
        }
        let long = duration > 2 * expected ? LongFrame(at: timestamp, duration: duration, expected: expected) : nil

        var second: Second?
        let length = timestamp - start
        if length >= 1 {
            second = Second(at: timestamp, hitchMilliseconds: lateSeconds * 1000 / length, frames: frames)
            windowStart = timestamp
            lateSeconds = 0
            frames = 0
        }
        return (long, second)
    }

    /// Forgets the previous frame and the window (after a pause).
    mutating func reset() {
        previous = nil
        windowStart = nil
        lateSeconds = 0
        frames = 0
    }
}
