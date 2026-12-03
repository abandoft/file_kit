// swift-tools-version: 5.9
import Foundation
import PackageDescription

let plugin = Target.target(name: "file_kit")
let package = Package(
    name: "file_kit",
    platforms: [.iOS(.v13), .macOS(.v10_15)],
    products: [.library(name: "file-kit", targets: ["file_kit"])],
    targets: [plugin]
)

// Flutter 3.41+ supplies an adjacent Swift package. Earlier engines provide
// Flutter through the host project's framework search paths.
let pluginsDirectory = URL(fileURLWithPath: Context.packageDirectory).deletingLastPathComponent()
let frameworkManifest = pluginsDirectory.appendingPathComponent("FlutterFramework/Package.swift")
if FileManager.default.fileExists(atPath: frameworkManifest.path) {
    package.dependencies.append(.package(name: "FlutterFramework", path: "../FlutterFramework"))
    plugin.dependencies.append(.product(name: "FlutterFramework", package: "FlutterFramework"))
}
