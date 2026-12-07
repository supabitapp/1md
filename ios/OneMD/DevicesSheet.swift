import SwiftUI

struct DevicesSheet: View {
    let model: NotebookModel
    let notebook: Notebook
    @State private var invitation = ""
    @State private var copied = false
    @State private var showCode = false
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
                Button {
                    if showCode && model.invitationURL != nil {
                        showCode = false
                    } else {
                        showCode = true
                        model.requestInvitation()
                    }
                } label: {
                    Label(showCode && model.invitationURL != nil ? "Hide QR code" : "Show QR code", systemImage: "qrcode")
                }
                if showCode, let code = model.invitationURL {
                    InvitationCodeView(code: code)
                }
                Button { model.requestInvitation(copy: true) } label: {
                    Label(copied ? "Invitation copied" : "Copy invitation",
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                }
            } header: {
                Text("Invite a device")
            } footer: {
                Text("An invitation works once and expires after five minutes.")
            }
            Section {
                NavigationLink {
                    ScanInvitationView { code in
                        model.show(notebook.join(invitation: code))
                    }
                } label: {
                    Label("Scan QR code", systemImage: "qrcode.viewfinder")
                }
                TextField("Paste invitation", text: $invitation)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .focused($enteringCode).submitLabel(.go).onSubmit(join)
                Button("Join device", action: join).disabled(!hasInvitation)
            } header: {
                Text("Join a notebook")
            } footer: {
                Text("Scan or paste an invitation from your other device. Pairing combines both notebooks.")
            }
        }
        .navigationTitle("Devices")
        .onChange(of: model.invitationURL) { _, code in
            if code == nil { showCode = false }
        }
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
