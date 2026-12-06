import SwiftUI

/// One jam session folder: the takes filed in it, newest first. Pushed from `SessionListView`.
/// Each take, or all of them, can be saved to the Files app (see `FolderExport`).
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
    /// Per-take Save to Files state, for this run of the app only.
    @State private var exportStates: [UUID: ExportState] = [:]
    @State private var isSavingAll = false
    /// One save at a time: two saves writing the same folders at once would trip over each other.
    private var isExporting: Bool { isSavingAll || exportStates.values.contains(.saving) }
    @State private var exportAlertTitle = ""
    @State private var exportMessage: String?

    private enum ExportState {
        case saving, saved
    }

    init(jamSesh: JamSesh, store: any SessionStore, recording: RecordingController, onJam: @escaping () -> Void) {
        _jamSesh = State(initialValue: jamSesh)
        self.store = store
        self.recording = recording
        self.onJam = onJam
    }

    var body: some View {
        List {
            ForEach(sessions) { session in
                HStack(spacing: 12) {
                    NavigationLink(value: session.id) {
                        SessionRow(session: session)
                    }
                    exportButton(for: session)
                }
                .contextMenu {
                    Button("Save to Files", systemImage: "square.and.arrow.down") { export(only: session) }
                        .disabled(isExporting)
                    MoveToJamSeshMenu(session: session, jamSeshes: jamSeshes) { move(session, to: $0) }
                }
                // Any swipe action turns off the one `onDelete` adds, so Delete is spelled out here.
                .swipeActions(edge: .trailing) {
                    Button("Delete", systemImage: "trash", role: .destructive) { deleteSessions([session]) }
                }
                .swipeActions(edge: .leading) {
                    Button("Save to Files", systemImage: "square.and.arrow.down") { export(only: session) }
                        .tint(.blue)
                }
            }
            .onDelete(perform: delete)
        }
        .overlay {
            if let errorMessage {
                ContentUnavailableView("Couldn't Load Jam Session", systemImage: "exclamationmark.triangle",
                                       description: Text(errorMessage))
            } else if sessions.isEmpty {
                ContentUnavailableView("No Recordings Yet", systemImage: "folder",
                                       description: Text("Tap Jam Here, then Record. Your takes land in this jam session."))
            }
        }
        .navigationTitle(jamSesh.title)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    export(only: nil)
                } label: {
                    if isSavingAll {
                        ProgressView()
                    } else {
                        Label("Save All to Files", systemImage: "square.and.arrow.down.on.square")
                            .labelStyle(.titleAndIcon)
                    }
                }
                .disabled(sessions.isEmpty || isExporting)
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
        .errorAlert(exportAlertTitle, message: $exportMessage)
        .onAppear(perform: reload)
    }

    /// The row's Save to Files button: a spinner while saving, a checkmark once saved (tap to save again).
    @ViewBuilder private func exportButton(for session: RecordingSession) -> some View {
        if exportStates[session.id] == .saving {
            ProgressView()
                .frame(width: 32, height: 32)
        } else {
            let isSaved = exportStates[session.id] == .saved
            Button {
                export(only: session)
            } label: {
                Label(isSaved ? "Saved to Files" : "Save to Files",
                      systemImage: isSaved ? "checkmark.circle.fill" : "square.and.arrow.down")
                    .labelStyle(.iconOnly)
                    .font(.title3)
                    .foregroundStyle(isSaved ? Color.green : Color.accentColor)
                    .frame(width: 32, height: 32)
            }
            // Borderless, so tapping it doesn't also open the recording.
            .buttonStyle(.borderless)
            .disabled(isExporting)
        }
    }

    /// Saves one take, or with nil every take in this jam session, to On My iPad › Muse › Exports.
    private func export(only session: RecordingSession?) {
        guard !isExporting else { return }
        let plan: FolderExport.Plan
        do {
            plan = try FolderExport.plan(for: jamSesh, store: store, only: session.map { Set([$0.id]) })
        } catch {
            exportAlertTitle = "Couldn't Save to Files"
            exportMessage = error.localizedDescription
            return
        }
        let ids = plan.recordings.map(\.sessionID)
        guard !ids.isEmpty else { return }
        for id in ids { exportStates[id] = .saving }
        if session == nil { isSavingAll = true }

        Task {
            do {
                let count = try await FolderExport.export(plan)
                for id in ids { exportStates[id] = .saved }
                var what = count == 1 ? "1 recording" : "\(count) recordings"
                if let session { what = "“\(session.title)”" }
                exportAlertTitle = "Saved to Files"
                exportMessage = "Saved \(what) to \(FolderExport.filesAppLocation(of: plan)). "
                    + "Open the Files app to find it, or move it to iCloud Drive."
            } catch {
                for id in ids { exportStates[id] = nil }
                exportAlertTitle = "Couldn't Save to Files"
                exportMessage = error.localizedDescription
            }
            if session == nil { isSavingAll = false }
        }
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
            reload() // So Move to… lists the new title.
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
        deleteSessions(offsets.map { sessions[$0] })
    }

    private func deleteSessions(_ doomed: [RecordingSession]) {
        for session in doomed {
            do {
                try store.delete(id: session.id)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        reload()
    }
}

/// A jam session folder in a list: title, the day it was started and how many recordings it holds.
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
                HStack(spacing: 12) {
                    Text(jamSesh.createdAt, format: .dateTime.year().month(.abbreviated).day())
                    Text(recordingCount == 1 ? "1 recording" : "\(recordingCount) recordings")
                }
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

/// "Move to…" for a session's context menu: into any jam session, or back out to the top level.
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
                Button("Out of Jam Session", systemImage: "tray.and.arrow.up") { move(nil) }
            }
        } label: {
            Label("Move to…", systemImage: "folder")
        }
        .disabled(jamSeshes.isEmpty && session.jamSeshID == nil)
    }
}

