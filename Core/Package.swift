// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OpenTrainingCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "OpenTrainingCore", targets: ["OpenTrainingCore"]),
        .executable(name: "fake-sheets", targets: ["fake-sheets"]),
    ],
    targets: [
        .target(name: "OpenTrainingCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        // A local stand-in for the Google Sheets API. Never linked into the app.
        .target(name: "FakeSheets", dependencies: ["OpenTrainingCore"]),
        .executableTarget(name: "fake-sheets", dependencies: ["FakeSheets"]),
        .testTarget(name: "OpenTrainingCoreTests", dependencies: ["OpenTrainingCore", "FakeSheets"]),
    ]
)
