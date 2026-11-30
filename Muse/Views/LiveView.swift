import SwiftUI

/// The main screen for Milestone 1: connection status, sounding notes, keyboard, debug tools.
struct LiveView: View {
    let midi: MIDIManager
    let live: LivePerformanceModel
    let simulator: MIDISimulator
    let recording: RecordingController
    let store: any SessionStore
    let playback: PlaybackController

    @AppStorage("octaveConvention") private var convention: OctaveConvention = .middleC4
    @AppStorage("showLog") private var showLog = false
    @AppStorage("showSimulator") private var showSimulator = false
    @State private var showSessions = false

    var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                VStack(spacing: 20) {
                    Spacer(minLength: 0)
                    if live.notes.soundingPitches.isEmpty {
                        SoundingNotesView(
                            notes: live.notes,
                            convention: convention,
                            hasSource: !midi.sources.isEmpty || showSimulator
                        )
                    } else {
                        StaffView(held: live.notes.heldPitches, sustained: live.notes.sustainedOnlyPitches, convention: convention)
                            .frame(maxWidth: .infinity, minHeight: 260)
                    }
                    Spacer(minLength: 0)
                    RecordingControls(controller: recording)
                    if showSimulator {
                        SimulatorPanel(simulator: simulator)
                    }
                    PianoKeyboardView(
                        held: live.notes.heldPitches,
                        sustained: live.notes.sustainedOnlyPitches,
                        convention: convention,
                        onPress: showSimulator ? { simulator.noteOn($0) } : nil,
                        onRelease: showSimulator ? { simulator.noteOff($0) } : nil
                    )
                    .frame(height: 130)
                }
                .padding(24)

                if showLog {
                    Divider()
                    MIDILogView(live: live, convention: convention)
                        .frame(width: 360)
                        .transition(.move(edge: .trailing))
                }
            }
            .animation(.snappy, value: showLog)
            .animation(.snappy, value: showSimulator)
            .fullScreenCover(isPresented: $showSessions) { SessionListView(store: store, playback: playback) }
            .navigationTitle("Muse")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ConnectionStatusView(status: midi.status, sources: midi.sources)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    SustainIndicator(isDown: live.notes.isSustainPedalDown)
                    MicrophoneToggle()
                    Button {
                        showSessions = true
                    } label: {
                        Label("Sessions", systemImage: "books.vertical")
                    }
                    Button {
                        showSimulator.toggle()
                    } label: {
                        Label("Simulator", systemImage: showSimulator ? "pianokeys.inverse" : "pianokeys")
                    }
                    Button {
                        showLog.toggle()
                    } label: {
                        Label("MIDI Log", systemImage: "list.bullet.rectangle")
                    }
                    Menu {
                        Picker("Octave Naming", selection: $convention) {
                            ForEach(OctaveConvention.allCases) { Text($0.label).tag($0) }
                        }
                    } label: {
                        Label("Settings", systemImage: "ellipsis.circle")
                    }
                }
            }
        }
    }
}

/// The big note names in the middle of the screen.
private struct SoundingNotesView: View {
    let notes: LiveNoteState
    let convention: OctaveConvention
    let hasSource: Bool

    var body: some View {
        let pitches = notes.soundingPitches
        Group {
            if pitches.isEmpty {
                Text(hasSource ? "Play something" : "Connect your keyboard with USB")
                    .font(.system(size: 34, weight: .light, design: .rounded))
                    .foregroundStyle(.tertiary)
            } else {
                Text(attributedNames(pitches))
                    .font(.system(size: 72, weight: .light, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.3)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 180)
        .accessibilityLabel(pitches.isEmpty ? "No notes playing" : "Playing \(pitches.map { MIDINote.name($0, convention: convention) }.joined(separator: ", "))")
    }

    /// Held notes in full strength, pedal-sustained notes dimmed.
    private func attributedNames(_ pitches: [UInt8]) -> AttributedString {
        let held = notes.heldPitches
        var result = AttributedString()
        for (index, pitch) in pitches.enumerated() {
            if index > 0 { result += AttributedString("  ") }
            var name = AttributedString(MIDINote.name(pitch, convention: convention))
            name.foregroundColor = held.contains(pitch) ? .primary : .secondary
            result += name
        }
        return result
    }
}

private struct ConnectionStatusView: View {
    let status: MIDIManager.Status
    let sources: [MIDISource]

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 9, height: 9)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    private var color: Color {
        switch status {
        case .ready: sources.isEmpty ? Color(white: 0.4) : .green
        case .starting: .yellow
        case .failed: .red
        }
    }

    private var text: String {
        switch status {
        case .starting: "Starting MIDI…"
        case .failed(let message): message
        case .ready: sources.isEmpty ? "No MIDI input" : sources.map(\.name).joined(separator: ", ")
        }
    }
}

private struct SustainIndicator: View {
    let isDown: Bool

    var body: some View {
        Text("Pedal")
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .foregroundStyle(isDown ? Color.black : Color.secondary)
            .background(isDown ? Color.accentColor : Color.clear, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.secondary.opacity(isDown ? 0 : 0.5)))
            .accessibilityLabel(isDown ? "Sustain pedal down" : "Sustain pedal up")
    }
}
