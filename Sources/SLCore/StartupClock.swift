import Foundation

/// Startup phase profiling behind `SL_PROFILE` (issue #106): each
/// `mark` reports the delta since the previous mark and the total
/// since `start` — the process's bsd start, so totals read as "since
/// exec". The clock is a pure value type: the time source is injected
/// and `mark` only formats a line, so slChecks can drive it with a
/// fake clock. `sl` enables it from the env var and writes the lines
/// to stderr; unset means zero cost.
public struct StartupClock {
    /// Env var that turns profiling on — read at the call site like
    /// `SL_RENDERER`, not here, so the clock stays env-free.
    public static let environmentFlag = "SL_PROFILE"

    private let start: TimeInterval
    private var previous: TimeInterval
    private let now: () -> TimeInterval

    /// `start` is the epoch instant totals count from (the process
    /// start via libproc); `now` reads the current epoch seconds.
    public init(start: TimeInterval,
                now: @escaping () -> TimeInterval) {
        self.start = start
        previous = start
        self.now = now
    }

    /// Record a phase boundary. The returned line reads
    /// `sl-profile: <label> +<delta>ms (total <total>ms)` — emit it
    /// where the caller wants it (stderr, checks, a buffer).
    public mutating func mark(_ label: String) -> String {
        let t = now()
        let delta = max(t - previous, 0)
        let total = max(t - start, 0)
        previous = t
        return String(
            format: "sl-profile: %@ +%dms (total %dms)", label,
            Int((delta * 1000).rounded()),
            Int((total * 1000).rounded()))
    }
}
