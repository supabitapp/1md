import AppKit
import WebKit

@MainActor
final class Illustrations: NSObject, WKNavigationDelegate {
    struct Drawing: Hashable {
        let kind: String
        let source: String
        let width: Int
        let dark: Bool
    }

    var didFinish: ((Drawing, NSImage) -> Void)?
    private var web: WKWebView?
    private var ready = false
    private var queue: [Drawing] = []
    private var active: Drawing?
    private let drawings = NSCache<WrappedKey, NSImage>()
    private var failed = Set<Drawing>()

    private final class WrappedKey: NSObject {
        let drawing: Drawing
        init(_ drawing: Drawing) { self.drawing = drawing }
        override var hash: Int { drawing.hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as? WrappedKey)?.drawing == drawing }
    }

    func image(kind: String, source: String, width: CGFloat, dark: Bool) -> NSImage? {
        let key = Drawing(kind: kind, source: source, width: Int(width), dark: dark)
        if let image = drawings.object(forKey: WrappedKey(key)) { return image }
        guard source.utf8.count < 50_000, !failed.contains(key), active != key, !queue.contains(key),
              let url = Bundle.main.url(forResource: "render", withExtension: "html", subdirectory: "Rendering") else { return nil }
        queue.append(key)
        if web == nil {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            let view = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: 1200), configuration: configuration)
            web = view
            view.navigationDelegate = self
            view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
            drawings.totalCostLimit = 24 * 1024 * 1024
        }
        next()
        return nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        ready = true
        next()
    }

    private func next() {
        guard ready, active == nil, let web, !queue.isEmpty else { return }
        let job = queue.removeFirst()
        active = job
        web.frame.size.width = CGFloat(job.width)
        Task {
            do {
                let value = try await web.callAsyncJavaScript(
                    "return await illustration(kind, source, width, dark)",
                    arguments: ["kind": job.kind, "source": job.source, "width": job.width, "dark": job.dark],
                    in: nil, contentWorld: .page)
                guard let drawing = value as? [String: Any], let encoded = drawing["png"] as? String,
                      let bytes = Data(base64Encoded: encoded), let image = NSImage(data: bytes),
                      let width = drawing["width"] as? Double, let height = drawing["height"] as? Double
                else { throw CocoaError(.fileReadCorruptFile) }
                image.size = NSSize(width: width, height: height)
                drawings.setObject(image, forKey: WrappedKey(job), cost: Int(image.size.width * image.size.height) * 4)
                didFinish?(job, image)
            } catch {
                failed.insert(job)
            }
            active = nil
            next()
        }
    }
}
