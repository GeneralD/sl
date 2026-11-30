import SLCore
import SLTestKit

public let startupClockChecks: [Check] = [
    Check("when marks land on a fake clock each reports the delta since the previous mark and the total since start") {
        var t = 100.0
        var clock = StartupClock(start: 100) { t }
        t = 100.05
        let first = clock.mark("argv")
        t = 100.30
        let second = clock.mark("loco")
        try expect(first.contains("argv"), "label missing: \(first)")
        try expect(first.contains("+50ms"), "first delta: \(first)")
        try expect(first.contains("(total 50ms)"), "first total: \(first)")
        try expect(second.contains("+250ms"), "second delta: \(second)")
        try expect(second.contains("(total 300ms)"),
                   "second total: \(second)")
    },
    Check("when the profiling flag is named it reads SL_PROFILE") {
        try expectEqual(StartupClock.environmentFlag, "SL_PROFILE")
    },
]
