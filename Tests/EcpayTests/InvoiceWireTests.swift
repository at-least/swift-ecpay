import Testing

@testable import Ecpay

func shapedIssueInput() -> EcpayIssueInvoiceInput {
  EcpayIssueInvoiceInput(
    relateNumber: "ord_~!*()'",
    customerEmail: "user+tag@example.com",
    // ECPay's document takes no carrier 1 beside a tax ID and Print 1: the input is here for its bytes
    recipient: .other(
      EcpayRecipientMembers(
        customerIdentifier: "12345678",
        customerName: "手機殼專賣 A&B <Co> \"q\"\n\u{2028}",
        customerAddr: " ",
        print: .yes,
        donation: .no,
        carrierType: .ecpay)),
    tax: .dutiable(),
    salesAmount: 80,
    items: [
      EcpayInvoiceItem(
        itemSeq: 1, itemName: "手機殼", itemCount: 1, itemWord: "項", itemPrice: 100,
        itemTaxType: .dutiable, itemAmount: 100),
      EcpayInvoiceItem(
        itemSeq: 2, itemName: "折扣", itemCount: 1, itemWord: "項", itemPrice: -20,
        itemTaxType: .dutiable, itemAmount: -20),
    ],
    vat: .taxIncluded)
}

// The three ciphertexts are OpenSSL's AES-128-CBC over Python's quote_plus of the payload's JSON (with `~` as %7E),
// under the stage invoice keys: computed outside this package, the same way that reproduces ECPay's published
// ciphertexts.

/// `shapedIssueInput()` as merchant 2000132.
let shapedIssueCiphertext =
  "XeEOdHpTRvxKEqs/JD9RSd16s7VtpyWVCN6AV44pKTV7XoPByaStato0iqOI39rIlwFTCiO5Bgf1Vdtu60y2qTQda6zQ/unJso/uRujaE+wDKyL5rKXFGV69tWBjzPMtQ0hd0ULMfp4LbUkOnsIEksYGixfd51j4F1BG9KtbcTSw/X4kRQHxjx1AoR2s4zkSNhbrRNU0SO6QK6K2faBvDSejJq2m3Vc7ZPfTeSZVhvsjNK9Jp4AmybHz5udIrReyLXq8RxzJuvkzsniQVzAz9ul4xUpkudrb7R5vdrCHQG8qNpPPSTXfKroUEjjauMDtU0YmUFUsQbSOPGGhHHUJjEnF1P2lDOehq+3L6wxRtFhioVCLymwuDGYfj4G3OewTKMsPaZki5oYFI2Gh7YdNlxxr5VbBzLFA270EzUrRmZKewR+9HB6zOUsPd0v5CXwqO8+0yCtGpg7XRrsb7IrArsPUFtR/IQChOy77jv1uTk8txsGnbkokSbOHz7lNV/iO8V6Ay+Bv5CzEyRGgIqQEGHan2dcNhy4935yqkCrDDCUzOU4xt2emdPtn/vqIY9lj1rjEpuRmXIpHcGb1bdx+mBZJGWaFefzVP61xF9iX/T7fKf7tV+Qi5rClsLnuj9mX22yED6o8/Q1NqK0tTmEdgpowBy65o/nqeQEu16APnPf5Ij7AImezjdWmGa+bSYMgKZ1kesif4nJhtswhzHceb9PwBmXX0FscKiBAGzKE9B93eFwxtG7ek34kHtUN6N0UagcULGpNKBctLVLdfInzMBSJfKjvkeO1cA6M2chnsa36QD8Y0SW51rOLHO33jgjlTgGgE5ofRAMetWyAkFGuxZF5/dQxFuP0I2xhQW+R292frCDmBUm13MzXPHsaujTK0FhrCaqG+j7Y36boZvavJQXI9rqkNvSF23+CTWICIa8+b2WMDyxlkA7H2kmNRLTpbpL+C0f0GWxGWmRG5/4td5E7vxdbGK3jfbN/j3inpVjnW6D8r8rp/FU6Y3mfMqGWfhkFFYO/XgvEzSt4ehSdG9csXTg4l4BqfFl5KL1WZ69nO585kLJK9JJTCICjlKYQMNSesYxHdoRJfYFUZl/SF7Dttt+jJyGHzeZ2RR1uzpVoCqBL7Za+qCXvzA+07vfdsorizcUNjq1WWLf4a/1Zs62ATLZhc4yDr844lTlh0vRrdTGVmyzE5Mv7EIZVxzuXkjlqvwtiR1QEiyE3s2acYN1Th91Upmp2oGF607oqHRg7rd6pDAdfezPvMCsrOODezAzDzp7TbAEhi9P0sSPANmI79XGTEiFk8R8fLWwznqEOcVmPaQPM220VXQSyX6awnY067GELWKPwfw9JHZJslgWLwZ3H+9L/R2NsfQdCK0Rh2MLtg8MQzzurvYCMpZe+BgKB3I9QsONE2XN1XFVlwZUHezwsjvtCYdTr7Ran6rfpYituNsOxoVJ110Fth1TMQfxOKO6NXGTO8M23KlAluzdOxNJhYv93z8J6vLVfks2GsffYFg7FKWCnAenQnXpzAkD9MPi/tWdOFe9nBRTrO6vT0o78i11/MaqMupAt+xRXAt52RKFDIokC0ciGLYbjKGVKu2XxC7fEXscepehUcDzRF5S11oNfrWLIfzhgebe64dktbfslvArN+/XMi23ijGt2m0cSO+EtavjNl0FE02XPPhBRhcTPYhxKZiPqD14FBwNQXYZcSMc9w4VhIvXruxA/C1wKaB4X5g9xsJEDsAyAZE1SAoKzioOjisLlDDb5gOc/0OiRshzgGko3cuuZdA1gS34OU9e0dqPuN1wr2Q=="

