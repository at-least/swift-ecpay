import Testing

@testable import Ecpay

@Suite struct InvoiceTaxTests {
  /// The six members of `Issue` that say how an invoice is taxed, each nil where the payload lacks it.
  private struct Members: Equatable {
    var invType: JSONValue?
    var taxType: JSONValue?
    var specialTaxType: JSONValue?
    var clearanceMark: JSONValue?
    var zeroTaxRateReason: JSONValue?
    var taxAmount: JSONValue?

    init(
      invType: String, taxType: String, specialTaxType: Int64, clearanceMark: String = "",
      zeroTaxRateReason: String = "", taxAmount: Int64?
    ) {
      self.invType = .string(invType)
      self.taxType = .string(taxType)
      self.specialTaxType = .int(specialTaxType)
      self.clearanceMark = .string(clearanceMark)
      self.zeroTaxRateReason = .string(zeroTaxRateReason)
      self.taxAmount = taxAmount.map { .int($0) }
    }

    /// The members that an invoice taxed by `tax` is sent with.
    init(sentFor tax: EcpayInvoiceTax) throws {
      let payload = try blankIssueInput { $0.tax = tax }.wireJSON(merchantID: "")
      invType = payload.member("InvType")
      taxType = payload.member("TaxType")
      specialTaxType = payload.member("SpecialTaxType")
      clearanceMark = payload.member("ClearanceMark")
      zeroTaxRateReason = payload.member("ZeroTaxRateReason")
      taxAmount = payload.member("TaxAmount")
    }
  }

  // By ECPay's document of Issue (https://developers.ecpay.com.tw/7896/, read 2026-12-26):
  // - InvType 07 takes the TaxType 1, 2, 3 and 9, and 08 takes 3 and 4.
  // - SpecialTaxType is 0 for the TaxType 1, 2 and 9, 8 for 3, and 1 to 8 for 4.
  // - ClearanceMark is required for the TaxType 2, and for 9 with zero-rated items; a ZeroTaxRateReason too, unless the
  //   merchant console has one set.
  // - the note under TaxAmount is 特種稅額發票請直接帶0, and InvType 08 is 特種稅額.
  @Test func eachTaxWritesTheSixMembersThatECPaysDocumentTakesOfIt() throws {
    let zeroRate = EcpayZeroRate(clearanceMark: .notViaCustoms, reason: .exportedGoods)
    let zeroRateWithNoReason = EcpayZeroRate(clearanceMark: .viaCustoms, reason: nil)
    var taxes: [(tax: EcpayInvoiceTax, members: Members)] = [
      (.freeSpecial, Members(invType: "08", taxType: "3", specialTaxType: 8, taxAmount: 0)),
      // nil where a case is given no taxAmount at all
      (.dutiable(), Members(invType: "07", taxType: "1", specialTaxType: 0, taxAmount: nil)),
      (.freeGeneral(), Members(invType: "07", taxType: "3", specialTaxType: 8, taxAmount: nil)),
      (
        .zeroRate(zeroRateWithNoReason),
        Members(
          invType: "07", taxType: "2", specialTaxType: 0, clearanceMark: "2", taxAmount: nil)
      ),
      (
        .mixed(zeroRate: nil),
        Members(invType: "07", taxType: "9", specialTaxType: 0, taxAmount: nil)
      ),
    ]
    for taxAmount: Int64? in [nil, 0, 5] {
      taxes += [
        (
          .dutiable(taxAmount: taxAmount),
          Members(invType: "07", taxType: "1", specialTaxType: 0, taxAmount: taxAmount)
        ),
        (
          .zeroRate(zeroRate, taxAmount: taxAmount),
          Members(
            invType: "07", taxType: "2", specialTaxType: 0, clearanceMark: "1",
            zeroTaxRateReason: "71", taxAmount: taxAmount)
        ),
        (
          .freeGeneral(taxAmount: taxAmount),
          Members(invType: "07", taxType: "3", specialTaxType: 8, taxAmount: taxAmount)
        ),
        (
          .mixed(zeroRate: nil, taxAmount: taxAmount),
          Members(invType: "07", taxType: "9", specialTaxType: 0, taxAmount: taxAmount)
        ),
        (
          .mixed(zeroRate: zeroRate, taxAmount: taxAmount),
          Members(
            invType: "07", taxType: "9", specialTaxType: 0, clearanceMark: "1",
            zeroTaxRateReason: "71", taxAmount: taxAmount)
        ),
        // the document takes none of this: it is written as it is given
        (
          .other(
            EcpayTaxMembers(
              taxType: EcpayTaxType(rawValue: "a"),
              clearanceMark: EcpayClearanceMark(rawValue: "b"), zeroTaxRateReason: "c",
              specialTaxType: -1, invType: EcpayInvType(rawValue: "d"), taxAmount: taxAmount)),
          Members(
            invType: "d", taxType: "a", specialTaxType: -1, clearanceMark: "b",
            zeroTaxRateReason: "c", taxAmount: taxAmount)
        ),
      ]
    }
    for (tax, want) in taxes {
      #expect(try Members(sentFor: tax) == want, "\(tax)")
    }
  }

  // The SpecialTaxType of each kind, by the list in ECPay's document of Issue (7896).
  @Test(
    arguments: [
      (.hostessVenue, 1), (.nightclub, 2), (.financialCoreIncome, 3),
      (.reinsurancePremium, 4), (.financialNonCoreIncome, 5), (.bankingAndInsuranceCoreIncome, 6),
      (.bankingAndInsuranceCoreIncomeUntilJune2014, 7), (.freeOrNoSpecialTaxOfASale, 8),
    ] as [(EcpaySpecialTaxKind, Int64)])
  func eachKindOfSpecialTaxIsSentAsItsNumberWithATaxAmountOf0(
    _ kind: EcpaySpecialTaxKind, _ number: Int64
  ) throws {
    #expect(
      try Members(sentFor: .special(kind: kind))
        == Members(invType: "08", taxType: "4", specialTaxType: number, taxAmount: 0))
  }

  // The ZeroTaxRateReason of each, by the list in ECPay's document of Issue (7896).
  @Test(arguments: [
    (EcpayZeroTaxRateReason.exportedGoods, "71"), (.exportRelatedServices, "72"),
    (.dutyFreeShopGoods, "73"), (.suppliesToBondedAreaBusinesses, "74"),
    (.internationalTransport, "75"), (.internationalTransportCraft, "76"),
    (.suppliesToInternationalTransportCraft, "77"), (.bondedAreaGoodsExportedDirectly, "78"),
    (.bondedAreaGoodsStoredForExport, "79"),
  ])
  func eachReasonOfAZeroRateIsSentAsItsNumber(
    _ reason: EcpayZeroTaxRateReason, _ number: String
  ) throws {
    #expect(
      try Members(
        sentFor: .zeroRate(EcpayZeroRate(clearanceMark: .viaCustoms, reason: reason)))
        == Members(
          invType: "07", taxType: "2", specialTaxType: 0, clearanceMark: "2",
          zeroTaxRateReason: number, taxAmount: nil))
  }
}
