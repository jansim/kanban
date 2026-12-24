// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KanbanCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "KanbanCore", targets: ["KanbanCore"])],
    targets: [
        .target(name: "KanbanCore"),
        .testTarget(name: "KanbanCoreTests", dependencies: ["KanbanCore"]),
    ],
    swiftLanguageModes: [.v5]
)
