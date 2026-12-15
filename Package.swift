// swift-tools-version: 6.0

import Foundation
import PackageDescription

// Standalone Command Line Tools 6.4 ship the Swift Testing plug-in in a subdirectory
// that swift-build doesn't add to its default search path.
let testingPlugins = "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"
let testSettings: [SwiftSetting] =
    FileManager.default.fileExists(atPath: testingPlugins)
    ? [.unsafeFlags(["-plugin-path", testingPlugins])] : []

let package = Package(
    name: "Tandem",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Tandem", targets: ["Tandem"])],
    targets: [
        .executableTarget(name: "Tandem"),
        .testTarget(name: "TandemTests", dependencies: ["Tandem"], swiftSettings: testSettings),
    ]
)
