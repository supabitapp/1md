import MarkdownEditing
import SwiftUI
import UIKit

struct FormattingMenu: View {
    let apply: (MarkdownCommand) -> Void

    var body: some View {
        Menu {
            Menu("Paragraph style", systemImage: "textformat.size") { actions(MarkdownCommand.headings + [.quote]) }
            Menu("Lists", systemImage: "list.bullet") { actions(MarkdownCommand.lists) }
            Section { actions(MarkdownCommand.inline) }
            Menu("Insert", systemImage: "plus") { actions(MarkdownCommand.inserts) }
        } label: {
            Label("Formatting", systemImage: "textformat")
        }
    }

    private func actions(_ commands: [MarkdownCommand]) -> some View {
        ForEach(commands, id: \.self) { command in
            Button(command.title, systemImage: command.symbol) { apply(command) }
        }
    }
}

extension NoteTextView {
    func makeFormattingToolbar() -> UIToolbar {
        let bar = UIToolbar()
        func action(_ command: MarkdownCommand) -> UIAction {
            UIAction(title: command.title, image: UIImage(systemName: command.symbol)) { [weak self] _ in
                self?.model?.apply(command)
            }
        }
        func menu(_ name: String, _ symbol: String, _ commands: [MarkdownCommand]) -> UIBarButtonItem {
            let item = UIBarButtonItem(image: UIImage(systemName: symbol), menu: UIMenu(children: commands.map(action)))
            item.accessibilityLabel = name
            return item
        }
        func button(_ command: MarkdownCommand) -> UIBarButtonItem {
            let item = UIBarButtonItem(image: UIImage(systemName: command.symbol), primaryAction: action(command))
            item.accessibilityLabel = command.title
            return item
        }
        let dismiss = UIBarButtonItem(image: UIImage(systemName: "keyboard.chevron.compact.down"), primaryAction: UIAction { [weak self] _ in
            self?.resignFirstResponder()
        })
        dismiss.accessibilityLabel = "Hide keyboard"
        bar.items = [
            menu("Paragraph style", "textformat.size", MarkdownCommand.headings + [.quote]),
            menu("Lists", "list.bullet", MarkdownCommand.lists),
            .flexibleSpace(), button(.bold), button(.italic),
            menu("More formatting", "ellipsis", [.underline, .strikethrough, .highlight, .code] + MarkdownCommand.inserts),
            .flexibleSpace(), dismiss
        ]
        bar.sizeToFit()
        return bar
    }
}

struct NoteOutline: View {
    let source: String
    let jump: (DocumentHeading) -> Void

    var body: some View {
        let headings = MarkdownPage(source).headings
        List(headings) { heading in
            Button {
                jump(heading)
            } label: {
                Text(heading.title.isEmpty ? "Untitled heading" : heading.title)
                    .padding(.leading, CGFloat(heading.level - 1) * 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
             .accessibilityHint("Jump to heading")
        }
        .overlay {
            if headings.isEmpty {
                ContentUnavailableView("No headings", systemImage: "list.bullet.indent",
                                       description: Text("Add a heading to navigate this note."))
            }
        }
        .navigationTitle("Outline")
        .navigationBarTitleDisplayMode(.inline)
    }
}
