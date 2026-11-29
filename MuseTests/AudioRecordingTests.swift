import AVFoundation
import Testing
@testable import Muse

struct AudioRecordingTests {
    private let latency = 0.012

    @Test func startOffsetSubtractsInputLatency() {
        let timeline = SessionTimeline(startHostTime: 1_000_000, startedAt: .now)
        let buffer = AVAudioTime(hostTime: 3_000_000)
        let first = AudioTimingMath.hostTime(of: buffer, fallback: 0)
        #expect(first == 3_000_000)
        let offset = AudioTimingMath.startOffset(firstBufferHostTime: first, inputLatency: latency, timeline: timeline)
        #expect(offset == HostClock.seconds(fromTicks: 2_000_000) - latency)
        // A buffer stamped before Record lands at a negative offset rather than being clamped.
        #expect(AudioTimingMath.startOffset(firstBufferHostTime: 500_000, inputLatency: 0, timeline: timeline) < 0)
    }

    @Test func fallsBackToArrivalTimeWithoutHostTime() {
        let sampleOnly = AVAudioTime(sampleTime: 0, atRate: 48_000)
        #expect(!sampleOnly.isHostTimeValid)
        #expect(AudioTimingMath.hostTime(of: sampleOnly, fallback: 42) == 42)
    }

    @Test func writesReadableM4AAndBuildsTrack() throws {
        let url = tempURL()
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let writer = try AudioTrackWriter(fileURL: url, format: format)

        let frames: AVAudioFrameCount = 4_800
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for i in 0..<Int(frames) {
            buffer.floatChannelData![0][i] = sinf(Float(i) * 2 * .pi * 440 / 48_000) * 0.5
        }
        writer.write(buffer, at: AVAudioTime(hostTime: 2_000_000))
        writer.write(buffer, at: AVAudioTime(hostTime: 2_100_000))

        let timeline = SessionTimeline(startHostTime: 1_000_000, startedAt: .now)
        let track = try #require(writer.finish(timeline: timeline, inputLatency: latency))
        #expect(track.fileName == url.lastPathComponent)
        #expect(track.sampleRate == 48_000)
        #expect(track.duration == 0.2)
        #expect(track.startOffset == HostClock.seconds(fromTicks: 1_000_000) - latency)
        #expect(writer.lastError == nil)

        let readBack = try AVAudioFile(forReading: url)
        #expect(readBack.fileFormat.formatDescription.audioStreamBasicDescription?.mFormatID == kAudioFormatMPEG4AAC)
        #expect(readBack.fileFormat.sampleRate == 48_000)
        #expect(readBack.fileFormat.channelCount == 1)
        #expect(readBack.length == AVAudioFramePosition(frames) * 2)
    }

    @Test func noFramesMeansNoTrack() throws {
        let url = tempURL()
        let writer = try AudioTrackWriter(fileURL: url, format: AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!)
        #expect(writer.finish(timeline: SessionTimeline(), inputLatency: 0) == nil)
    }

    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
    }
}