/// `{"MerchantID":"2000132","InvoiceNo":"AB12345678","InvoiceDate":"2024-01-02","Reason":"註銷訂單"}`
let invalidCiphertext =
  "XeEOdHpTRvxKEqs/JD9RSd16s7VtpyWVCN6AV44pKTUBUbt3mZEoyD3XQjjBRhcwgIoBmposlBeqKqWsP9uJ8SHq3Ze/EtmP0RKAaGQrWIveqkGPSQ8/2wsv8DoeCZqmG/cM9iStPRGltlZqx93lgzP+B01rh5vnhXDyBSxPpzeVfemBC3sB+2HwKqkuNrTiE68ZjtmljYm+VjnC1EckFAj8LCZMMqguZ/fo+0NyFlY="

/// `{"MerchantID":"2000132","RelateNumber":"o1"}`
let lookUpInvoiceCiphertext =
  "XeEOdHpTRvxKEqs/JD9RSd16s7VtpyWVCN6AV44pKTV7XoPByaStato0iqOI39rIf2W46/7hrN2e1OGlJfloiLXjZSjiRWWHxx5p1MCgCHU="

@Suite struct InvoiceWireTests {
  // The bytes are this package's own.
  @Test func anIssuePayloadKeepsItsMemberOrderAndItsExactBytes() throws {
    let shaped = try shapedIssueInput().wireJSON(merchantID: "2000132")
    let wantShaped =
      #"{"MerchantID":"2000132","RelateNumber":"ord_~!*()'","ChannelPartner":"","CustomerID":"","ProductServiceID":"","CustomerIdentifier":"12345678","CustomerName":"手機殼專賣 A&B <Co> \"q\"\n"#
      + "\u{2028}"
      + #"","CustomerAddr":" ","CustomerPhone":"","CustomerEmail":"user+tag@example.com","ClearanceMark":"","Print":"1","Donation":"0","LoveCode":"","CarrierType":"1","CarrierNum":"","CarrierNum2":"","TaxType":"1","ZeroTaxRateReason":"","SpecialTaxType":0,"SalesAmount":80,"InvoiceRemark":"","Items":[{"ItemSeq":1,"ItemName":"手機殼","ItemCount":1.0,"ItemWord":"項","ItemPrice":100.0,"ItemTaxType":"1","ItemAmount":100.0,"ItemRemark":""},{"ItemSeq":2,"ItemName":"折扣","ItemCount":1.0,"ItemWord":"項","ItemPrice":-20.0,"ItemTaxType":"1","ItemAmount":-20.0,"ItemRemark":""}],"InvType":"07","vat":"1"}"#
    #expect(text(shaped) == wantShaped)

    #expect(
      try stageInvoiceKeys().encryptData(json: wantShaped)
        == shapedIssueCiphertext)

