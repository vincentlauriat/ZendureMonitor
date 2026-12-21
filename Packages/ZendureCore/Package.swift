// swift-tools-version:5.9
import PackageDescription

// Logique pure partagée par l'app, le widget, les tests et la future app iPhone (Foundation seul).
let package = Package(
    name: "ZendureCore",
    platforms: [.macOS("26.0"), .iOS("26.0")],
    products: [
        .library(name: "ZendureCore", targets: ["ZendureCore"]),
    ],
    targets: [
        .target(name: "ZendureCore"),
    ]
)
