import SwiftUI

/// The journal: every saved session, newest first. Present it as a sheet; it brings its own stack.
struct SessionListView: View {
    let store: any SessionStore
    let playback: PlaybackController

    @Environment(\.dismiss) private var dismiss
    @State private var sessions: [RecordingSession] = []
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                ForEach(sessions) { session in
                    NavigationLink(value: session.id) {
                        SessionRow(session: session)
                    }
                }
                .onDelete(perform: delete)
            }
            .overlay {
                if let errorMessage {
                    ContentUnavailableView("Couldn't Load Sessions", systemImage: "exclamationmark.triangle",
                                           description: Text(errorMessage))
                } else if sessions.isEmpty {
                    ContentUnavailableView("No Sessions Yet", systemImage: "pianokeys",
                                           description: Text("Tap Record and play something."))
                }
            }
            .navigationTitle("Sessions")
            .navigationDestination(for: UUID.self) { SessionDetailView(store: store, id: $0, playback: playback) }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear(perform: reload)
        }
    }

    private func reload() {
        do {
            sessions = try store.list()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete(at offsets: IndexSet) {
        for session in offsets.map({ sessions[$0] }) {
            do {
                try store.delete(id: session.id)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        reload()
    }
}

private struct SessionRow: View {
    let session: RecordingSession

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(session.title)
                .font(.headline)
            HStack(spacing: 12) {
                Text(session.startedAt, format: .dateTime.year().month().day().hour().minute())
                Text(session.duration.clockString)
                Text("\(session.noteCount) notes")
                if session.audio != nil {
                    Image(systemName: "mic.fill")
                        .accessibilityLabel("Has audio")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

extension RecordingSession {
    /// Note Ons only; pedal and other controller events are not notes.
    var noteCount: Int {
        midiEvents.count { if case .noteOn = $0.message { true } else { false } }
    }
}

extension TimeInterval {
    /// "m:ss", or "h:mm:ss" past an hour.
    var clockString: String {
        let total = Int(rounded())
        let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
