// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Pastefin",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Pastefin",
            path: "Sources/Clipstack",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
            ]
        )
    ]
)
