// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "VoiceNotes",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(name: "VoiceNotes"),
        .testTarget(name: "VoiceNotesTests", dependencies: ["VoiceNotes"]),
    ]
)
