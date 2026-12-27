// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Core",
    // 14.5 is the oldest that iroh runs on.
    platforms: [.macOS("14.5")],
    products: [
        .library(name: "Core", targets: ["Core"]),
        .library(name: "AppModel", targets: ["AppModel"]),
        .library(name: "Anywhere", targets: ["Anywhere"]),
        .library(name: "SecondScreen", targets: ["SecondScreen"])
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.106.1"),
        .package(url: "https://github.com/apple/swift-nio-ssl.git", from: "2.39.1"),
        .package(url: "https://github.com/apple/swift-certificates.git", from: "1.23.1"),
        .package(url: "https://github.com/apple/swift-crypto.git", from: "5.4.0"),
        .package(url: "https://github.com/apple/swift-asn1.git", from: "1.8.1"),
        // Pinned, because both devices have to speak the same version. See decision 053.
        .package(url: "https://github.com/n0-computer/iroh-ffi.git", exact: "2.0.0")
    ],
    targets: [
        .target(
            name: "Core",
            dependencies: [
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "NIOTLS", package: "swift-nio"),
                .product(name: "NIOWebSocket", package: "swift-nio"),
                .product(name: "NIOSSL", package: "swift-nio-ssl"),
                .product(name: "X509", package: "swift-certificates"),
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "SwiftASN1", package: "swift-asn1")
            ]
        ),
        // Decides what the app shows. The app itself only draws it.
        .target(name: "AppModel", dependencies: ["Core"]),
        // Reaches the phone outside of the Wi-Fi. The only part that knows iroh.
        .target(
            name: "Anywhere",
            dependencies: ["AppModel", "Core", .product(name: "IrohLib", package: "iroh-ffi")]
        ),
        // The phone as a display. The only part that uses what Apple does not document. See decision 055.
        .target(name: "VirtualDisplay"),
        .target(name: "SecondScreen", dependencies: ["AppModel", "Core", "VirtualDisplay"]),
        // Reads the text in photos, for the agent. It runs as a program of its own.
        .target(name: "TextReader"),
        .executableTarget(name: "read-text", dependencies: ["TextReader"]),
        .executableTarget(name: "photo-for-model", dependencies: ["TextReader"]),
        // Lays out a document as a PDF, for the agent. It runs as a program of its own.
        // Always optimised, because looking at every pixel is far too slow otherwise.
        .target(name: "DocumentWriter", swiftSettings: [.unsafeFlags(["-O"])]),
        .executableTarget(name: "write-pdf", dependencies: ["DocumentWriter"]),
        // A development tool that lets the Python fake phone talk to Core. It is not shipped.
        .executableTarget(name: "link-check", dependencies: ["Core", "AppModel", "Anywhere", "SecondScreen"]),
        .testTarget(name: "CoreTests", dependencies: ["Core"]),
        .testTarget(name: "DocumentWriterTests", dependencies: ["DocumentWriter"]),
        .testTarget(name: "TextReaderTests", dependencies: ["TextReader"]),
        .testTarget(name: "AppModelTests", dependencies: ["AppModel", "Core"])
    ]
)
