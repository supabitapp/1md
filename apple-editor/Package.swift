// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "OneMDEditor",
    platforms: [.macOS(.v14), .iOS(.v18)],
    products: [.library(name: "MarkdownEditing", targets: ["MarkdownEditing"]),
               .executable(name: "1md", targets: ["EditorApp"])],
    dependencies: [.package(url: "https://github.com/swiftlang/swift-markdown.git", exact: "0.9.0")],
    targets: [
        .target(name: "MarkdownEditing", dependencies: [.product(name: "Markdown", package: "swift-markdown")]),
        .executableTarget(name: "EditorApp", dependencies: ["MarkdownEditing"]),
        .testTarget(name: "MarkdownEditingTests", dependencies: ["MarkdownEditing"])
    ]
)
