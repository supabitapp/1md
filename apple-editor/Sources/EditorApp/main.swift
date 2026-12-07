import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let controller = NSDocumentController.shared

@MainActor
func menu(_ title: String, _ commands: [(String, String, String)]) -> NSMenu {
    let menu = NSMenu(title: title)
    for (name, action, key) in commands {
        menu.addItem(withTitle: name, action: NSSelectorFromString(action), keyEquivalent: key)
    }
    return menu
}

let main = NSMenu()
for sub in [
    menu("1md", [("Quit 1md", "terminate:", "q")]),
    menu("File", [("New", "newDocument:", "n"), ("Open…", "openDocument:", "o"), ("Close", "performClose:", "w"),
                  ("Save", "saveDocument:", "s"), ("Save As…", "saveDocumentAs:", "S")]),
    menu("Edit", [("Undo", "undo:", "z"), ("Redo", "redo:", "Z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"),
                  ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")]),
    menu("Format", [("Bold", "formatBold:", "b"), ("Italic", "formatItalic:", "i")]),
    menu("View", [("Toggle Markdown Source", "toggleSource:", "M")])
] {
    let item = main.addItem(withTitle: sub.title, action: nil, keyEquivalent: "")
    item.submenu = sub
}
app.mainMenu = main

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
let delegate = AppDelegate()
app.delegate = delegate
app.run()
