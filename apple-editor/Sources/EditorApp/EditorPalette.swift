import AppKit

@MainActor
enum EditorPalette {
    static let ink = color(light: 0x444444, dark: 0xdfe0e0)
    static let paper = color(light: 0xffffff, dark: 0x1d1e1f)
    static let secondary = color(light: 0x777777, dark: 0xa2a3a4)
    static let fill = color(light: 0xf3f5f7, dark: 0x2e2f30)
    static let line = color(light: 0xd9d9d9, dark: 0x525354)
    static let highlight = color(light: 0xd3ffa4, dark: 0x3175a8)

    private static func color(light: Int, dark: Int) -> NSColor {
        NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
    }
}
