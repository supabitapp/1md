import SwiftUI

struct NotesSheet: View {
    let model: NotebookModel
    let notebook: Notebook
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var deleted = false
    @FocusState private var searching: Bool

    var body: some View {
        let currentNote = model.frame?.note
        let entries = notebook.notes(deleted: deleted, query: query)
        VStack(spacing: 0) {
            NotebookSheetHeader(title: deleted ? "Recently deleted" : "Notes")
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(deleted ? "Search deleted notes" : "Search notes", text: $query)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .focused($searching).submitLabel(.search)
                if !query.isEmpty {
                    Button {
                        query = ""
                        searching = true
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.leading, 14).padding(.trailing, 4).frame(minHeight: 46)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 22).padding(.bottom, 12)

            if entries.isEmpty {
                emptyState
                    .frame(maxHeight: .infinity)
            } else {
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
                                Image(systemName: "arrow.uturn.backward").foregroundStyle(NotebookStyle.accent)
                            } else if entry.id == currentNote {
                                Image(systemName: "checkmark").foregroundStyle(NotebookStyle.accent)
                                    .accessibilityLabel("Current note")
                            }
                        }
                        .padding(.vertical, 7).contentShape(Rectangle())
                    }
                    .accessibilityHint(deleted ? "Restore and open this note" : "Open this note")
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 5, leading: 22, bottom: 5, trailing: 22))
                    .listRowBackground(Color.clear)
                    .swipeActions {
                        if !deleted {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                model.show(notebook.setDeleted(note: entry.id, deleted: true))
                            }
                        }
                    }
                }
                .listStyle(.plain).scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.interactively)
            }
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack { folders; Spacer(); newNote }
                VStack(alignment: .leading) { folders; newNote }
            }
            .font(.subheadline.weight(.medium))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 22).padding(.vertical, 4)
        }
        .background(NotebookStyle.paper)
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

    private var folders: some View {
        Button {
            searching = false
            query = ""
            deleted.toggle()
        } label: {
            Label(deleted ? "All notes" : "Recently deleted", systemImage: deleted ? "arrow.left" : "trash")
                .fixedSize(horizontal: true, vertical: false).frame(minHeight: 44)
        }
        .foregroundStyle(.secondary)
    }

    private var newNote: some View {
        Button {
            model.show(notebook.create())
            dismiss()
        } label: {
            Label("New note", systemImage: "square.and.pencil")
                .fixedSize(horizontal: true, vertical: false).frame(minHeight: 44)
        }
    }
}
