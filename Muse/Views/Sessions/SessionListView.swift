import SwiftUI

/// The journal: jam session folders, then every loose session, newest first. Present it as a sheet;
/// it brings its own stack.
struct SessionListView: View {
    let store: any SessionStore
    let playback: PlaybackController
    let recording: RecordingController

    @Environment(\.dismiss) private var dismiss
    @State private var sessions: [RecordingSession] = []
    @State private var jamSeshes: [JamSesh] = []
    @State private var errorMessage: String?
    @State private var isNamingNewJamSesh = false
    @State private var isRenaming = false
    /// Kept after the prompt closes, so the Rename action still knows its target.
    @State private var renameTarget: JamSesh?
    @State private var pendingDelete: JamSesh?
    @State private var titleDraft = ""

    var body: some View {
        NavigationStack {
            List {
                jamSeshSection
                Section {
                    ForEach(looseSessions) { session in
                        NavigationLink(value: session.id) {
                            SessionRow(session: session)
                        }
                        .contextMenu {
                            MoveToJamSeshMenu(session: session, jamSeshes: jamSeshes) { move(session, to: $0) }
                        }
                    }
                    .onDelete(perform: delete)
                } header: {
                    if !jamSeshes.isEmpty && !looseSessions.isEmpty {
                        Text("Recordings")
                    }
                }
            }
            .overlay {
                if let errorMessage {
                    ContentUnavailableView("Couldn't Load Sessions", systemImage: "exclamationmark.triangle",
                                           description: Text(errorMessage))
                } else if sessions.isEmpty && jamSeshes.isEmpty {
                    ContentUnavailableView("No Sessions Yet", systemImage: "pianokeys",
                                           description: Text("Tap Record and play something, or start a Jam Session."))
                }
            }
            .navigationTitle("Sessions")
            .navigationDestination(for: UUID.self) { SessionDetailView(store: store, id: $0, playback: playback) }
            .navigationDestination(for: JamSesh.self) {
                JamSeshView(jamSesh: $0, store: store, recording: recording, onJam: { dismiss() })
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        titleDraft = JamSesh.defaultTitle(for: .now)
                        isNamingNewJamSesh = true
                    } label: {
                        Label("New Jam Session", systemImage: "folder.badge.plus")
                            .labelStyle(.titleAndIcon)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .newJamSeshPrompt(isPresented: $isNamingNewJamSesh, title: $titleDraft, create: { createJamSesh(title: $0) })
            .renameJamSeshPrompt(isPresented: $isRenaming, title: $titleDraft) { title in
                if let renameTarget { rename(renameTarget, to: title) }
            }
            .confirmationDialog("Delete Jam Session?",
                                isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible, presenting: pendingDelete) { jamSesh in
                Button(deleteLabel(for: jamSesh), role: .destructive) { deleteJamSesh(jamSesh) }
            } message: { jamSesh in
                Text("“\(jamSesh.title)” and every recording in it will be deleted. This can't be undone.")
            }
            .onAppear(perform: reload)
        }
    }

    /// Jam session folders, above the loose recordings.
    @ViewBuilder private var jamSeshSection: some View {
        if !jamSeshes.isEmpty {
            Section("Jam Sessions") {
                ForEach(jamSeshes) { jamSesh in
                    NavigationLink(value: jamSesh) {
                        JamSeshRow(jamSesh: jamSesh, recordingCount: recordingCount(in: jamSesh),
                                   isActive: recording.jamSesh?.id == jamSesh.id)
                    }
                    .contextMenu {
                        Button("Rename", systemImage: "pencil") { startRenaming(jamSesh) }
                        Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = jamSesh }
                    }
                    .swipeActions {
                        // Not role: .destructive, which removes the row before the confirmation.
                        Button("Delete", systemImage: "trash") { pendingDelete = jamSesh }
                            .tint(.red)
                        Button("Rename", systemImage: "pencil") { startRenaming(jamSesh) }
                            .tint(.indigo)
                    }
                }
            }
        }
    }

    /// Sessions not filed in a jam sesh that still exists. An unknown `jamSeshID` shows here, not nowhere.
    private var looseSessions: [RecordingSession] {
        let ids = Set(jamSeshes.map(\.id))
        return sessions.filter { session in session.jamSeshID.map { !ids.contains($0) } ?? true }
    }

    private func recordingCount(in jamSesh: JamSesh) -> Int {
        sessions.count { $0.jamSeshID == jamSesh.id }
    }

    private func deleteLabel(for jamSesh: JamSesh) -> String {
        switch recordingCount(in: jamSesh) {
        case 0: "Delete Jam Session"
        case 1: "Delete Jam Session and 1 Recording"
        case let count: "Delete Jam Session and \(count) Recordings"
        }
    }

    private func reload() {
        do {
            sessions = try store.list()
            jamSeshes = try store.listJamSeshes()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// New takes go into the new jam session from now on.
    private func createJamSesh(title: String) {
        do {
            recording.jamSesh = try store.createJamSesh(title: title)
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        reload()
    }

    private func startRenaming(_ jamSesh: JamSesh) {
        titleDraft = jamSesh.title
        renameTarget = jamSesh
        isRenaming = true
    }

    private func rename(_ jamSesh: JamSesh, to title: String) {
        do {
            let renamed = try store.renameJamSesh(jamSesh, to: title)
            recording.jamSeshRenamed(renamed)
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        reload()
    }

    private func deleteJamSesh(_ jamSesh: JamSesh) {
        do {
            try store.deleteJamSesh(id: jamSesh.id)
            recording.jamSeshDeleted(id: jamSesh.id)
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        reload()
    }

    private func move(_ session: RecordingSession, to jamSeshID: UUID?) {
        do {
            try store.move(sessionID: session.id, toJamSesh: jamSeshID)
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        reload()
    }

    private func delete(at offsets: IndexSet) {
        for session in offsets.map({ looseSessions[$0] }) {
            do {
                try store.delete(id: session.id)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        reload()
    }
}

/// One recording in a list: title, date, length, note count and whether it has audio.
struct SessionRow: View {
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
