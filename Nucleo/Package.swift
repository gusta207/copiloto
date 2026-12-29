// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Nucleo",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "Nucleo", targets: ["Nucleo"])],
    targets: [
        .target(name: "Nucleo"),
    ]
)
