// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

// BEGIN: Generated WebAPI traits - Do not edit manually
let webAPITraits: [String] = [
    "WebAPI_Admin",
    "WebAPI_Agents",
    "WebAPI_Api",
    "WebAPI_Apps",
    "WebAPI_Assistant",
    "WebAPI_Auth",
    "WebAPI_Blocks",
    "WebAPI_Bookmarks",
    "WebAPI_Bots",
    "WebAPI_Calls",
    "WebAPI_Canvases",
    "WebAPI_Chat",
    "WebAPI_Conversations",
    "WebAPI_DND",
    "WebAPI_Emoji",
    "WebAPI_Entity",
    "WebAPI_Files",
    "WebAPI_Functions",
    "WebAPI_Lists",
    "WebAPI_Migration",
    "WebAPI_OAuth",
    "WebAPI_OpenID",
    "WebAPI_Pins",
    "WebAPI_Reactions",
    "WebAPI_Reminders",
    "WebAPI_Search",
    "WebAPI_Slackbot",
    "WebAPI_Stars",
    "WebAPI_Team",
    "WebAPI_Todos",
    "WebAPI_Tooling",
    "WebAPI_Usergroups",
    "WebAPI_Users",
    "WebAPI_Views",
    "WebAPI_Workflows",
]

var traits: [Trait] = webAPITraits.map { .trait(name: $0) }
// END: Generated WebAPI traits

traits.append(.trait(name: "SocketMode", enabledTraits: ["WebAPI_Apps"]))
traits.append(.trait(name: "Events"))
traits.append(.trait(name: "HummingbirdHTTPAdapter"))
traits.append(.trait(name: "SwiftConfiguration"))

// By default, enable all traits except optional integrations.
let defaultTraitNames = traits
    .map(\.name)
    .filter { !["HummingbirdHTTPAdapter", "SwiftConfiguration"].contains($0) }
traits.append(.default(enabledTraits: Set(defaultTraitNames)))

let package = Package(
    name: "swift-slack",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "SlackClient", targets: ["SlackClient"]),
        .library(name: "SlackApp", targets: ["SlackApp"]),
        .library(name: "SlackKit", targets: ["SlackKit"]),
        .library(name: "SlackBlockKit", targets: ["SlackBlockKit"]),
        .library(name: "SlackBlockKitDSL", targets: ["SlackBlockKitDSL"]),
        .library(name: "SlackWebhook", targets: ["SlackWebhook"]),
    ],
    traits: Set(traits),
    dependencies: [
        .package(url: "https://github.com/apple/swift-configuration", from: "1.0.0"),
        .package(url: "https://github.com/apple/swift-crypto", from: "4.3.0"),
        .package(url: "https://github.com/apple/swift-log.git", from: "1.10.1"),
        .package(url: "https://github.com/apple/swift-nio", from: "2.106.0"),
        .package(url: "https://github.com/apple/swift-openapi-runtime.git", from: "1.13.0"),
        .package(url: "https://github.com/hummingbird-project/hummingbird.git", from: "2.0.0"),
        .package(url: "https://github.com/hummingbird-project/swift-websocket", from: "1.6.2"),
        .package(url: "https://github.com/swift-server/swift-openapi-async-http-client.git", from: "1.1.0"),
        .package(url: "https://github.com/swift-server/swift-service-lifecycle.git", from: "2.3.0"),
        .package(url: "https://github.com/swiftlang/swift-docc-plugin", from: "1.4.6"),
    ],
    targets: [
        .target(
            name: "SlackKit",
            dependencies: [
                .target(name: "SlackApp"),
                .target(name: "SlackClient"),
                .target(name: "SlackBlockKit"),
            ],
        ),
        .target(
            name: "SlackClient",
            dependencies: [
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
                .product(name: "Logging", package: "swift-log"),
                .product(
                    name: "Configuration", package: "swift-configuration",
                    condition: .when(traits: ["SwiftConfiguration"]),
                ),
                .target(name: "SlackBlockKit"),
            ],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency"),
                .unsafeFlags(["-Xfrontend", "-disable-availability-checking"], .when(configuration: .debug)),
            ],
        ),
        .testTarget(
            name: "SlackClientTests",
            dependencies: [
                "SlackClient",
                .product(name: "Logging", package: "swift-log"),
                .product(
                    name: "Configuration", package: "swift-configuration",
                    condition: .when(traits: ["SwiftConfiguration"]),
                ),
            ],
        ),
        .target(
            name: "SlackApp",
            dependencies: [
                .target(name: "SlackClient"),
                .target(name: "SlackBlockKit"),
                .product(name: "OpenAPIAsyncHTTPClient", package: "swift-openapi-async-http-client"),
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
                .product(name: "Logging", package: "swift-log"),
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
                .product(
                    name: "NIOCore", package: "swift-nio",
                    condition: .when(traits: ["SocketMode", "HummingbirdHTTPAdapter"]),
                ),
                .product(
                    name: "NIOFoundationCompat", package: "swift-nio",
                    condition: .when(traits: ["SocketMode", "HummingbirdHTTPAdapter"]),
                ),
                .product(
                    name: "WSClient", package: "swift-websocket",
                    condition: .when(traits: ["SocketMode"]),
                ),
                .product(
                    name: "Hummingbird", package: "hummingbird",
                    condition: .when(traits: ["HummingbirdHTTPAdapter"]),
                ),
            ],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency"),
                .unsafeFlags(["-Xfrontend", "-disable-availability-checking"], .when(configuration: .debug)),
            ],
        ),
        .testTarget(
            name: "SlackAppE2ETests",
            dependencies: [
                "SlackApp",
                "SlackClient",
                .product(name: "Logging", package: "swift-log"),
            ],
        ),
        .testTarget(
            name: "SlackAppTests",
            dependencies: [
                "SlackApp",
                "SlackClient",
                "SlackBlockKit",
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOEmbedded", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "NIOWebSocket", package: "swift-nio"),
                .product(name: "ServiceLifecycleTestKit", package: "swift-service-lifecycle"),
            ],
        ),
        .target(
            name: "SlackBlockKit",
            dependencies: [
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
            ],
        ),
        .testTarget(
            name: "SlackBlockKitTests",
            dependencies: ["SlackBlockKit"],
        ),
        .target(
            name: "SlackBlockKitDSL",
            dependencies: [
                .target(name: "SlackBlockKit"),
            ],
        ),
        .testTarget(
            name: "SlackBlockKitDSLTests",
            dependencies: ["SlackBlockKitDSL"],
        ),
        .target(
            name: "SlackWebhook",
            dependencies: [
                .target(name: "SlackBlockKit"),
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
            ],
        ),
        .testTarget(
            name: "SlackWebhookTests",
            dependencies: [
                "SlackWebhook",
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
            ],
        ),
    ],
)
