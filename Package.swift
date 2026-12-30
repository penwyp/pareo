// swift-tools-version: 6.2
import PackageDescription
let package = Package(
    name: "Pareo", platforms: [.macOS(.v14)],
    products: [.library(name: "PareoCore", targets: ["PareoCore"]),
               .executable(name: "pareo", targets: ["PareoCLI"]),
               .executable(name: "PareoDesktop", targets: ["PareoApp"])],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-markdown.git", exact: "0.9.0"),
        .package(url: "https://github.com/swiftlang/swift-cmark.git", exact: "0.9.0"),
        .package(url: "https://github.com/2389-research/MermaidKit.git", exact: "2.13.0")
    ],
    targets: [
        .target(name: "PareoCore", dependencies: [
            .product(name: "Markdown", package: "swift-markdown"),
            .product(name: "cmark-gfm", package: "swift-cmark"),
            .product(name: "cmark-gfm-extensions", package: "swift-cmark"),
            .product(name: "MermaidLayout", package: "MermaidKit")]),
        .executableTarget(name: "PareoCLI", dependencies: ["PareoCore",
            .product(name: "MermaidRender", package: "MermaidKit", condition: .when(platforms: [.macOS])),
            .product(name: "MermaidLayout", package: "MermaidKit", condition: .when(platforms: [.macOS]))]),
        .executableTarget(name: "PareoApp", dependencies: ["PareoCore",
            .product(name: "MermaidRender", package: "MermaidKit", condition: .when(platforms: [.macOS])),
            .product(name: "MermaidLayout", package: "MermaidKit")]),
        .testTarget(name: "PareoCoreTests", dependencies: ["PareoCore"], resources:[.copy("Fixtures")]),
        .testTarget(name: "PareoAppTests", dependencies: ["PareoApp", "PareoCore"])
    ]
)
