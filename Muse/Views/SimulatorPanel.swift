import SwiftUI

/// Buttons for generating test MIDI without a keyboard attached.
/// You can also drag on the on-screen keyboard while this panel is open.
struct SimulatorPanel: View {
    let simulator: MIDISimulator

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("MIDI Simulator", systemImage: "waveform.path")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("Drag on the keyboard to play")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    Button("Chord Progression") { simulator.playProgression() }
                    Button("Rapid Repeats") { simulator.playRapidRepeats() }
                    Button("Pedal Arpeggio") { simulator.playSustainedArpeggio() }
                    Toggle("Sustain", isOn: Binding(
                        get: { simulator.isSustainDown },
                        set: { simulator.setSustain($0) }
                    ))
                    .toggleStyle(.button)
                    Button("Disconnect", role: .destructive) { simulator.simulateDisconnect() }
                    if simulator.isPerforming {
                        Button("Stop") { simulator.stopPerformance() }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
        }
        .padding()
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
    }
}
