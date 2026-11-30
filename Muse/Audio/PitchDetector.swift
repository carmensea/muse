/// Monophonic fundamental-frequency estimate for one frame of audio. YIN (de Cheveigné & Kawahara 2002)
/// with the cumulative mean normalised difference and parabolic interpolation.
struct PitchDetector: Sendable {
    struct Estimate: Equatable, Sendable {
        var frequency: Float   // Hz
        var level: Float       // RMS of the frame, 0...1 (full scale)
    }
    var sampleRate: Double
    /// Frames quieter than this RMS return nil (noise gate).
    var minimumLevel: Float = 0.01
    /// YIN aperiodicity threshold; frames with no dip below it return nil.
    var threshold: Float = 0.15
    var minimumFrequency: Float = 50    // Hz, ~G1
    var maximumFrequency: Float = 2_100 // Hz, ~C7

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
    }

    /// `samples` is mono float PCM. Returns nil for silence, noise or frequencies out of range.
    func estimate(_ samples: UnsafeBufferPointer<Float>) -> Estimate? {
        let count = samples.count
        guard let base = samples.baseAddress, count >= 4 else { return nil }

        var energy: Float = 0
        for i in 0..<count { energy += base[i] * base[i] }
        let level = (energy / Float(count)).squareRoot()
        guard level >= minimumLevel else { return nil }

        // Difference function over a half-frame window; the largest lag must leave room for lag + 1.
        let window = count / 2
        let maxLag = min(Int(sampleRate / Double(minimumFrequency)), window - 1)
        let minLag = max(2, Int(sampleRate / Double(maximumFrequency)))
        guard minLag < maxLag else { return nil }

        // d[lag] for 1...maxLag + 1, normalised in place to the cumulative mean (d[0] is unused).
        // Lags below minLag are cheap and still needed so the cumulative mean matches standard YIN.
        var d = [Float](repeating: 0, count: maxLag + 2)
        var runningSum: Float = 0
        for lag in 1...(maxLag + 1) {
            var sum: Float = 0
            for j in 0..<window {
                let diff = base[j] - base[j + lag]
                sum += diff * diff
            }
            runningSum += sum
            d[lag] = runningSum > 0 ? sum * Float(lag) / runningSum : 1
        }

        // First lag that dips below the threshold, then walk down to the local minimum.
        var lag = minLag
        while lag <= maxLag, d[lag] >= threshold { lag += 1 }
        guard lag <= maxLag else { return nil }
        while lag < maxLag, d[lag + 1] < d[lag] { lag += 1 }

        // Parabolic interpolation between the neighbouring lags.
        let a = d[lag - 1], b = d[lag], c = d[lag + 1]
        let denominator = a - 2 * b + c
        let refined = Float(lag) + (denominator != 0 ? (a - c) / (2 * denominator) : 0)

        let frequency = Float(sampleRate) / refined
        guard frequency >= minimumFrequency, frequency <= maximumFrequency else { return nil }
        return Estimate(frequency: frequency, level: level)
    }
}
