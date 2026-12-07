import SwiftUI

@main
struct OneMDApp: App {
    @State private var model = NotebookModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            NotebookView(model: model, retry: { model = NotebookModel() })
                .onChange(of: phase) { _, phase in
                    if phase == .active { model.receive() }
                    if phase == .background { model.finishInput() }
                }
        }
    }
}

private enum Panel: String, Identifiable {
    case notes, devices, outline, invitation
    var id: Self { self }
}

private struct NotebookView: View {
    let model: NotebookModel
    let retry: () -> Void
    @State private var panel: Panel?
    @State private var incomingInvitation: String?

    var body: some View {
        NavigationStack {
            if let notebook = model.notebook, let frame = model.frame {
                NoteEditor(model: model)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if !model.isEditing {
                            Button {
                                model.finishInput()
                                panel = .devices
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "laptopcomputer.and.iphone")
                                    Text(frame.status)
                                    Spacer(minLength: 8)
                                    if !frame.peers.isEmpty {
                                        Image(systemName: "person.2.fill")
                                        Text(frame.peers.map(\.device).joined(separator: ", ")).lineLimit(1)
                                    }
                                }
                                .font(.footnote).foregroundStyle(.secondary)
                                .padding(.horizontal, 22).frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Opens devices")
                            .overlay(alignment: .top) { Divider() }
                        }
                    }
                    .navigationTitle(noteTitle(frame.text))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Find a note", systemImage: "magnifyingglass") {
                                model.finishInput()
                                panel = .notes
                            }
                        }
                        ToolbarItemGroup(placement: .topBarTrailing) {
                            FormattingMenu(apply: model.apply)
                            Menu {
                                Button("New note", systemImage: "square.and.pencil") {
                                    model.finishInput()
                                    model.show(notebook.create())
                                    model.editor?.becomeFirstResponder()
                                }
                                Button("Outline", systemImage: "list.bullet.indent") {
                                    model.finishInput()
                                    panel = .outline
                                }
                                Divider()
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
                        NavigationStack {
                            Group {
                                switch sheet {
                                case .outline:
                                    NoteOutline(source: frame.text) { heading in
                                        panel = nil
                                        model.jump(to: heading)
                                    }
                                case .invitation:
                                    if let incomingInvitation {
                                        PairingConfirmation {
                                            model.show(notebook.join(invitation: incomingInvitation))
                                            panel = nil
                                        }
                                    } else {
                                        ContentUnavailableView("Invalid invitation", systemImage: "qrcode",
                                                               description: Text("Show a pairing QR code on your other device and scan it again."))
                                    }
                                case .notes: NotesSheet(model: model, notebook: notebook)
                                case .devices: DevicesSheet(model: model, notebook: notebook)
                                }
                            }
                            .toolbar {
                                ToolbarItem(placement: sheet == .invitation ? .cancellationAction : .confirmationAction) {
                                    Button(sheet == .invitation ? "Cancel" : "Done") { panel = nil }
                                }
                            }
                        }
                        .presentationDetents(sheet == .outline ? [.medium, .large] : [.large])
                    }
            } else if let error = model.failure {
                ContentUnavailableView {
                    Label("Couldn’t open notebook", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try again", action: retry).buttonStyle(.bordered)
                }
            }
        }
        .onChange(of: panel) { _, panel in
            if panel != .invitation { incomingInvitation = nil }
        }
        .onOpenURL { url in
            guard url.scheme == "onemd" else { return }
            model.finishInput()
            incomingInvitation = isPairingInvitation(value: url.absoluteString) ? url.absoluteString : nil
            panel = .invitation
        }
    }

    private func noteTitle(_ source: String) -> String {
        for line in source.lazy.split(whereSeparator: \.isNewline) {
            let title = String(line).trimmingCharacters(in: .whitespaces).drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
            if !title.isEmpty { return String(title.prefix(80)) }
        }
        return "Untitled"
    }
}