/// Shown on the main screen while new takes go into a jam session: its name, Rename and End.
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
                Button("End") {
                    recording.jamSesh = nil
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("End jam session")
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
            .errorAlert("Couldn't Rename Jam Session", message: $errorMessage)
        }
    }
}

/// The main screen's Jam Session button: start a new jam session or continue one from before.
/// Either way it becomes the active one and new takes are filed in it until the banner's End.
struct JamSessionStartSheet: View {
    let store: any SessionStore
    let recording: RecordingController

    @Environment(\.dismiss) private var dismiss
    @State private var jamSeshes: [JamSesh] = []
    @State private var recordingCounts: [UUID: Int] = [:]
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        NewJamSessionForm(store: store, recording: recording, onStart: { dismiss() })
                    } label: {
                        JamSessionChoice(title: "New",
                                         detail: "Start a new folder. Everything you record goes into it.",
                                         systemImage: "folder.badge.plus")
                    }
                    NavigationLink {
                        ContinueJamSessionList(jamSeshes: jamSeshes, recordingCounts: recordingCounts,
                                               activeID: recording.jamSesh?.id) { jamSesh in
                            recording.jamSesh = jamSesh
                            dismiss()
                        }
                    } label: {
                        JamSessionChoice(title: "Continue",
                                         detail: jamSeshes.isEmpty ? "No jam sessions yet. Start a new one first."
                                                                   : "Pick up a jam session from before.",
                                         systemImage: "folder")
                    }
                    .disabled(jamSeshes.isEmpty)
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Jam Session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear(perform: reload)
        }
    }

    private func reload() {
        do {
            jamSeshes = try store.listJamSeshes()
            var counts: [UUID: Int] = [:]
            for session in try store.list() {
                if let id = session.jamSeshID { counts[id, default: 0] += 1 }
            }
            recordingCounts = counts
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// One of the sheet's two big choices.
private struct JamSessionChoice: View {
    let title: String
    let detail: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: systemImage)
                .font(.title)
                .foregroundStyle(.tint)
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.title3.weight(.semibold))
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 8)
    }
}

/// New: a title, prefilled with today's date, and Start.
private struct NewJamSessionForm: View {
    let store: any SessionStore
    let recording: RecordingController
    let onStart: () -> Void

    @State private var title = JamSesh.defaultTitle(for: .now)
    @State private var errorMessage: String?
    @FocusState private var isTitleFocused: Bool

    var body: some View {
        Form {
            Section {
                TextField(JamSesh.defaultTitle(for: .now), text: $title)
                    .focused($isTitleFocused)
                    .submitLabel(.go)
                    .onSubmit(start)
            } header: {
                Text("Title")
            } footer: {
                Text("Keep the date or give it a name. Leave it blank to use the date. You can rename it later.")
            }
            Section {
                Button(action: start) {
                    Label("Start Jam Session", systemImage: "record.circle")
                        .font(.headline)
                }
            }
            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("New Jam Session")
        .onAppear { isTitleFocused = true }
    }

    private func start() {
        do {
            recording.jamSesh = try store.createJamSesh(title: title)
            onStart()
        } catch {
            errorMessage = "Couldn't create the jam session: \(error.localizedDescription)"
        }
    }
}

/// Continue: every earlier jam session, newest first. Tapping one makes it the active one.
private struct ContinueJamSessionList: View {
    let jamSeshes: [JamSesh]
    let recordingCounts: [UUID: Int]
    let activeID: UUID?
    let choose: (JamSesh) -> Void

    var body: some View {
        List(jamSeshes) { jamSesh in
            Button {
                choose(jamSesh)
            } label: {
                JamSeshRow(jamSesh: jamSesh, recordingCount: recordingCounts[jamSesh.id] ?? 0,
                           isActive: activeID == jamSesh.id)
            }
            .foregroundStyle(.primary)
        }
        .overlay {
            if jamSeshes.isEmpty {
                ContentUnavailableView("No Jam Sessions Yet", systemImage: "folder",
                                       description: Text("Start a new jam session first."))
            }
        }
        .navigationTitle("Continue a Jam Session")
    }
}

extension View {
    /// Asks for a new jam session's title. Prefill `title` with `JamSesh.defaultTitle(for: .now)`;
    /// blank also gets the date.
    func newJamSeshPrompt(isPresented: Binding<Bool>, title: Binding<String>,
                          create: @escaping (String) -> Void) -> some View {
        alert("New Jam Session", isPresented: isPresented) {
            TextField("Title", text: title)
            Button("Create") { create(title.wrappedValue) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("New recordings go into it until you end it. Leave it blank to name it by date.")
        }
    }

    func renameJamSeshPrompt(isPresented: Binding<Bool>, title: Binding<String>,
                             rename: @escaping (String) -> Void) -> some View {
        alert("Rename Jam Session", isPresented: isPresented) {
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
