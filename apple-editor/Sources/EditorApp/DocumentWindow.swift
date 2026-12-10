import AppKit
import SwiftUI
import MarkdownEditing

private extension NSToolbarItem.Identifier {
    static let notes = Self("NotebookNotes")
    static let devices = Self("NotebookDevices")
    static let styles = Self("DocumentStyles")
    static let outline = Self("DocumentOutline")
}

@MainActor
final class DocumentWindow: NSWindowController, NSToolbarDelegate {
    let note: NoteDocument
    let editor: WritingView
    private let storage = NSTextStorage()
    private let bar: NSHostingView<FormatStrip>
    private let inspector: NSHostingView<DocumentOutline>
    private let split = NSSplitViewController()
    private let inspectorItem: NSSplitViewItem

    init(note: NoteDocument) {
        self.note = note
        let size = NSSize(width: 740, height: 680)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        let scroll = NSScrollView(frame: NSRect(origin: .zero, size: size))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let container = NSTextContainer(size: NSSize(width: size.width, height: .greatestFiniteMagnitude))
        let layout = EditorLayout()
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        let editor = WritingView(frame: scroll.bounds, textContainer: container)
        self.editor = editor
        editor.minSize = .zero
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        container.widthTracksTextView = true
        scroll.documentView = editor
        editor.setup(note)
        bar = NSHostingView(rootView: FormatStrip(apply: editor.apply))
        inspector = NSHostingView(rootView: DocumentOutline(headings: [], jump: editor.jump))
        let panel = NSViewController()
        panel.view = inspector
        inspectorItem = NSSplitViewItem(inspectorWithViewController: panel)
        super.init(window: window)
        let writing = NSViewController()
        let surface = NSView()
        writing.view = surface
        scroll.translatesAutoresizingMaskIntoConstraints = false
        bar.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(scroll)
        surface.addSubview(bar)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: surface.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: surface.topAnchor), scroll.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
            bar.centerXAnchor.constraint(equalTo: surface.centerXAnchor), bar.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -16),
            bar.leadingAnchor.constraint(greaterThanOrEqualTo: surface.leadingAnchor, constant: 8),
            bar.trailingAnchor.constraint(lessThanOrEqualTo: surface.trailingAnchor, constant: -8)
        ])
        bar.isHidden = true
        split.addSplitViewItem(NSSplitViewItem(contentListWithViewController: writing))
        inspectorItem.minimumThickness = 180
        inspectorItem.maximumThickness = 300
        inspectorItem.preferredThicknessFraction = 0.30
        inspectorItem.isCollapsed = true
        split.addSplitViewItem(inspectorItem)
        window.contentViewController = split
        window.setContentSize(NSSize(width: 740, height: 680))
        window.contentMinSize = NSSize(width: 360, height: 260)
        window.toolbarStyle = .unified
        let toolbar = NSToolbar(identifier: "Document")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        editor.documentChanged = { [weak self] in
            self?.updateTitle()
            self?.updateOutline()
        }
        updateTitle()
        window.center()
        window.makeFirstResponder(editor)
    }

    required init?(coder: NSCoder) { nil }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.notes, .flexibleSpace, .styles, .outline, .devices] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(toolbar) }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        if id == .notes || id == .devices {
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = id == .notes ? "Find a note" : "Devices"
            item.toolTip = item.label
            item.image = NSImage(systemSymbolName: id == .notes ? "magnifyingglass" : "laptopcomputer.and.iphone", accessibilityDescription: item.label)
            item.target = self
            item.action = id == .notes ? #selector(findNote) : #selector(devices)
            item.isBordered = true
            return item
        }
        guard id == .styles || id == .outline else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        let styles = id == .styles
        item.label = styles ? "Formatting" : "Document outline"
        item.toolTip = styles ? "Show or hide formatting" : "Show or hide the document outline"
        item.image = NSImage(systemSymbolName: styles ? "bold.italic.underline" : "sidebar.right", accessibilityDescription: item.label)
        item.target = self
        item.action = styles ? #selector(toggleFormatting) : #selector(toggleOutline)
        item.isBordered = true
        return item
    }


    private func updateTitle() {
        let line = note.source.split(whereSeparator: \.isNewline).first?.trimmingCharacters(in: .whitespaces) ?? ""
        let title = line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
        window?.title = title.isEmpty ? "Untitled" : String(title.prefix(80))
    }

    @objc func findNote() {
        guard window?.attachedSheet == nil else { return }
        note.listNotes("")
        present(NotebookNotes(document: note) { [weak self] id in
            self?.note.select(id)
            self?.dismissPanel()
        }) { [weak note] in note?.listNotes(nil) }
    }

    @objc func devices() { present(NotebookDevices(document: note)) }

    private func present(_ view: some View, closed: @escaping () -> Void = {}) {
        guard let window, window.attachedSheet == nil else { return }
        note.finishInput()
        let body = VStack(spacing: 0) {
            view
            Divider()
            HStack { Spacer(); Button("Done") { [weak self] in self?.dismissPanel() }.keyboardShortcut(.cancelAction) }.padding(10)
        }
        let panel = NSPanel(contentViewController: NSHostingController(rootView: body))
        window.beginSheet(panel) { _ in closed() }
    }

    private func dismissPanel() {
        guard let window, let sheet = window.attachedSheet else { return }
        window.endSheet(sheet)
        window.makeFirstResponder(editor)
    }

    @objc func toggleFormatting() {
        bar.isHidden.toggle()
        if let scroll = editor.enclosingScrollView {
            scroll.automaticallyAdjustsContentInsets = false
            scroll.contentInsets.bottom = bar.isHidden ? 0 : 56
        }
        window?.makeFirstResponder(editor)
        editor.scrollRangeToVisible(editor.selectedRange())
    }

    @objc func toggleOutline() {
        inspectorItem.isCollapsed.toggle()
        updateOutline()
    }

    private func updateOutline() {
        guard !inspectorItem.isCollapsed else { return }
        inspector.rootView = DocumentOutline(headings: editor.headings, jump: editor.jump)
    }
}

