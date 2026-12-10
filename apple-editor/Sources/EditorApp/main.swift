import AppKit
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private var controller: DocumentWindow?

    private func workspace() throws -> DocumentWindow {
        if let controller { return controller }
        let window = try DocumentWindow(note: .open())
        controller = window
        window.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        return window
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do { _ = try workspace() }
        catch { NSApp.presentError(error); NSApp.terminate(nil) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { controller?.note.finishInput() }

    func application(_ sender: NSApplication, open urls: [URL]) {
        do {
            let window = try workspace()
            for url in urls where url.isFileURL { try window.note.importFile(url) }
            window.showWindow(nil)
        } catch { NSApp.presentError(error) }
    }

    @objc func newNote(_ sender: Any?) { controller?.note.create() }
    @objc func findNote(_ sender: Any?) { controller?.findNote() }
    @objc func devices(_ sender: Any?) { controller?.devices() }
    private var editingNote: Bool {
        guard let window = controller?.window else { return false }
        return NSApp.keyWindow === window && window.attachedSheet == nil
    }

    @objc func undoNote(_ sender: Any?) {
        if editingNote { controller?.note.history(redo: false) }
        else { NSApp.keyWindow?.firstResponder?.undoManager?.undo() }
    }

    @objc func redoNote(_ sender: Any?) {
        if editingNote { controller?.note.history(redo: true) }
        else { NSApp.keyWindow?.firstResponder?.undoManager?.redo() }
    }

    @objc func importMarkdown(_ sender: Any?) {
        guard let window = controller?.window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText, .plainText]
        panel.allowsMultipleSelection = true
        panel.prompt = "Import"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK else { return }
            self?.application(NSApp, open: panel.urls)
        }
    }

    @objc func exportMarkdown(_ sender: Any?) {
        guard let controller, let window = controller.window else { return }
        controller.note.finishInput()
        let text = controller.note.source
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (window.title as NSString).lastPathComponent + ".md"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do { try text.write(to: url, atomically: true, encoding: .utf8) }
            catch { NSApp.presentError(error) }
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(undoNote) {
            return editingNote ? controller?.note.frame.canUndo == true : NSApp.keyWindow?.firstResponder?.undoManager?.canUndo == true
        }
        if item.action == #selector(redoNote) {
            return editingNote ? controller?.note.frame.canRedo == true : NSApp.keyWindow?.firstResponder?.undoManager?.canRedo == true
        }
        return editingNote
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.setActivationPolicy(.regular)
app.delegate = delegate

@MainActor
func menu(_ title: String, _ commands: [(String, String, String)]) -> NSMenu {
    let menu = NSMenu(title: title)
    for (name, action, key) in commands {
        let selector = NSSelectorFromString(action)
        let item = menu.addItem(withTitle: name, action: selector, keyEquivalent: key)
        if delegate.responds(to: selector) { item.target = delegate }
    }
    return menu
}

let main = NSMenu()
for sub in [
    menu("1md", [("Devices…", "devices:", ""), ("Quit 1md", "terminate:", "q")]),
    menu("File", [("New note", "newNote:", "n"), ("Find a note…", "findNote:", "p"),
                  ("Import Markdown…", "importMarkdown:", "o"), ("Export Markdown…", "exportMarkdown:", "S"),
                  ("Close", "performClose:", "w")]),
    menu("Edit", [("Undo", "undoNote:", "z"), ("Redo", "redoNote:", "Z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"),
                  ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")]),
    menu("Format", [("Bold", "formatBold:", "b"), ("Italic", "formatItalic:", "i")]),
    menu("View", [("Toggle Markdown Source", "toggleSource:", "M")])
] {
    let item = main.addItem(withTitle: sub.title, action: nil, keyEquivalent: "")
    item.submenu = sub
}
app.mainMenu = main
app.run()
