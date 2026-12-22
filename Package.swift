// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DecisionInbox",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "DecisionInboxCore", targets: ["DecisionInboxCore"]),
        .executable(name: "DecisionInboxApp", targets: ["DecisionInboxApp"])
    ],
    targets: [
        .target(
            name: "DecisionInboxCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "DecisionInboxApp",
            dependencies: ["DecisionInboxCore"]
        ),
        .testTarget(
            name: "DecisionInboxCoreTests",
            dependencies: ["DecisionInboxCore"]
        )
    ]
)
