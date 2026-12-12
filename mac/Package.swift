// swift-tools-version:5.9
// Claudinho para macOS: app de barra de menus + ilha dinâmica no notch.
import PackageDescription

let package = Package(
    name: "Claudinho",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "Claudinho",
            path: "Sources/Claudinho",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("IOKit"),
                .linkedFramework("ServiceManagement"),
            ]
        )
    ]
)
