import SwiftUI

struct NotesSheet: View {
    let model: NotebookModel
    let notebook: Notebook
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var deleted = false

    var body: some View {
        let currentNote = model.frame?.note
        let entries = notebook.notes(deleted: deleted, query: query)
        List(entries, id: \.id) { entry in
            Button {
                if deleted { model.show(notebook.setDeleted(note: entry.id, deleted: false)) }
                model.show(notebook.select(note: entry.id))
                dismiss()
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.title).font(.headline).lineLimit(2)
                        Text(entry.preview).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if entry.pinned {
                        Image(systemName: "pin.fill").font(.footnote).foregroundStyle(.secondary)
                            .accessibilityLabel("Pinned")
                    }
                    if deleted {
                        Image(systemName: "arrow.uturn.backward")
                    } else if entry.id == currentNote {
                        Image(systemName: "checkmark")
                            .accessibilityLabel("Current note")
                    }
                }
                .contentShape(Rectangle())
            }
            .accessibilityHint(deleted ? "Restore and open this note" : "Open this note")
            .buttonStyle(.plain)
            .swipeActions {
                if !deleted {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        model.show(notebook.setDeleted(note: entry.id, deleted: true))
                    }
                }
            }
        }
        .overlay {
            if entries.isEmpty { emptyState }
        }
        .navigationTitle(deleted ? "Recently deleted" : "Notes")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: deleted ? "Search deleted notes" : "Search notes")
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                Button(deleted ? "All notes" : "Recently deleted",
                       systemImage: deleted ? "arrow.left" : "trash") {
                    query = ""
                    deleted.toggle()
                }
                Spacer()
                Button("New note", systemImage: "square.and.pencil") {
                    model.show(notebook.create())
                    dismiss()
                }
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        if !query.isEmpty {
            ContentUnavailableView("No matching notes", systemImage: "magnifyingglass",
                                   description: Text("Try a different title or a word from the note."))
        } else if deleted {
            ContentUnavailableView("Trash is empty", systemImage: "trash",
                                   description: Text("Notes you delete can be restored here."))
        } else {
            ContentUnavailableView("No notes yet", systemImage: "note.text",
                                   description: Text("Create your first note below."))
        }
    }
}
