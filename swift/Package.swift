// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ShiftTally",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "ShiftTallyCore", targets: ["ShiftTallyCore"])],
    targets: [
        .target(name: "ShiftTallyCore"),
        .testTarget(name: "ShiftTallyCoreTests", dependencies: ["ShiftTallyCore"])
    ]
)
