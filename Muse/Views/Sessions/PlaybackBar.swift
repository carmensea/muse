import SwiftUI

/// Play/Pause, Stop, a seekable timeline, mute switches for mic audio and piano, and the
/// output picker when a MIDI device is connected.
struct PlaybackBar: View {
    @Bindable var playback: PlaybackController
    /// Slider position while the finger is down; nil when not scrubbing.
    @State private var scrubPosition: TimeInterval?

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 16) {
                Button {
                    if playback.transport == .playing { playback.pause() } else { playback.play() }
                } label: {
                    Image(systemName: playback.transport == .playing ? "pause.fill" : "play.fill")
                        .font(.title2)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel(playback.transport == .playing ? "Pause" : "Play")

                Button {
                    playback.stop()
                } label: {
                    Image(systemName: "stop.fill").frame(width: 32, height: 32)
                }
                .disabled(playback.transport == .stopped)
                .accessibilityLabel("Stop")

                Text((scrubPosition ?? playback.position).clockString)
                    .monospacedDigit()
                Slider(
                    value: Binding(
                        get: { scrubPosition ?? playback.position },
                        set: { scrubPosition = $0 }
                    ),
                    in: 0...max(playback.duration, 0.01)
                ) { editing in
                    if !editing, let scrubPosition {
                        playback.seek(to: scrubPosition)
                        self.scrubPosition = nil
                    }
                }
                .accessibilityLabel("Timeline")
                Text(playback.duration.clockString)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                Toggle(isOn: $playback.isAudioEnabled) {
                    Label("Mic", systemImage: "waveform")
                }
                .disabled(!playback.hasAudioFile)
                Toggle(isOn: $playback.isMIDIEnabled) {
                    Label("Piano", systemImage: "pianokeys")
                }
                Spacer()
                if !playback.availableDevices.isEmpty {
                    Picker("Play piano on", selection: $playback.output) {
                        Text("iPad Piano").tag(PlaybackController.Output.iPadPiano)
                        ForEach(playback.availableDevices) { device in
                            Text(device.name).tag(PlaybackController.Output.device(device.id))
                        }
                    }
                    .pickerStyle(.menu)
                }
            }
            .toggleStyle(.button)

            if let status = playback.statusMessage {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 4)
    }
}
