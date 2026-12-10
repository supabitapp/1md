import SwiftUI

struct NotebookNotes: View {
    let document: NoteDocument
    let select: (String) -> Void
    @State private var search = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Find a note", text: $search).textFieldStyle(.roundedBorder)
            if document.notes.isEmpty {
                ContentUnavailableView(search.isEmpty ? "No notes yet" : "No matching notes", systemImage: "note.text")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(document.notes, id: \.id) { entry in
                    Button { select(entry.id) } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(entry.title).lineLimit(1)
                                Text(entry.preview).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            if entry.id == document.frame.note { Image(systemName: "checkmark") }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }.padding().frame(width: 330, height: 320)
        .onChange(of: search) { _, query in document.listNotes(query) }
    }
}

struct NotebookDevices: View {
    let document: NoteDocument
    @State private var code = ""
    @State private var showingQR = false

    var body: some View {
        Form {
            LabeledContent("Sync status", value: document.frame.status)
            Section("Invite a device") {
                Button(showingQR && document.invitation != nil ? "Hide QR code" : "Show QR code") {
                    if showingQR && document.invitation != nil { showingQR = false }
                    else { showingQR = true; document.invite() }
                }
                if showingQR, let invite = document.invitation {
                    InvitationCodeView(code: invite.url).frame(maxHeight: 195)
                    Text("Scan in 1md on your iPhone. This invitation works once and expires after five minutes.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Copy invitation") {
                        guard let active = document.notebook.activeInvitation(), active.code == invite.code else { return }
                        let board = NSPasteboard.general
                        board.clearContents()
                        board.setString(active.code, forType: .string)
                        let revision = board.changeCount
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(active.remainingMs))
                            if board.changeCount == revision { board.clearContents() }
                        }
                    }
                }
            }
            Section("Join a notebook") {
                TextField("Paste invitation", text: $code)
                Text("Pairing combines the notes on both devices.").font(.caption).foregroundStyle(.secondary)
                Button("Join notebook") { document.join(code); code = "" }.disabled(!isPairingInvitation(value: code))
            }
        }.formStyle(.grouped).frame(width: 380, height: showingQR && document.invitation != nil ? 490 : 260)
    }
}
