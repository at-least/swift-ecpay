import Foundation
import Testing

@testable import Ecpay

@Suite struct ReadmeFactsTests {
  private let readme: String
  private let manifest: String

  init() throws {
    let package = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent()
    readme = try String(contentsOf: package.appending(path: "README.md"), encoding: .utf8)
      .replacingOccurrences(of: "\n", with: " ")
    manifest = try String(contentsOf: package.appending(path: "Package.swift"), encoding: .utf8)
  }

  @Test func theReadmeSaysTheHostsTheLimitsAndTheRequirementsTheCodeHas() throws {
    func text(after start: String, upTo end: Character) throws -> String {
      let rest = try #require(manifest.components(separatedBy: start).dropFirst().first)
      return String(rest.prefix { $0 != end })
    }
    let swift = try text(after: "// swift-tools-version: ", upTo: "\n")
    let macOS = try text(after: ".macOS(.v", upTo: ")")
    for sentence in [
      "| `EcpayURLs.stage` | `\(EcpayURLs.stage.payment)` | `\(EcpayURLs.stage.invoice)` |",
      "| `EcpayURLs.production` | `\(EcpayURLs.production.payment)` | `\(EcpayURLs.production.invoice)` |",
      "(B2C 電子發票, revision \(b2cInvoiceRevision))",
      "is cut at \(ecpayBodyExcerptChars) characters",
      "Each request has \(ecpayRequestBound.components.seconds) seconds, an answer is read up to \(ecpayBodyLimit >> 20) MiB,",
      "It needs Swift \(swift) and macOS \(macOS) or Linux.",
    ] {
      #expect(readme.contains(sentence), "README.md does not say: \(sentence)")
    }
  }
}
