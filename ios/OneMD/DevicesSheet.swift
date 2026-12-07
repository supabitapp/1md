import SwiftUI

struct DevicesSheet: View {
    let model: NotebookModel
    let notebook: Notebook
    @State private var invitation = ""
    @State private var copied = false
    @FocusState private var enteringCode: Bool

    var body: some View {
        Form {
            if let frame = model.frame {
                Section("Sync status") {
                    Label(frame.status, systemImage: "laptopcomputer.and.iphone")
                    if !frame.peers.isEmpty {
                        LabeledContent("Editing this note", value: frame.peers.map(\.device).joined(separator: ", "))
                    }
                }
            }
            Section {
                Button(action: model.copyInvitation) {
                    Label(copied ? "Invitation copied" : "Copy invitation",
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                }
            } header: {
                Text("Invite a device")
            } footer: {
                Text("Copy an invitation to open this notebook on your other device. It expires in five minutes.")
            }
            Section {
                TextField("Paste invitation", text: $invitation)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .focused($enteringCode).submitLabel(.go).onSubmit(join)
                Button("Join device", action: join).disabled(!hasInvitation)
            } header: {
                Text("Join a notebook")
            } footer: {
                Text("Paste the invitation from your other device. Pairing merges both notebooks.")
            }
        }
        .navigationTitle("Devices")
        .task(id: model.invitationCopiedAt) {
            guard let date = model.invitationCopiedAt else { copied = false; return }
            let remaining = date.addingTimeInterval(3).timeIntervalSinceNow
            copied = remaining > 0
            guard copied else { return }
            try? await Task.sleep(for: .seconds(remaining))
            if !Task.isCancelled { copied = false }
        }
    }

    private var hasInvitation: Bool {
        !invitation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func join() {
        guard hasInvitation else { return }
        enteringCode = false
        model.show(notebook.join(invitation: invitation))
        invitation = ""
    }
}
