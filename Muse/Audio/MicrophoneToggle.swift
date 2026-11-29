import SwiftUI

/// Toolbar switch for `AudioRecordingManager.isEnabledKey`. Off by default.
/// A plain button rather than a `Toggle` in a menu, which did not show up on iPadOS 26.
struct MicrophoneToggle: View {
    @AppStorage(AudioRecordingManager.isEnabledKey) private var isEnabled = false

    var body: some View {
        Button {
            isEnabled.toggle()
        } label: {
            Label(isEnabled ? "Microphone On" : "Microphone Off",
                  systemImage: isEnabled ? "mic.fill" : "mic.slash")
        }
        .tint(isEnabled ? .red : nil)
        .accessibilityHint("Records the iPad microphone along with MIDI when on")
    }
}
