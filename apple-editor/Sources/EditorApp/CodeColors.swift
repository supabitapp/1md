import AppKit
import JavaScriptCore

@MainActor
enum CodeColors {
    private static let parser: JSContext? = {
        guard let context = JSContext(), let directory = Bundle.main.resourceURL?.appendingPathComponent("Rendering/prism"),
              let base = try? String(contentsOf: directory.appendingPathComponent("prism.js"), encoding: .utf8) else { return nil }
        context.evaluateScript(base)
        for name in ["swift", "rust", "python", "json", "bash", "java", "kotlin", "typescript"] {
            if let grammar = try? String(contentsOf: directory.appendingPathComponent("prism-\(name).min.js"), encoding: .utf8) {
                context.evaluateScript(grammar)
            }
        }
        context.evaluateScript("""
            function spans(code, language) {
                const grammar = Prism.languages[language];
                if (!grammar) return [];
                const spans = [];
                let offset = 0;
                function visit(value, type) {
                    if (typeof value === "string") {
                        if (type) spans.push([offset, value.length, type]);
                        offset += value.length;
                    } else if (Array.isArray(value)) {
                        for (const part of value) visit(part, type);
                    } else visit(value.content, value.type);
                }
                visit(Prism.tokenize(code, grammar));
                return spans;
            }
            """)
        return context
    }()

    static func apply(_ language: String, to text: NSMutableAttributedString, range: NSRange) {
        guard range.length <= 100_000, !language.isEmpty, let parser,
              let tokens = parser.objectForKeyedSubscript("spans")?.call(withArguments: [
                (text.string as NSString).substring(with: range), language.lowercased()
              ])?.toArray() as? [[Any]] else { return }
        for token in tokens {
            guard token.count == 3, let start = token[0] as? Int, let length = token[1] as? Int,
                  start >= 0, length > 0, start + length <= range.length, let type = token[2] as? String else { continue }
            let color: NSColor
            switch type {
            case "comment", "prolog": color = .secondaryLabelColor
            case "string", "char", "attr-value": color = .systemRed
            case "constant", "number", "boolean": color = .systemBlue
            case "keyword", "atrule": color = .systemPurple
            case "function", "class-name", "tag", "property": color = .systemTeal
            default: continue
            }
            text.addAttribute(.foregroundColor, value: color, range: NSRange(location: range.location + start, length: length))
        }
    }
}
