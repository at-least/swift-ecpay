// swift-tools-version: 6.4
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]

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
  ],
  targets: [
    .target(
      name: "Ecpay",
      dependencies: [
        .product(name: "Crypto", package: "swift-crypto"),
        .product(name: "CryptoExtras", package: "swift-crypto"),
        .product(name: "AsyncHTTPClient", package: "async-http-client"),
        .product(name: "NIOPosix", package: "swift-nio"),
      ],
      swiftSettings: strict),
    .testTarget(
      name: "EcpayTests",
      dependencies: [
        "Ecpay",
        .product(name: "Crypto", package: "swift-crypto"),
        .product(name: "CryptoExtras", package: "swift-crypto"),
        .product(name: "NIOCore", package: "swift-nio"),
        .product(name: "NIOPosix", package: "swift-nio"),
        .product(name: "NIOHTTP1", package: "swift-nio"),
      ],
      swiftSettings: strict),
    .testTarget(name: "EcpayStageTests", dependencies: ["Ecpay"], swiftSettings: strict),
  ]
)
