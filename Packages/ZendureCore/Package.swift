// swift-tools-version:5.9
import PackageDescription

// Logique pure partagée par l'app, le widget et les tests (Foundation seul).
let package = Package(
    name: "ZendureCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ZendureCore", targets: ["ZendureCore"]),
    ],
    targets: [
        .target(name: "ZendureCore"),
    ]
)
