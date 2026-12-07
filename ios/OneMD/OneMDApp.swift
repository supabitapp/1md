import SwiftUI

@main
struct OneMDApp: App {
    @State private var model = NotebookModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            NotebookView(model: model)
                .onChange(of: phase) { _, phase in
                    if phase == .active { model.receive() }
                    if phase == .background { model.finishInput() }
                }
        }
    }
}

private enum Panel: String, Identifiable {
    case notes, devices
    var id: Self { self }
}

private struct NotebookView: View {
    let model: NotebookModel
    @State private var panel: Panel?

    var body: some View {
        NavigationStack {
            if let notebook = model.notebook, let frame = model.frame {
                NoteEditor(model: model)
                    .overlay(alignment: .topLeading) {
                        if frame.text.isEmpty {
                            Text("Start writing…").foregroundStyle(.tertiary)
                                .padding(.horizontal, 22).padding(.top, 18)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        HStack {
                            Text(frame.status)
                            Spacer()
                            if !frame.peers.isEmpty {
                                Image(systemName: "person.2").accessibilityLabel("Editing together")
                                Text(frame.peers.map(\.device).joined(separator: ", "))
                                    .lineLimit(1)
                            }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 20).padding(.vertical, 8)
                    }
                    .navigationTitle("1md")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Find a note", systemImage: "magnifyingglass") {
                                model.finishInput()
                                panel = .notes
                            }
                        }
                        ToolbarItemGroup(placement: .topBarTrailing) {
                            Button("New note", systemImage: "square.and.pencil") {
                                model.finishInput()
                                model.show(notebook.create())
                                model.editor?.becomeFirstResponder()
                            }
                            Menu {
                                Button("Undo", systemImage: "arrow.uturn.backward") {
                                    model.finishInput()
                                    model.show(notebook.history(redo: false))
                                }.keyboardShortcut("z", modifiers: .command).disabled(!frame.canUndo)
                                Button("Redo", systemImage: "arrow.uturn.forward") {
                                    model.finishInput()
                                    model.show(notebook.history(redo: true))
                                }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!frame.canRedo)
                                Button("Devices", systemImage: "laptopcomputer.and.iphone") {
                                    model.finishInput()
                                    panel = .devices
                                }
                            } label: {
                                Label("More actions", systemImage: "ellipsis")
                            }
                        }
                    }
                    .sheet(item: $panel) { sheet in
                        switch sheet {
                        case .notes: NotesSheet(model: model, notebook: notebook)
                        case .devices: DevicesSheet(model: model, notebook: notebook)
                        }
                    }
            } else if let error = model.failure {
                ContentUnavailableView("Couldn’t open notebook", systemImage: "exclamationmark.triangle",
                                       description: Text(error))
            }
        }
    }
}

private struct NotesSheet: View {
    let model: NotebookModel
    let notebook: Notebook
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var deleted = false

    var body: some View {
        NavigationStack {
            let entries = notebook.notes(deleted: deleted, query: query)
            List(entries, id: \.id) { entry in
                Button {
                    if deleted { model.show(notebook.setDeleted(note: entry.id, deleted: false)) }
                    model.show(notebook.select(note: entry.id))
                    dismiss()
                } label: {
                    HStack {
                        Text(entry.title).lineLimit(1)
                        Spacer()
                        if entry.pinned { Image(systemName: "pin.fill").font(.caption).foregroundStyle(.secondary) }
                        if deleted { Image(systemName: "arrow.uturn.backward").accessibilityLabel("Restore") }
                    }
                }
                .foregroundStyle(.primary)
                .swipeActions {
                    if !deleted {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            model.show(notebook.setDeleted(note: entry.id, deleted: true))
                        }
                    }
                }
            }
            .id(model.frame?.note)
            .overlay {
                if entries.isEmpty {
                    if !query.isEmpty { ContentUnavailableView.search(text: query) }
                    else { ContentUnavailableView(deleted ? "Trash is empty" : "No notes yet", systemImage: deleted ? "trash" : "note.text") }
                }
            }
            .navigationTitle(deleted ? "Recently deleted" : "Notes")
            .searchable(text: $query, prompt: deleted ? "Search deleted notes" : "Search notes")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(deleted ? "All notes" : "Recently deleted") {
                        deleted.toggle()
                        query = ""
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

private struct DevicesSheet: View {
    let model: NotebookModel
    let notebook: Notebook
    @State private var invitation = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button("Copy invitation") { model.copyInvitation() }
                } footer: {
                    Text(model.invitationCopied ? "Invitation copied. It expires in five minutes." : "Paste the invitation into 1md on the device you want to pair.")
                }
                Section {
                    TextField("Paste invitation", text: $invitation)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Join device") {
                        model.show(notebook.join(invitation: invitation))
                        invitation = ""
                    }.disabled(invitation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: { Text("Pair with a desktop") } footer: {
                    Text("In 1md on your desktop, open Devices and copy an invitation.")
                }
                if let status = model.frame?.status {
                    Section("Sync status") { Text(status) }
                }
            }
            .navigationTitle("Devices")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
