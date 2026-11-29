import SwiftUI

/// Settings switch for `AudioRecordingManager.isEnabledKey`. Off by default.
struct MicrophoneToggle: View {
    @AppStorage(AudioRecordingManager.isEnabledKey) private var isEnabled = false

    var body: some View {
        Toggle("Record Microphone", systemImage: "mic", isOn: $isEnabled)
    }
}
