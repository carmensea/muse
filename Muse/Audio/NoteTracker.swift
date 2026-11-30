import Foundation

/// Turns a stream of per-frame pitch estimates into Note On / Note Off messages with hysteresis,
/// so vibrato and octave flickers don't spray notes.
struct NoteTracker: Sendable {
    /// Consecutive frames a new pitch must hold before Note On (also before switching notes).
    var onsetFrames = 3
    /// Consecutive silent/unpitched frames before Note Off.
    var releaseFrames = 5
    private(set) var currentNote: UInt8?

    private var candidate: UInt8?
    private var candidateFrames = 0
    /// Loudest frame of the pending onset; becomes the Note On velocity.
    private var candidateLevel: Float = 0
    private var silentFrames = 0

    init(onsetFrames: Int = 3, releaseFrames: Int = 5) {
        self.onsetFrames = onsetFrames
        self.releaseFrames = releaseFrames
    }

    /// Feed one frame; nil means no pitch found. Returns zero, one or two messages
    /// (a note switch yields the Note Off of the old note then the Note On of the new one).
    mutating func process(_ estimate: PitchDetector.Estimate?) -> [MIDIEvent.Message] {
        guard let estimate else {
            candidate = nil
            candidateFrames = 0
            guard currentNote != nil else { return [] }
            silentFrames += 1
            return silentFrames >= releaseFrames ? flush() : []
        }
        silentFrames = 0
        let note = Self.midiNote(for: estimate.frequency)
        if note == currentNote {
            candidate = nil
            candidateFrames = 0
            return []
        }
        if note == candidate {
            candidateFrames += 1
            candidateLevel = max(candidateLevel, estimate.level)
        } else {
            candidate = note
            candidateFrames = 1
            candidateLevel = estimate.level
        }
        guard candidateFrames >= onsetFrames else { return [] }
        var messages = flush()
        currentNote = note
        messages.append(.noteOn(note: note, velocity: Self.velocity(for: candidateLevel)))
        return messages
    }

    /// Releases the current note, if any. Call on stop.
    mutating func flush() -> [MIDIEvent.Message] {
        candidate = nil
        candidateFrames = 0
        silentFrames = 0
        guard let note = currentNote else { return [] }
        currentNote = nil
        return [.noteOff(note: note, velocity: 64)]
    }

    /// 69 + 12·log2(f/440), rounded, clamped to 0...127.
    static func midiNote(for frequency: Float) -> UInt8 {
        let note = (69 + 12 * log2(frequency / 440)).rounded()
        return UInt8(min(max(note, 0), 127))
    }

    /// Maps RMS level to a Note On velocity in 30...120 on a roughly dB scale (-40 dBFS → 30, 0 dBFS → 120).
    static func velocity(for level: Float) -> UInt8 {
        let dB = min(max(20 * log10(level), -40), 0)
        return UInt8((30 + (dB + 40) / 40 * 90).rounded())
    }
}
