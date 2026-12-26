// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Winify",
    platforms: [.macOS(.v13)],
    targets: [.executableTarget(name: "Winify", resources: [.copy("Assets/Winify.png")])]
)
