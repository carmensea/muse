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
    @State private var isTrimming = false
    @State private var trimStart: TimeInterval = 0
    @State private var trimEnd: TimeInterval = 0
    @State private var trimMessage: String?

    var body: some View {
        Group {
            if let session {
                VStack(spacing: 0) {
                    // Everything below the staff is fixed height; the staff gets what's left.
                    ScrollingStaffView(notes: timedNotes, position: playback.position, convention: convention)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.horizontal, 8)
                    PianoKeyboardView(held: playback.notes.heldPitches,
                                      sustained: playback.notes.sustainedOnlyPitches,
                                      convention: convention)
                        .frame(height: 110)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 12)
                    PlaybackBar(playback: playback)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 8)
                    if isTrimming {
                        trimBar(session)
                            .padding(.horizontal, 20)
                            .padding(.bottom, 8)
                    }
                    Divider()
                    details(session)
                        .frame(height: 200)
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
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    if !isTrimming, trimEnd <= trimStart { trimStart = 0; trimEnd = playback.duration }
                    isTrimming.toggle()
                } label: {
                    Label("Trim", systemImage: "scissors")
                }
                .disabled(session == nil)
            }
        }
        .animation(.snappy, value: isTrimming)
        .task {
            do {
                let loaded = try store.load(id: id)
                session = loaded
                timedNotes = StaffTimeline.notes(from: loaded.midiEvents)
                playback.load(loaded, directory: try store.directory(for: id))
                trimEnd = playback.duration
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        .onDisappear { playback.stop() }
    }

    /// A strip of the session with draggable start and end handles (the cut-away parts grayed
    /// out), the cut times with buttons to snap them to the playhead, and a button that saves
    /// the cut as a new session.
    private func trimBar(_ session: RecordingSession) -> some View {
        VStack(spacing: 8) {
            TrimRangeView(notes: timedNotes, duration: playback.duration, playhead: playback.position,
                          start: $trimStart, end: $trimEnd) { time in
                playback.seek(to: time)
            }
            HStack(spacing: 16) {
                cutPoint("Start", time: $trimStart)
                Text("Keep \((trimEnd - trimStart).clockString)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                cutPoint("End", time: $trimEnd)
                Spacer()
                if let trimMessage {
                    Text(trimMessage).font(.caption).foregroundStyle(.secondary)
                }
                Button("Save as New Session") { Task { await saveTrim(session) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(trimEnd - trimStart < TrimRangeView.minimumLength)
            }
            .font(.subheadline)
        }
        .onChange(of: trimStart) { trimMessage = nil }
        .onChange(of: trimEnd) { trimMessage = nil }
    }

    private func cutPoint(_ label: String, time: Binding<TimeInterval>) -> some View {
        HStack(spacing: 6) {
            Text("\(label) \(time.wrappedValue.clockString)").monospacedDigit()
            Button("Set to Playhead") { setCut(time, to: playback.position, isStart: label == "Start") }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Set \(label.lowercased()) to playhead")
        }
    }

    /// Snaps a cut to `position`, keeping start before end.
    private func setCut(_ time: Binding<TimeInterval>, to position: TimeInterval, isStart: Bool) {
        let minimum = TrimRangeView.minimumLength
        if isStart {
            time.wrappedValue = max(0, min(position, trimEnd - minimum))
        } else {
            time.wrappedValue = min(playback.duration, max(position, trimStart + minimum))
        }
    }

    private func saveTrim(_ session: RecordingSession) async {
        playback.pause()
        let trimmed = SessionTrimmer.trim(session, from: trimStart, to: trimEnd)
        do {
            if let audio = session.audio, let range = SessionTrimmer.audioRange(audio, start: trimStart, end: trimEnd) {
                let source = try store.directory(for: id).appending(path: audio.fileName)
                let destination = try store.directory(for: trimmed.id).appending(path: audio.fileName)
                try await SessionTrimmer.exportAudio(from: source, to: destination, range: range)
            }
            try store.save(trimmed)
            trimMessage = "Saved “\(trimmed.title)”"
        } catch {
            try? store.delete(id: trimmed.id)
            trimMessage = error.localizedDescription
        }
    }

    /// Metadata and the raw event list, in a scrolling list under the staff.
    private func details(_ session: RecordingSession) -> some View {
        List {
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
