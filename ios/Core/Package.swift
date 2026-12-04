// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "KrovaCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "KrovaCore", targets: ["KrovaCore"])],
    dependencies: [
        // Uber H3 altıgen ızgarası (H3 C kütüphanesi paketin içinde); sürüm sabitlenir
        .package(url: "https://github.com/pawelmajcher/SwiftyH3.git", exact: "0.6.0")
    ],
    targets: [
        .target(name: "KrovaCore", dependencies: [.product(name: "SwiftyH3", package: "SwiftyH3")]),
        .testTarget(name: "KrovaCoreTests", dependencies: ["KrovaCore"])
    ]
)
