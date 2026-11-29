import SwiftUI

/// One big Record / Stop button with a running clock. Fits a toolbar or a bottom bar.
struct RecordingControls: View {
    let controller: RecordingController

    var body: some View {
        VStack(spacing: 6) {
            Button {
                if controller.isRecording {
                    Task { await controller.stop() }
                } else {
                    controller.start()
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: controller.isRecording ? "stop.fill" : "record.circle")
                    if let startedAt = controller.startedAt {
                        Text(timerInterval: startedAt...Date.distantFuture, countsDown: false)
                            .monospacedDigit()
                    } else {
                        Text("Record")
                    }
                }
                .font(.title2.weight(.semibold))
                .frame(minWidth: 160)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .accessibilityLabel(controller.isRecording ? "Stop recording" : "Start recording")

            if let message = controller.errorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
        }
    }
}
