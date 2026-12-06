import SwiftUI

/// The main screen for Milestone 1: connection status, sounding notes, keyboard, debug tools.
struct LiveView: View {
    let midi: MIDIManager
    let live: LivePerformanceModel
    let simulator: MIDISimulator
    let recording: RecordingController
    let store: any SessionStore
    let playback: PlaybackController
    let pitchInput: MicrophonePitchInput

    @AppStorage("octaveConvention") private var convention: OctaveConvention = .middleC4
    @AppStorage("showLog") private var showLog = false
    @AppStorage("showSimulator") private var showSimulator = false
    @AppStorage("inputMode") private var inputMode: InputMode = .midi
    @State private var showSessions = false
    @State private var isChoosingJamSession = false
    @State private var showAcknowledgements = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                VStack(spacing: 20) {
                    Spacer(minLength: 0)
                    Group {
                        if recording.isRecording {
                            ScrollingStaffView(notes: StaffTimeline.notes(from: recording.takeEvents),
                                               position: recording.position, convention: convention)
                        } else {
                            StaffView(held: live.notes.heldPitches, sustained: live.notes.sustainedOnlyPitches, convention: convention)
                                .overlay(alignment: .bottom) {
                                    if live.notes.soundingPitches.isEmpty {
                                        Text(idleHint)
                                            .font(.system(size: 22, weight: .light, design: .rounded))
                                            .foregroundStyle(.tertiary)
                                            .multilineTextAlignment(.center)
                                    }
                                }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 260)
                    Spacer(minLength: 0)
                    JamSeshBanner(recording: recording, store: store)
                    RecordingControls(controller: recording)
                    if showSimulator {
                        SimulatorPanel(simulator: simulator)
                    }
                    if inputMode == .touch {
                        PianoKeyboardView(
                            held: live.notes.heldPitches,
                            sustained: live.notes.sustainedOnlyPitches,
                            convention: convention,
                            onPress: { simulator.noteOn($0) },
                            onRelease: { simulator.noteOff($0) }
                        )
                        .frame(height: 130)
                    }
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
            .animation(.snappy, value: inputMode)
            .task(id: shouldListen) {
                if shouldListen { await pitchInput.start() } else { pitchInput.stop() }
            }
            .fullScreenCover(isPresented: $showSessions) {
                SessionListView(store: store, playback: playback, recording: recording)
            }
            // New or Continue. Takes go into the chosen jam session until the banner's End.
            .sheet(isPresented: $isChoosingJamSession) {
                JamSessionStartSheet(store: store, recording: recording)
            }
            .sheet(isPresented: $showAcknowledgements) {
                AcknowledgementsView()
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Input", selection: $inputMode) {
                        ForEach(InputMode.allCases) { Label($0.label, systemImage: $0.systemImage).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }
                ToolbarItem(placement: .topBarLeading) {
                    ConnectionStatusView(status: midi.status, sources: midi.sources)
                        .fixedSize()
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    SustainIndicator(isDown: live.notes.isSustainPedalDown)
                    MicrophoneToggle()
                    Button {
                        isChoosingJamSession = true
                    } label: {
                        Label("Jam Session", systemImage: "folder.badge.plus")
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.bordered)
                    .disabled(recording.isRecording)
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
                        Button {
                            showAcknowledgements = true
                        } label: {
                            Label("Acknowledgements", systemImage: "info.circle")
                        }
                    } label: {
                        Label("Settings", systemImage: "ellipsis.circle")
                    }
                }
            }
        }
    }

    private var idleHint: String {
        switch inputMode {
        case .midi: midi.sources.isEmpty ? "Connect your keyboard with USB" : "Play something"
        case .touch: "Play the keyboard below"
        case .microphone: pitchInput.errorMessage ?? "Sing or play one note at a time"
        }
    }

    /// Pitch detection runs only while this screen is in front in Microphone mode.
    private var shouldListen: Bool {
        inputMode == .microphone && !showSessions && scenePhase == .active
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
