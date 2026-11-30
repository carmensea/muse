import SwiftUI

/// Reopens one saved session: playback, its summary and the raw event list.
struct SessionDetailView: View {
    let store: any SessionStore
    let id: UUID
    let playback: PlaybackController

    @AppStorage("octaveConvention") private var convention: OctaveConvention = .middleC4
    @State private var session: RecordingSession?
    @State private var timedNotes: [TimedNote] = []
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if let session {
                List {
                    Section {
                        ScrollingStaffView(notes: timedNotes, position: playback.position, convention: convention)
                            .frame(maxWidth: .infinity, minHeight: 300)
                            .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 0, trailing: 8))
                        PlaybackBar(playback: playback)
                    }
                    Section {
                        LabeledContent("Date", value: session.startedAt,
                                       format: .dateTime.year().month().day().hour().minute())
                        LabeledContent("Duration", value: session.duration.clockString)
                        LabeledContent("Notes", value: "\(session.noteCount)")
                        LabeledContent("Audio", value: session.audio.map { "\($0.duration.clockString) at \(Int($0.sampleRate)) Hz" } ?? "None")
                    }
                    Section("Events (\(session.midiEvents.count))") {
                        ForEach(session.midiEvents.indices, id: \.self) { index in
                            EventRow(event: session.midiEvents[index], convention: convention)
                        }
                    }
                }
            } else if let errorMessage {
                ContentUnavailableView("Couldn't Open Session", systemImage: "exclamationmark.triangle",
                                       description: Text(errorMessage))
            } else {
                ProgressView()
            }
        }
        .navigationTitle(session?.title ?? "Session")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                let loaded = try store.load(id: id)
                session = loaded
                timedNotes = StaffTimeline.notes(from: loaded.midiEvents)
                playback.load(loaded, directory: try store.directory(for: id))
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        .onDisappear { playback.stop() }
    }
}

private struct EventRow: View {
    let event: RecordedMIDIEvent
    let convention: OctaveConvention

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(String(format: "%8.3f", event.time))
                .foregroundStyle(.tertiary)
            Text("ch\(event.channel + 1)")
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .leading)
            Text(description)
        }
        .font(.system(size: 13, design: .monospaced))
        .lineLimit(1)
    }

    // shortcut: duplicates MIDILogRow.describe, which is private to MIDILogView; share it when that file is next touched.
    private var description: String {
        func name(_ note: UInt8) -> String { MIDINote.name(note, convention: convention) }
        switch event.message {
        case let .noteOn(note, velocity): return "Note On  \(name(note)) vel \(velocity)"
        case let .noteOff(note, velocity): return "Note Off \(name(note)) vel \(velocity)"
        case let .controlChange(controller, value):
            return "CC \(controller)\(controller == MIDIController.sustain ? " (Sustain)" : "") = \(value)"
        case let .programChange(program): return "Program \(program)"
        case let .channelPressure(pressure): return "Pressure \(pressure)"
        case let .polyPressure(note, pressure): return "PolyPress \(name(note)) \(pressure)"
        case let .pitchBend(value): return "PitchBend \(Int(value) - 8192)"
        }
    }
}
