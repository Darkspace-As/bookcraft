// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "BookCraft", platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "BookCore", targets: ["BookCore"]), .executable(name: "bookcraft", targets: ["BookCraftCLI"])],
    targets: [.systemLibrary(name: "CZlib", pkgConfig: "zlib"), .target(name: "BookCore", dependencies: ["CZlib"]), .executableTarget(name: "BookCraftCLI", dependencies: ["BookCore"]), .testTarget(name: "BookCoreTests", dependencies: ["BookCore"])]
)
