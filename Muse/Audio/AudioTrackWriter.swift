import AVFoundation

/// Appends input-tap buffers to an AAC (.m4a) file and remembers when the first one was captured.
/// `write` runs on the audio tap thread; `finish` on whichever thread stops the engine.
final class AudioTrackWriter: @unchecked Sendable {
    let fileURL: URL
    let format: AVAudioFormat

    private let lock = NSLock()
    private var file: AVAudioFile?
    private var framesWritten: AVAudioFramePosition = 0
    private var firstBufferHostTime: HostTime?
    private var error: Error?

    /// `format` is the tap format; the file keeps its sample rate and channel count.
    init(fileURL: URL, format: AVAudioFormat) throws {
        self.fileURL = fileURL
        self.format = format
        file = try AVAudioFile(forWriting: fileURL, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
        ], commonFormat: format.commonFormat, interleaved: format.isInterleaved)
    }

    /// The first write error, if any. Later buffers are still attempted.
    var lastError: Error? { lock.withLock { error } }

    func write(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime) {
        let arrived = HostClock.now()
        lock.lock()
        defer { lock.unlock() }
        guard let file else { return }
        if firstBufferHostTime == nil {
            firstBufferHostTime = AudioTimingMath.hostTime(of: time, fallback: arrived)
        }
        do {
            try file.write(from: buffer)
            framesWritten += AVAudioFramePosition(buffer.frameLength)
        } catch {
            self.error = error
        }
    }

    /// Closes the file and returns its metadata, or nil if no frames were written.
    func finish(timeline: SessionTimeline, inputLatency: TimeInterval) -> AudioTrack? {
        lock.lock()
        defer { lock.unlock() }
        file = nil // AVAudioFile finalizes the container on dealloc; close() needs iOS 18.
        guard framesWritten > 0, let firstBufferHostTime else { return nil }
        return AudioTrack(
            fileName: fileURL.lastPathComponent,
            startOffset: AudioTimingMath.startOffset(
                firstBufferHostTime: firstBufferHostTime, inputLatency: inputLatency, timeline: timeline),
            duration: Double(framesWritten) / format.sampleRate,
            sampleRate: format.sampleRate)
    }
}
