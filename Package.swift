// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MacPdf",
    defaultLocalization: "tr",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "MacPdf", targets: ["MacPdf"])
    ],
    targets: [
        .executableTarget(
            name: "MacPdf",
            path: "Sources/MacPdf",
            linkerSettings: [
                .linkedFramework("PDFKit"),
                .linkedFramework("AppKit"),
                .linkedFramework("Quartz")
            ]
        ),
        .testTarget(
            name: "MacPdfTests",
            dependencies: ["MacPdf"],
            path: "Tests/MacPdfTests"
        )
    ]
)
