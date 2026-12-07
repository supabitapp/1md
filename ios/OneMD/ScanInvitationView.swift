import AVFoundation
import PhotosUI
import SwiftUI
import VisionKit

struct ScanInvitationView: View {
    let join: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var camera = Camera.checking
    @State private var code: String?
    @State private var message: String?
    @State private var choosingPhoto = false
    @State private var photo: PhotosPickerItem?
    @State private var choosingFile = false
    @State private var imageSelection: ImageSelection?

    private enum Camera { case checking, available, denied, unavailable }

    var body: some View {
        Group {
            if let code {
                PairingConfirmation(join: { join(code); dismiss() }, scanAgain: { self.code = nil })
            } else {
                VStack(spacing: 0) {
                    cameraView
                    VStack(spacing: 12) {
                        if let message { Text(message).font(.callout) }
                        Menu("Choose QR image", systemImage: "photo") {
                            Button("Photo Library", systemImage: "photo.on.rectangle") { choosingPhoto = true }
                            Button("Browse Files", systemImage: "folder") { choosingFile = true }
                        }
                    }
                    .multilineTextAlignment(.center).padding()
                }
            }
        }
        .navigationTitle("Scan QR code")
        .navigationBarTitleDisplayMode(.inline)
        .photosPicker(isPresented: $choosingPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) { _, selected in
            if let selected { imageSelection = .photo(selected); photo = nil }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.image]) { result in
            switch result {
            case .success(let url): imageSelection = .file(url)
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled { message = "Couldn’t open that file." }
            }
        }
        .task(id: phase) {
            guard phase == .active, DataScannerViewController.isSupported else { camera = .unavailable; return }
            let authorized = await AVCaptureDevice.requestAccess(for: .video)
            guard !Task.isCancelled else { return }
            camera = authorized ? (DataScannerViewController.isAvailable ? .available : .unavailable) : .denied
        }
        .task(id: imageSelection) {
            guard let imageSelection else { return }
            do {
                let decoded = try await imageSelection.invitation()
                try Task.checkCancellation()
                if let decoded { code = decoded; message = nil }
                else { message = "No 1md invitation found. Choose an image that shows the whole QR code." }
            } catch {
                guard !Task.isCancelled else { return }
                message = "Couldn’t read that image. Try another file or photo."
            }
            self.imageSelection = nil
        }
    }

    @ViewBuilder private var cameraView: some View {
        switch camera {
        case .checking:
            ProgressView("Opening camera…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case .available:
            if !choosingPhoto && !choosingFile && imageSelection == nil {
                InvitationScanner { payload in
                    guard code == nil, !choosingPhoto, !choosingFile, imageSelection == nil else { return }
                    if isPairingInvitation(value: payload) { code = payload; message = nil }
                    else { message = "Scan a pairing QR code from 1md." }
                } unavailable: { camera = .unavailable }
            } else { Spacer() }
        case .denied:
            ContentUnavailableView {
                Label("Camera access is off", systemImage: "camera")
            } description: {
                Text("Allow camera access in Settings, or choose a saved QR code.")
            } actions: {
                if let url = URL(string: UIApplication.openSettingsURLString) { Link("Open Settings", destination: url) }
            }
        case .unavailable:
            ContentUnavailableView("Camera unavailable", systemImage: "camera",
                                   description: Text("Choose a saved image of the pairing QR code from your other device."))
        }
    }
}

private enum ImageSelection: Equatable {
    case photo(PhotosPickerItem)
    case file(URL)

    @concurrent func invitation() async throws -> String? {
        switch self {
        case .photo(let item):
            guard let data = try await item.loadTransferable(type: Data.self) else { throw CocoaError(.fileReadCorruptFile) }
            return await InvitationQR.readImage(data)
        case .file(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return await InvitationQR.readImage(try Data(contentsOf: url, options: .mappedIfSafe))
        }
    }
}

struct PairingConfirmation: View {
    let join: () -> Void
    var scanAgain: (() -> Void)? = nil

    var body: some View {
        ContentUnavailableView {
            Label("Pair these devices?", systemImage: "laptopcomputer.and.iphone")
        } description: {
            Text("The notes on both devices will be combined and future edits will sync.")
        } actions: {
            Button("Join notebook", action: join).buttonStyle(.borderedProminent)
            if let scanAgain { Button("Scan again", action: scanAgain) }
        }
    }
}

private struct InvitationScanner: UIViewControllerRepresentable {
    let found: (String) -> Void
    let unavailable: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                               qualityLevel: .accurate, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.parent = self
        guard !scanner.isScanning else { return }
        do { try scanner.startScanning() }
        catch { Task { @MainActor in unavailable() } }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.delegate = nil
        scanner.stopScanning()
    }

    @MainActor final class Coordinator: DataScannerViewControllerDelegate {
        var parent: InvitationScanner
        init(_ parent: InvitationScanner) { self.parent = parent }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let barcode) in items {
                if let payload = barcode.payloadStringValue { parent.found(payload) }
            }
        }

        func dataScanner(_ scanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            parent.unavailable()
        }
    }
}