    #expect(
      text(try blankIssueInput { $0.relateNumber = "" }.wireJSON(merchantID: ""))
        == #"{"MerchantID":"","RelateNumber":"","ChannelPartner":"","CustomerID":"","ProductServiceID":"","CustomerIdentifier":"","CustomerName":"","CustomerAddr":"","CustomerPhone":"","CustomerEmail":"","ClearanceMark":"","Print":"","Donation":"","LoveCode":"","CarrierType":"","CarrierNum":"","CarrierNum2":"","TaxType":"","ZeroTaxRateReason":"","SpecialTaxType":0,"SalesAmount":0,"InvoiceRemark":"","Items":[],"InvType":"","vat":""}"#
    )
    #expect(
      text(
        try blankIssueInput { $0.tax = .other(blankTaxMembers(taxAmount: 0)) }.wireJSON(
          merchantID: ""))
        == #"{"MerchantID":"","RelateNumber":"o1","ChannelPartner":"","CustomerID":"","ProductServiceID":"","CustomerIdentifier":"","CustomerName":"","CustomerAddr":"","CustomerPhone":"","CustomerEmail":"","ClearanceMark":"","Print":"","Donation":"","LoveCode":"","CarrierType":"","CarrierNum":"","CarrierNum2":"","TaxType":"","ZeroTaxRateReason":"","SpecialTaxType":0,"SalesAmount":0,"TaxAmount":0,"InvoiceRemark":"","Items":[],"InvType":"","vat":""}"#
    )
  }

  // The bytes are this package's own.
  @Test func anInvalidPayloadAndAGetIssuePayloadKeepTheirExactBytes() throws {
    #expect(
      text(
        try voidInvoiceWireJSON(merchantID: "2000132", invoice: numberAndDay(), reason: "註銷訂單"))
        == #"{"MerchantID":"2000132","InvoiceNo":"AB12345678","InvoiceDate":"2024-01-02","Reason":"註銷訂單"}"#
    )
    #expect(
      text(try lookUpInvoiceWireJSON(merchantID: "2000132", query: .relateNumber("o1")))
        == #"{"MerchantID":"2000132","RelateNumber":"o1"}"#)
    #expect(
      text(
        try lookUpInvoiceWireJSON(
          merchantID: "2000132", query: .invoice(numberAndDay())))
        == #"{"MerchantID":"2000132","InvoiceNo":"AB12345678","InvoiceDate":"2024-01-02"}"#)
  }

  // ecpay-rs tests/float_wire.rs: integral_values_carry_the_trailing_zero,
  // fractional_values_use_the_shortest_round_trip_digits.
  @Test func anItemsNumberOf7DecimalsOrFewerIsWrittenAsItIsWithAFractionAndNoExponent() throws {
    let vectors: [(Double, String)] = [
      (1.0, "1.0"), (0.0, "0.0"), (-0.0, "-0.0"), (100.0, "100.0"), (1e6, "1000000.0"),
      (0.5, "0.5"), (0.1, "0.1"), (100.25, "100.25"), (12345678.9, "12345678.9"), (-2.5, "-2.5"),
      (123456.789, "123456.789"), (652_171_443_578_374.2, "652171443578374.2"),
      (1e15, "1000000000000000.0"), (1e-5, "0.00001"), (-20, "-20.0"), (0.000_012_5, "0.0000125"),
    ]
    for (value, want) in vectors {
      #expect(try ecpayWireFloat(value) == want, "\(value)")
    }
  }

  // ECPay's document of Issue (https://developers.ecpay.com.tw/7896/, read 2026-12-26) takes 7 decimals (小數7位) of an
  // ItemCount, an ItemPrice and an ItemAmount: each text is the number's own digits rounded to 7 decimals by hand, half away
  // from zero.
  @Test func anItemsNumberOfMoreThan7DecimalsIsRoundedToThe7ThatECPayTakes() throws {
    let vectors: [(Double, String)] = [
      (1.1 * 3, "3.3"),  // 3.3000000000000003
      (59.970000000000006, "59.97"), (-8894.285714285714, "-8894.2857143"),
      (0.000012345, "0.0000123"), (0.99999999, "1.0"), (-0.99999999, "-1.0"),
      (9.99999995, "10.0"), (1.29999996, "1.3"), (0.000099999999, "0.0001"),
      (0.1 + 0.2, "0.3"),  // 0.30000000000000004
      (2.0 / 3, "0.6666667"),  // 0.6666666666666666
      (12345678.12345678, "12345678.1234568"),
      // the half is that of the digits: as a Double, 1.00000005 is a little less than its digits say, and 1.00000015 too
      (1.00000005, "1.0000001"), (-1.00000005, "-1.0000001"), (1.00000015, "1.0000002"),
      (1.00000004, "1.0"), (100.00000001, "100.0"),
    ]
    for (value, want) in vectors {
      #expect(try ecpayWireFloat(value) == want, "\(value)")
    }
  }

  // The example in the documentation of `EcpayIssueInvoiceInput.salesAmount`.
  @Test func amountsThatAddUpAsDoublesMayAddUpToLessAsTheyAreSent() throws {
    let amount = 2.5 / 3
    #expect(amount + amount + amount == 2.5)
    // three times that is 2.4999999
    #expect(try ecpayWireFloat(amount) == "0.8333333")
  }

  @Test func anItemsNumberThatIsTooSmallTooLargeOrNotFiniteIsRefusedByWhatWasGiven() {
    // 0.000009999 would be 0.00001 once rounded, which is taken
    for value in [
      0.000009999, -0.000009999, 1e-6, 1e-7, Double.leastNonzeroMagnitude, 1e16, 1e21, 1.5e21,
      1e300,
    ] {
      #expect(throws: FloatFormatError.outOfFixedRange, "\(value)") {
        try ecpayWireFloat(value)
      }
    }
    for value in [Double.nan, .infinity, -.infinity] {
      #expect(throws: FloatFormatError.nonFinite) {
        try ecpayWireFloat(value)
      }
    }
  }

  // ecpay-rs tests/float_wire.rs: item_serializes_with_serde_json_floats.
  @Test func anItemIsWrittenWithItsNumbersAsWireFloats() throws {
    #expect(
      text(
        try EcpayInvoiceItem(
          itemSeq: 1, itemName: "x", itemCount: 1, itemWord: "個", itemPrice: 100,
          itemTaxType: .dutiable, itemAmount: 100
        ).jsonValue(position: 1))
        == #"{"ItemSeq":1,"ItemName":"x","ItemCount":1.0,"ItemWord":"個","ItemPrice":100.0,"ItemTaxType":"1","ItemAmount":100.0,"ItemRemark":""}"#
    )
    #expect(
      text(
        try blankItem {
          $0.itemCount = 2.5
          $0.itemPrice = 0.1
        }.jsonValue(position: 1))
        == #"{"ItemSeq":0,"ItemName":"","ItemCount":2.5,"ItemWord":"","ItemPrice":0.1,"ItemTaxType":"","ItemAmount":0.0,"ItemRemark":""}"#
    )
    #expect(
      throws: EcpayError.validation(
        call: .issue, "the ItemPrice of item 1 is nan: give a finite number")
    ) {
      try blankItem { $0.itemPrice = .nan }.jsonValue(position: 1)
    }
  }

  // ecpay-rs tests/wire_enum.rs: as_str_tables_are_pinned, the invoice values this package names.
  @Test func theNamedFlagsAreECPaysValues() {
    #expect(EcpayTaxType.dutiable.rawValue == "1")
    #expect(EcpayTaxType.zeroRate.rawValue == "2")
    #expect(EcpayTaxType.free.rawValue == "3")
    #expect(EcpayTaxType.specialDutiable.rawValue == "4")
    #expect(EcpayTaxType.mixed.rawValue == "9")
    #expect(EcpayDonation.no.rawValue == "0")
    #expect(EcpayDonation.yes.rawValue == "1")
    #expect(EcpayPrintMark.no.rawValue == "0")
    #expect(EcpayPrintMark.yes.rawValue == "1")
    #expect(EcpayCarrierType.ecpay.rawValue == "1")
    #expect(EcpayCarrierType.citizenCertificate.rawValue == "2")
    #expect(EcpayCarrierType.mobileBarcode.rawValue == "3")
    #expect(EcpayCarrierType.easyCard.rawValue == "4")
    #expect(EcpayCarrierType.iPass.rawValue == "5")
    #expect(EcpayClearanceMark.notViaCustoms.rawValue == "1")
    #expect(EcpayClearanceMark.viaCustoms.rawValue == "2")
    #expect(EcpayInvType.general.rawValue == "07")
    #expect(EcpayInvType.special.rawValue == "08")
    #expect(EcpayVat.taxExcluded.rawValue == "0")
    #expect(EcpayVat.taxIncluded.rawValue == "1")
    #expect(EcpayItemTaxType.dutiable.rawValue == "1")
    #expect(EcpayItemTaxType.zeroRate.rawValue == "2")
    #expect(EcpayItemTaxType.free.rawValue == "3")
    #expect(EcpayItemTaxType.unset.rawValue.isEmpty)
    #expect(EcpayCarrierType.unset.rawValue.isEmpty)
    #expect(EcpayVat.unset.rawValue.isEmpty)
    #expect(EcpayClearanceMark.unset.rawValue.isEmpty)
    #expect(EcpayTaxType(rawValue: "9") == .mixed)
  }

  @Test func aFlagIsWrittenIntoThePayloadAsItIsEvenWhenECPayDoesNotDocumentIt() throws {
    let input = blankIssueInput {
      $0.recipient = .other(
        EcpayRecipientMembers(
          print: EcpayPrintMark(rawValue: "x\"1"), donation: EcpayDonation(rawValue: "2"),
          carrierType: EcpayCarrierType(rawValue: "9")))
      $0.tax = .other(
        EcpayTaxMembers(
          taxType: .zeroRate, clearanceMark: .viaCustoms, invType: EcpayInvType(rawValue: "0 8")))
      $0.items = [blankItem { $0.itemTaxType = EcpayItemTaxType(rawValue: "7") }]
      $0.vat = .taxExcluded
    }
    let json = text(try input.wireJSON(merchantID: "2000132"))
    for member in [
      #""ClearanceMark":"2""#, #""Print":"x\"1""#, #""Donation":"2""#, #""CarrierType":"9""#,
      #""TaxType":"2""#, #""ItemTaxType":"7""#, #""InvType":"0 8""#, #""vat":"0""#,
    ] {
      #expect(json.contains(member), "\(member) in \(json)")
    }
  }

  @Test func aJSONStringEscapesOnlyWhatJSONRequires() {
    #expect(
      text(.string("a\"b\\c/\u{08}\u{0C}\n\r\t\u{01}\u{1F}<>&\u{7F}\u{2028}é測"))
        == "\"a\\\"b\\\\c/\\b\\f\\n\\r\\t\\u0001\\u001f<>&\u{7F}\u{2028}é測\"")
    #expect(
      text(.array([.null, .bool(true), .bool(false), .int(-5), .array([])]))
        == "[null,true,false,-5,[]]")
    #expect(text(.object([])) == "{}")
  }
}
