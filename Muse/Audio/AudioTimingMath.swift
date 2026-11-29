import AVFoundation

/// Pure arithmetic that places the first captured sample on the session timeline.
enum AudioTimingMath {
    /// The host time stamped on a tap buffer, or `fallback` (taken when the buffer arrived)
    /// when the driver did not supply one.
    static func hostTime(of time: AVAudioTime, fallback: HostTime) -> HostTime {
        time.isHostTimeValid ? time.hostTime : fallback
    }

    /// Timeline offset of the first sample in a file whose first buffer was stamped
    /// `firstBufferHostTime`. The buffer's timestamp is when the audio left the input path, so
    /// the sound itself happened `inputLatency` seconds earlier.
    static func startOffset(firstBufferHostTime: HostTime, inputLatency: TimeInterval,
                            timeline: SessionTimeline) -> TimeInterval {
        timeline.offset(of: firstBufferHostTime) - inputLatency
    }
}
