import SwiftUI

/// Debug log of incoming MIDI, newest first.
struct MIDILogView: View {
    let live: LivePerformanceModel
    let convention: OctaveConvention

    var body: some View {
        @Bindable var live = live
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("MIDI Log")
                    .font(.headline)
                Text("\(live.eventCount) events")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(live.isLogPaused ? "Resume" : "Pause") { live.isLogPaused.toggle() }
                Button("Clear") { live.clearLog() }
            }
            .buttonStyle(.borderless)
            .padding()

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(live.log.reversed()) { entry in
                        MIDILogRow(entry: entry, convention: convention)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
            }
        }
        .background(Color(white: 0.06))
    }
}

private struct MIDILogRow: View {
    let entry: MIDILogEntry
    let convention: OctaveConvention

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(String(format: "%9.3f", entry.time))
                .foregroundStyle(.tertiary)
            switch entry.kind {
            case .event(let event):
                Text("ch\(event.channel + 1)")
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .leading)
                Text(Self.describe(event.message, convention: convention))
            case .notice(let text):
                Text("\(entry.sourceName): \(text)")
                    .foregroundStyle(.orange)
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .lineLimit(1)
    }

    static func describe(_ message: MIDIEvent.Message, convention: OctaveConvention) -> String {
        func name(_ note: UInt8) -> String {
            MIDINote.name(note, convention: convention).padding(toLength: 4, withPad: " ", startingAt: 0)
        }
        switch message {
        case let .noteOn(note, velocity):
            return "Note On   \(name(note)) vel \(velocity)"
        case let .noteOff(note, velocity):
            return "Note Off  \(name(note)) vel \(velocity)"
        case let .controlChange(controller, value):
            let label = controller == MIDIController.sustain ? " (Sustain)" : ""
            return "CC \(controller)\(label) = \(value)"
        case let .programChange(program):
            return "Program   \(program)"
        case let .channelPressure(pressure):
            return "Pressure  \(pressure)"
        case let .polyPressure(note, pressure):
            return "PolyPress \(name(note)) \(pressure)"
        case let .pitchBend(value):
            return "PitchBend \(Int(value) - 8192)"
        }
    }
}
