// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "FinderBreck",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "FinderBreck", targets: ["FinderBreck"]), .library(name: "FinderBreckCore", targets: ["FinderBreckCore"])],
    dependencies: [.package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.99.6")],
    targets: [.target(name: "NativeCopy"), .target(name: "NativeArchive", linkerSettings: [.linkedLibrary("archive")]), .target(name: "FinderBreckCore", dependencies: ["NativeCopy", "NativeArchive"]), .executableTarget(name: "FinderBreck", dependencies: ["FinderBreckCore", "SwiftTerm"]), .testTarget(name: "FinderBreckCoreTests", dependencies: ["FinderBreckCore"]), .testTarget(name: "FinderBreckTests", dependencies: ["FinderBreck"])],
    swiftLanguageModes: [.v5]
)
