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

  // Every number of the paragraph is taken for a code, but for the ones named here that are something else: so a code that is
  // added to it is seen, however long it is, and a number of another kind makes this fail until it is named here too.
  @Test func theReadmeNamesTheTransCodesOfARefusalThatTheCodeHas() throws {
    let start = "ECPay refuses some invoice requests by a `TransCode`, "
    let from = try #require(readme.range(of: start), "README.md has no paragraph: \(start)")
    // the blank line after a paragraph is two spaces here
    var paragraph = try #require(
      String(readme[from.lowerBound...]).components(separatedBy: "  ").first)
    paragraph.replace(/status [0-9]+/, with: "")
    for otherNumber in [
      "`InvoiceDate` of `20261225`", "any other `TransCode` but 1 ",
      "over \(ecpayBodyLimit >> 20) MiB",
    ] {
      #expect(paragraph.contains(otherNumber), "README.md's paragraph does not say: \(otherNumber)")
      paragraph = paragraph.replacingOccurrences(of: otherNumber, with: "")
    }
    let named = Set(paragraph.matches(of: /\b[0-9]+\b/).compactMap { Int64($0.output) })
    #expect(
      named == transCodesOfARefusal,
      "README.md's paragraph that begins \"\(start)\" names the codes \(named.sorted()), and transCodesOfARefusal in Sources/Ecpay/EcpayEnvelope.swift has \(transCodesOfARefusal.sorted()): write the same codes in both"
    )
  }
}
