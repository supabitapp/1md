import SwiftUI

struct DevicesSheet: View {
    let model: NotebookModel
    let notebook: Notebook
    @State private var invitation = ""
    @State private var copied = false
    @FocusState private var enteringCode: Bool

    var body: some View {
        VStack(spacing: 0) {
            NotebookSheetHeader(title: "Devices")
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let frame = model.frame {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(frame.status, systemImage: "laptopcomputer.and.iphone")
                                .font(.subheadline.weight(.medium))
                            if !frame.peers.isEmpty {
                                Text("Editing this note: " + frame.peers.map(\.device).joined(separator: ", "))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Invite a device").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                        Text("Copy an invitation to open this notebook on your other device. It expires in five minutes.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button(action: model.copyInvitation) {
                            Label(copied ? "Invitation copied" : "Copy invitation",
                                  systemImage: copied ? "checkmark" : "doc.on.doc")
                                .font(.subheadline.weight(.semibold)).padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .background(NotebookStyle.accent.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain).foregroundStyle(NotebookStyle.accent)
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Join a notebook").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                        Text("Paste the invitation from your other device. Pairing merges both notebooks.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        TextField("Paste invitation", text: $invitation)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                            .focused($enteringCode).submitLabel(.go).onSubmit(join)
                            .padding(.horizontal, 14).frame(minHeight: 48)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                        Button(action: join) {
                            Text("Join device").font(.headline).frame(maxWidth: .infinity, minHeight: 46)
                                .foregroundStyle(hasInvitation ? NotebookStyle.paper : Color.secondary)
                                .background(hasInvitation ? NotebookStyle.accent : Color.secondary.opacity(0.12),
                                            in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain).disabled(!hasInvitation)
                    }
                }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(.horizontal, 22).padding(.top, 4).padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(NotebookStyle.paper)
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
