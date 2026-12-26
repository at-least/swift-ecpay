import Testing

@testable import Ecpay

@Suite struct InvoiceTaxTests {
  /// The five members of `Issue` that say how an invoice is taxed.
  private struct Members: Equatable {
    var invType: String
    var taxType: String
    var specialTaxType: Int64
    var clearanceMark = ""
    var zeroTaxRateReason = ""
  }

  // By ECPay's document of Issue (https://developers.ecpay.com.tw/7896/, read 2026-12-26):
  // - InvType 07 takes the TaxType 1, 2, 3 and 9, and 08 takes 3 and 4.
  // - SpecialTaxType is 0 for the TaxType 1, 2 and 9, 8 for 3, and 1 to 8 for 4.
  // - ClearanceMark is required for the TaxType 2, and for 9 with zero-rated items; a ZeroTaxRateReason too, unless the
  //   merchant console has one set.
  @Test func eachTaxWritesTheFiveMembersThatECPaysDocumentTakesOfIt() throws {
    var taxes: [(tax: EcpayInvoiceTax, members: Members)] = [
      (.dutiable, Members(invType: "07", taxType: "1", specialTaxType: 0)),
      (.free(.general), Members(invType: "07", taxType: "3", specialTaxType: 8)),
      (.free(.special), Members(invType: "08", taxType: "3", specialTaxType: 8)),
      (.mixed(zeroRate: nil), Members(invType: "07", taxType: "9", specialTaxType: 0)),
      (
        .zeroRate(EcpayZeroRate(clearanceMark: .notViaCustoms, reason: 71)),
        Members(
          invType: "07", taxType: "2", specialTaxType: 0, clearanceMark: "1",
          zeroTaxRateReason: "71")
      ),
      (
        .zeroRate(EcpayZeroRate(clearanceMark: .viaCustoms, reason: nil)),
        Members(invType: "07", taxType: "2", specialTaxType: 0, clearanceMark: "2")
      ),
      (
        .mixed(zeroRate: EcpayZeroRate(clearanceMark: .viaCustoms, reason: 79)),
        Members(
          invType: "07", taxType: "9", specialTaxType: 0, clearanceMark: "2",
          zeroTaxRateReason: "79")
      ),
      // the document takes none of this: it is written as it is given
      (
        .other(
          EcpayTaxMembers(
            taxType: EcpayTaxType(rawValue: "a"), clearanceMark: EcpayClearanceMark(rawValue: "b"),
            zeroTaxRateReason: "c", specialTaxType: -1, invType: EcpayInvType(rawValue: "d"))),
        Members(
          invType: "d", taxType: "a", specialTaxType: -1, clearanceMark: "b",
          zeroTaxRateReason: "c")
      ),
    ]
    for kind in 1...8 {
      taxes.append(
        (.special(kind: kind), Members(invType: "08", taxType: "4", specialTaxType: Int64(kind))))
    }
    for (tax, want) in taxes {
      let payload = try blankIssueInput { $0.tax = tax }.wireJSON(merchantID: "")
      #expect(payload.member("InvType") == .string(want.invType), "\(tax)")
      #expect(payload.member("TaxType") == .string(want.taxType), "\(tax)")
      #expect(payload.member("SpecialTaxType") == .int(want.specialTaxType), "\(tax)")
      #expect(payload.member("ClearanceMark") == .string(want.clearanceMark), "\(tax)")
      #expect(payload.member("ZeroTaxRateReason") == .string(want.zeroTaxRateReason), "\(tax)")
    }
  }

  @Test func aTaxThatECPaysDocumentDoesNotHaveIsRefusedBeforeAnythingIsSent() async throws {
    var refused: [(tax: EcpayInvoiceTax, fault: String)] = [0, 9, -1, Int.max].map {
      (
        .special(kind: $0),
        "the SpecialTaxType of a special tax is \($0): give the kind of business whose rate it is, from 1 to 8, by the list in ECPay's document of Issue (7896)"
      )
    }
    for reason in [70, 80, 0] {
      let zeroRate = EcpayZeroRate(clearanceMark: .viaCustoms, reason: reason)
      let fault =
        "the ZeroTaxRateReason is \(reason): give one from 71 to 79, by the list in ECPay's document of Issue (7896), or nil where ECPay's merchant console has one set"
      refused += [(.zeroRate(zeroRate), fault), (.mixed(zeroRate: zeroRate), fault)]
    }
    let noMark = EcpayZeroRate(clearanceMark: .unset, reason: 71)
    let fault = "the ClearanceMark of a zero rate is empty: give .viaCustoms or .notViaCustoms"
    refused += [(.zeroRate(noMark), fault), (.mixed(zeroRate: noMark), fault)]
    try await withFakeECPay(answering: FakeAnswer(status: 500)) { fake in
      let client = try invoiceClient(fake.origin)
      for (tax, fault) in refused {
        await #expect(throws: EcpayError.validation(call: .issue, fault), "\(tax)") {
          try await client.issueInvoice(blankIssueInput { $0.tax = tax }, now: fixedNow)
        }
      }
      #expect(fake.received.isEmpty)
    }
  }
}