private struct FormatStrip: View {
    let apply: (MarkdownCommand) -> Void
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 1) {
                choices("Paragraph style", "textformat.size", MarkdownCommand.headings)
                action(.task)
                choices("Lists", "list.bullet", MarkdownCommand.lists + [.quote])
                Divider().frame(height: 15)
                action(.bold)
                action(.italic)
                action(.highlight)
                Divider().frame(height: 15)
                action(.link)
                action(.table)
                choices("More formatting", "ellipsis", [.underline, .strikethrough, .code, .image, .codeBlock, .divider])
            }.fixedSize()
            HStack(spacing: 1) {
                choices("Paragraph style", "textformat.size", MarkdownCommand.headings + MarkdownCommand.lists + [.quote])
                action(.bold)
                action(.italic)
                choices("More formatting", "ellipsis", [.underline, .strikethrough, .highlight, .code] + MarkdownCommand.inserts)
            }
        }
        .controlSize(.small).padding(5)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.separator, lineWidth: 0.5) }
    }

    private func action(_ command: MarkdownCommand) -> some View {
        Button { apply(command) } label: { Image(systemName: command.symbol).frame(width: 25, height: 22) }
            .buttonStyle(.borderless).help(command.title).accessibilityLabel(command.title)
    }

    private func choices(_ title: String, _ symbol: String, _ commands: [MarkdownCommand]) -> some View {
        Menu {
            ForEach(commands, id: \.self) { command in Button(command.title) { apply(command) } }
        } label: { Image(systemName: symbol).frame(width: 23, height: 22) }
            .menuStyle(.borderlessButton).fixedSize().help(title).accessibilityLabel(title)
    }
}

private struct DocumentOutline: View {
    let headings: [DocumentHeading]
    let jump: (DocumentHeading) -> Void

    var body: some View {
        Group {
            if headings.isEmpty {
                ContentUnavailableView("No headings", systemImage: "list.bullet.indent",
                                       description: Text("Add a heading to navigate this document."))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(headings) { heading in
                            Button { jump(heading) } label: {
                                Text(heading.title.isEmpty ? "Untitled heading" : heading.title)
                                    .font(.callout).lineLimit(2)
                                    .padding(.leading, CGFloat(heading.level - 1) * 10)
                                    .padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }.padding(12)
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(.background.secondary)
          .accessibilityLabel("Document outline")
    }
}
