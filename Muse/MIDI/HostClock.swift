import Darwin

/// Conversions between Mach host time ticks and seconds.
enum HostClock {
    /// Nanoseconds per host tick. On Apple silicon a tick is not 1 ns, so this must be queried.
    private static let nanosecondsPerTick: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom)
    }()

    static func now() -> HostTime {
        mach_absolute_time()
    }

    static func seconds(fromTicks ticks: UInt64) -> Double {
        Double(ticks) * nanosecondsPerTick / 1_000_000_000
    }

    static func ticks(fromSeconds seconds: Double) -> UInt64 {
        UInt64(max(0, seconds) * 1_000_000_000 / nanosecondsPerTick)
    }

    /// Signed interval from `start` to `end` in seconds.
    static func seconds(from start: HostTime, to end: HostTime) -> Double {
        end >= start
            ? seconds(fromTicks: end - start)
            : -seconds(fromTicks: start - end)
    }
}
