import SwiftUI

@main
struct OneMDApp: App {
    @State private var model = NotebookModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            NotebookView(model: model, retry: { model = NotebookModel() })
                .tint(NotebookStyle.accent)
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
    let retry: () -> Void
    @State private var panel: Panel?

    var body: some View {
        NavigationStack {
            if let notebook = model.notebook, let frame = model.frame {
                NoteEditor(model: model)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        Button {
                            model.finishInput()
                            panel = .devices
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "laptopcomputer.and.iphone")
                                Text(frame.status)
                                Spacer(minLength: 8)
                                if !frame.peers.isEmpty {
                                    Image(systemName: "person.2.fill").foregroundStyle(NotebookStyle.accent)
                                    Text(frame.peers.map(\.device).joined(separator: ", ")).lineLimit(1)
                                }
                            }
                            .font(.footnote).foregroundStyle(.secondary)
                            .padding(.horizontal, 22).frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens devices")
                        .background(NotebookStyle.paper)
                        .overlay(alignment: .top) { Divider() }
                    }
                    .toolbarBackground(NotebookStyle.paper, for: .navigationBar)
                    .toolbarBackground(.visible, for: .navigationBar)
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
                        Group {
                            switch sheet {
                            case .notes: NotesSheet(model: model, notebook: notebook)
                            case .devices: DevicesSheet(model: model, notebook: notebook)
                            }
                        }
                        .presentationDragIndicator(.visible)
                        .presentationBackground(NotebookStyle.paper)
                    }
            } else if let error = model.failure {
                ContentUnavailableView {
                    Label("Couldn’t open notebook", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try again", action: retry).buttonStyle(.bordered)
                }
                .background(NotebookStyle.paper)
            }
        }
    }
}
