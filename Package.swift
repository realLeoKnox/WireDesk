// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "WireDesk",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "WireDesk", resources: [.copy("wiredesk.py")]),
        .testTarget(name: "WireDeskTests", dependencies: ["WireDesk"])
    ]
)
