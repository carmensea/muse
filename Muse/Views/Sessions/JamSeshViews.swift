import SwiftUI

/// One jam sesh folder: the takes filed in it, newest first. Pushed from `SessionListView`.
struct JamSeshView: View {
    let store: any SessionStore
    let recording: RecordingController
    /// Closes the session browser, back to the piano.
    let onJam: () -> Void

    @State private var jamSesh: JamSesh
    @State private var sessions: [RecordingSession] = []
    @State private var jamSeshes: [JamSesh] = []
    @State private var errorMessage: String?
    @State private var isRenaming = false
    @State private var titleDraft = ""

    init(jamSesh: JamSesh, store: any SessionStore, recording: RecordingController, onJam: @escaping () -> Void) {
        _jamSesh = State(initialValue: jamSesh)
        self.store = store
        self.recording = recording
        self.onJam = onJam
    }

    var body: some View {
        List {
            ForEach(sessions) { session in
                NavigationLink(value: session.id) {
                    SessionRow(session: session)
                }
                .contextMenu {
                    MoveToJamSeshMenu(session: session, jamSeshes: jamSeshes) { move(session, to: $0) }
                }
            }
            .onDelete(perform: delete)
        }
        .overlay {
            if let errorMessage {
                ContentUnavailableView("Couldn't Load Jam Sesh", systemImage: "exclamationmark.triangle",
                                       description: Text(errorMessage))
            } else if sessions.isEmpty {
                ContentUnavailableView("No Recordings Yet", systemImage: "folder",
                                       description: Text("Tap Jam Here, then Record. Your takes land in this jam sesh."))
            }
        }
        .navigationTitle(jamSesh.title)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    titleDraft = jamSesh.title
                    isRenaming = true
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
                Button {
                    recording.jamSesh = jamSesh
                    onJam()
                } label: {
                    Label("Jam Here", systemImage: "record.circle")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }
        }
        .renameJamSeshPrompt(isPresented: $isRenaming, title: $titleDraft) { rename(to: $0) }
        .onAppear(perform: reload)
    }

    private func reload() {
        do {
            jamSeshes = try store.listJamSeshes()
            if let current = jamSeshes.first(where: { $0.id == jamSesh.id }) { jamSesh = current }
            sessions = try store.list().filter { $0.jamSeshID == jamSesh.id }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func rename(to title: String) {
        do {
            jamSesh = try store.renameJamSesh(jamSesh, to: title)
            recording.jamSeshRenamed(jamSesh)
        } catch {
            errorMessage = error.localizedDescription
        }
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

/// A jam sesh folder in the top-level list.
struct JamSeshRow: View {
    let jamSesh: JamSesh
    let recordingCount: Int
    /// New takes are currently filed here.
    let isActive: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: isActive ? "folder.fill" : "folder")
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(jamSesh.title)
                    .font(.headline)
                Text(recordingCount == 1 ? "1 recording" : "\(recordingCount) recordings")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if isActive {
                Text("Jamming")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .foregroundStyle(.black)
                    .background(Color.accentColor, in: Capsule())
            }
        }
        .padding(.vertical, 2)
    }
}

/// "Move to…" for a session's context menu: into any jam sesh, or back out to the top level.
struct MoveToJamSeshMenu: View {
    let session: RecordingSession
    let jamSeshes: [JamSesh]
    let move: (UUID?) -> Void

    var body: some View {
        Menu {
            ForEach(jamSeshes) { jamSesh in
                Button(jamSesh.title, systemImage: "folder") { move(jamSesh.id) }
                    .disabled(session.jamSeshID == jamSesh.id)
            }
            if session.jamSeshID != nil {
                Divider()
                Button("Out of Jam Sesh", systemImage: "tray.and.arrow.up") { move(nil) }
            }
        } label: {
            Label("Move to…", systemImage: "folder")
        }
        .disabled(jamSeshes.isEmpty && session.jamSeshID == nil)
    }
}

/// Shown on the main screen while new takes go into a jam sesh: its name, Rename and Leave.
struct JamSeshBanner: View {
    let recording: RecordingController
    let store: any SessionStore

    @State private var isRenaming = false
    @State private var titleDraft = ""
    @State private var errorMessage: String?

    var body: some View {
        if let jamSesh = recording.jamSesh {
            HStack(spacing: 12) {
                Image(systemName: "folder.fill")
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Recording into")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(jamSesh.title)
                        .font(.headline)
                        .lineLimit(1)
                }
                Button("Rename") {
                    titleDraft = jamSesh.title
                    isRenaming = true
                }
                .buttonStyle(.bordered)
                Button {
                    recording.jamSesh = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Leave jam sesh")
            }
            .padding(.leading, 16)
            .padding(.trailing, 10)
            .padding(.vertical, 8)
            .background(.quaternary, in: Capsule())
            .renameJamSeshPrompt(isPresented: $isRenaming, title: $titleDraft) { title in
                do {
                    let renamed = try store.renameJamSesh(jamSesh, to: title)
                    recording.jamSeshRenamed(renamed)
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
            .errorAlert("Couldn't Rename Jam Sesh", message: $errorMessage)
        }
    }
}

extension View {
    /// Asks for a new jam sesh's title. Blank, or Name Later, gets a dated default that can be renamed.
    func newJamSeshPrompt(isPresented: Binding<Bool>, title: Binding<String>,
                          create: @escaping (String) -> Void) -> some View {
        alert("New Jam Sesh", isPresented: isPresented) {
            TextField("Title (optional)", text: title)
            Button("Create") { create(title.wrappedValue) }
            Button("Name Later") { create("") }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Name it now or later. New recordings go into it until you leave it.")
        }
    }

    func renameJamSeshPrompt(isPresented: Binding<Bool>, title: Binding<String>,
                             rename: @escaping (String) -> Void) -> some View {
        alert("Rename Jam Sesh", isPresented: isPresented) {
            TextField("Title", text: title)
            Button("Rename") { rename(title.wrappedValue) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Leave it blank to name it by date.")
        }
    }

    /// A plain OK alert, shown while `message` is non-nil.
    func errorAlert(_ title: String, message: Binding<String?>) -> some View {
        alert(title, isPresented: Binding(get: { message.wrappedValue != nil },
                                          set: { if !$0 { message.wrappedValue = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}
