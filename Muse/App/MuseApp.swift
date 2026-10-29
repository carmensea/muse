import SwiftUI

@main
struct MuseApp: App {
    @State private var app = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            LiveView(midi: app.midi, live: app.live, simulator: app.simulator)
                .preferredColorScheme(.dark)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                // Sources may have changed while we were in the background.
                app.midi.refreshSources()
                // Keep the screen awake while sitting at the piano.
                UIApplication.shared.isIdleTimerDisabled = true
            case .background:
                // Note Offs can be missed while suspended; don't show stuck notes on return.
                app.live.resetNotes()
                UIApplication.shared.isIdleTimerDisabled = false
            default:
                break
            }
        }
    }
}
