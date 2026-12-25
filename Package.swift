// swift-tools-version: 6.4
import PackageDescription

// Every check the compiler has that no target needs to be without; OneGate refuses a target with fewer.
let strict: [SwiftSetting] = [
  .treatAllWarnings(as: .error), .enableUpcomingFeature("ExistentialAny"),
  .enableUpcomingFeature("MemberImportVisibility"),
  .enableUpcomingFeature("InternalImportsByDefault"),
  .strictMemorySafety(),
]

let package = Package(
  name: "swift-ecpay",
  platforms: [.macOS(.v15)],
  products: [
    .library(name: "Ecpay", targets: ["Ecpay"])
  ],
  dependencies: [
    // SHA-256 and MD5 for CheckMacValue, and AES-CBC in its extras, for the invoice payload: Apple's package
    .package(url: "https://github.com/apple/swift-crypto.git", from: "5.2.0"),
    // the Swift Server Workgroup's HTTP client
    .package(url: "https://github.com/swift-server/async-http-client.git", from: "1.37.1"),
    // the sockets AsyncHTTPClient is given (Transport.swift), and the tests' server on 127.0.0.1 standing in for
    // ECPay; AsyncHTTPClient brings it in already
    .package(url: "https://github.com/apple/swift-nio.git", from: "2.106.0"),
    // the errors of a TLS connection that was not made, after which no request was sent (Transport.swift);
    // AsyncHTTPClient brings it in already
    .package(url: "https://github.com/apple/swift-nio-ssl.git", from: "2.38.1"),
  ],
  targets: [
    .target(
      name: "Ecpay",
      dependencies: [
        .product(name: "Crypto", package: "swift-crypto"),
        .product(name: "CryptoExtras", package: "swift-crypto"),
        .product(name: "AsyncHTTPClient", package: "async-http-client"),
        .product(name: "NIOCore", package: "swift-nio"),
        .product(name: "NIOHTTP1", package: "swift-nio"),
        .product(name: "NIOPosix", package: "swift-nio"),
        .product(name: "NIOSSL", package: "swift-nio-ssl"),
      ],
      // the compiler requires each public type to say whether it is Sendable
      swiftSettings: strict + [.treatWarning("ExplicitSendable", as: .error)]),
    .testTarget(
      name: "EcpayTests",
      dependencies: [
        "Ecpay",
        .product(name: "Crypto", package: "swift-crypto"),
        .product(name: "CryptoExtras", package: "swift-crypto"),
        .product(name: "AsyncHTTPClient", package: "async-http-client"),
        .product(name: "NIOCore", package: "swift-nio"),
        .product(name: "NIOPosix", package: "swift-nio"),
        .product(name: "NIOHTTP1", package: "swift-nio"),
        .product(name: "NIOSSL", package: "swift-nio-ssl"),
      ],
      swiftSettings: strict),
    .testTarget(name: "EcpayStageTests", dependencies: ["Ecpay"], swiftSettings: strict),
  ]
)
