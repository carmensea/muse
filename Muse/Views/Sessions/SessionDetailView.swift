import SwiftUI

/// Reopens one saved session: playback, its summary and the raw event list.
struct SessionDetailView: View {
    let store: any SessionStore
    let playback: PlaybackController

    /// The session on screen. Starts as the one opened; "Save as New" switches it to the copy.
    @State private var id: UUID

    @AppStorage("octaveConvention") private var convention: OctaveConvention = .middleC4
    @State private var session: RecordingSession?
    @State private var timedNotes: [TimedNote] = []
    @State private var errorMessage: String?
    @State private var isTrimming = false
    @State private var trimStart: TimeInterval = 0
    @State private var trimEnd: TimeInterval = 0
    @State private var trimMessage: String?
    @State private var isSavingTrim = false
    /// False once the user has left this screen, so a save finishing late doesn't take over playback.
    @State private var isOnScreen = false
    @State private var isConfirmingReplace = false
    /// A brief "Saved" banner after a trim is saved.
    @State private var savedMessage: String?

    init(store: any SessionStore, id: UUID, playback: PlaybackController) {
        self.store = store
        self.playback = playback
        _id = State(initialValue: id)
    }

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
        .overlay(alignment: .top) {
            if let savedMessage {
                Label(savedMessage, systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: isTrimming)
        .animation(.snappy, value: savedMessage)
        .task {
            do {
                try show(store.load(id: id))
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        .task(id: savedMessage) {
            guard savedMessage != nil else { return }
            do { try await Task.sleep(for: .seconds(2.5)) } catch { return }
            savedMessage = nil
        }
        .onAppear { isOnScreen = true }
        .onDisappear {
            isOnScreen = false
            playback.stop()
        }
    }

    /// Puts `loaded` on screen ready to play from the start, with the trim range reset to all of it.
    private func show(_ loaded: RecordingSession) throws {
        let directory = try store.directory(for: loaded.id)
        id = loaded.id
        session = loaded
        timedNotes = StaffTimeline.notes(from: loaded.midiEvents)
        playback.load(loaded, directory: directory)
        trimStart = 0
        trimEnd = playback.duration
    }

    /// A strip of the session with draggable start and end handles (the cut-away parts grayed
    /// out), the cut times with buttons to snap them to the playhead, and buttons that save the
    /// cut over this session or as a new one.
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
                Button("Save") { isConfirmingReplace = true }
                    .buttonStyle(.bordered)
                    .disabled(!canSaveTrim)
                    .confirmationDialog("Replace this recording with the trimmed part? This can't be undone.",
                                        isPresented: $isConfirmingReplace, titleVisibility: .visible) {
                        Button("Replace", role: .destructive) {
                            Task { await saveTrim(session, as: .replacingOriginal) }
                        }
                    }
                Button("Save as New") { Task { await saveTrim(session, as: .asNewSession) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSaveTrim)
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

    private var canSaveTrim: Bool {
        !isSavingTrim && trimEnd - trimStart >= TrimRangeView.minimumLength
    }

    /// Saves the cut, then leaves trim mode showing the saved session ready to play. On failure
    /// it stays in trim mode with the error.
    private func saveTrim(_ session: RecordingSession, as mode: SessionTrimmer.SaveMode) async {
        playback.pause()
        isSavingTrim = true
        defer { isSavingTrim = false }
        do {
            let saved = try await SessionTrimmer.save(session, from: trimStart, to: trimEnd, as: mode, in: store)
            // The save is done either way; only show it if this screen still owns the player.
            guard isOnScreen, playback.session?.id == session.id else { return }
            try show(saved)
            isTrimming = false
            trimMessage = nil
            savedMessage = mode == .replacingOriginal ? "Saved" : "Saved as “\(saved.title)”"
        } catch {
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
