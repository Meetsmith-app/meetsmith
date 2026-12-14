// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Meetsmith",
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "Meetsmith", targets: ["Meetsmith"])],
    targets: [
        .target(name: "MeetsmithCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "Meetsmith", dependencies: ["MeetsmithCore"]),
        .testTarget(name: "MeetsmithCoreTests", dependencies: ["MeetsmithCore"]),
    ]
)
