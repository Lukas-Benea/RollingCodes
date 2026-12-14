// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "RollingCodesCore",
    platforms: [.macOS(.v14)],
    products: [.library(name: "RollingCodesCore", targets: ["RollingCodesCore"])],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .target(name: "CProjectFilesystem"),
        .target(name: "RollingCodesCore", dependencies: ["CSQLite", "CProjectFilesystem"]),
        .testTarget(name: "RollingCodesCoreTests", dependencies: ["RollingCodesCore"])
    ]
)
