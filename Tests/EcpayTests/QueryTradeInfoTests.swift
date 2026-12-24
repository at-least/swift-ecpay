import Foundation
import Testing

@testable import Ecpay

@Suite struct QueryTradeInfoTests {
  // ecpay-rs tests/conformance.rs: test_query_trade_info_request_params; tests/payment_apis.rs:
  // query_trade_info_verifies_the_response_mac, server_side_apis_validate_before_sending.
  @Test func queryTradeInfoSendsTheSignedFormAndReturnsEachFieldOfTheVerifiedReply() async throws {
    let fields: [(name: String, value: String)] = [
      (name: "MerchantID", value: stageMerchantID), (name: "MerchantTradeNo", value: "order_abc"),
      (name: "StoreID", value: "s"), (name: "TradeNo", value: "TN1"),
      (name: "TradeAmt", value: "300"), (name: "PaymentDate", value: "2024/01/02 03:04:05"),
      (name: "PaymentType", value: "Credit_CreditCard"), (name: "HandlingCharge", value: "5"),
      (name: "PaymentTypeChargeFee", value: "6"), (name: "TradeDate", value: "2024/01/02 03:00:00"),
      (name: "TradeStatus", value: "1"), (name: "CustomField1", value: " x "),
      (name: "CustomField2", value: "b"), (name: "CustomField3", value: "c"),
      (name: "CustomField4", value: "測"),
    ]
    let reply = signedTradeInfoReply(fields)
    try await withFakeECPay(answering: FakeAnswer(body: reply)) { fake in
      let client = try paymentClient(fake.origin)
      let out = try await client.queryTradeInfo(merchantTradeNo: "order_abc", now: fixedNow)
      #expect(
        out == EcpayQueryTradeInfoOutput(merchantTradeNo: "order_abc", fields: fields))
      #expect(out.merchantID == stageMerchantID)
      #expect(out.storeID == "s")
      #expect(out.tradeNo == "TN1")
      #expect(out.tradeAmt == "300")
      #expect(out.paymentDate == "2024/01/02 03:04:05")
      #expect(out.paymentType == "Credit_CreditCard")
      #expect(out.handlingCharge == "5")
      #expect(out.paymentTypeChargeFee == "6")
      #expect(out.tradeDate == "2024/01/02 03:00:00")
      #expect(out.tradeStatus == "1")
      #expect(out.customField1 == " x ")
      #expect(out.customField2 == "b")
      #expect(out.customField3 == "c")
      #expect(out.customField4 == "測")

      let request = try #require(fake.received.first)
      #expect(fake.received.count == 1)
      #expect(request.method == "POST")
      #expect(request.path == "/QueryTradeInfo/V5")
      #expect(request.header("content-type") == "application/x-www-form-urlencoded")
      #expect(request.header("connection") == "close")
      // The CheckMacValue is Python's hashlib.sha256 over the preimage ECPay documents, under the stage payment
      // keys: computed outside this package, the same way that reproduces ECPay's published values.
      #expect(
        request.text
          == "CheckMacValue=62C2598465022A55F7B6D6EC0FD5274906DC2488E94F59347782FC4646460539&MerchantID=2000132&MerchantTradeNo=order_abc&TimeStamp=1788753600"
      )

      await #expect(
        throws: EcpayError.validation(
          call: .queryTradeInfo,
          "the MerchantTradeNo is empty: give the one the trade was made with")
      ) {
        try await client.queryTradeInfo(merchantTradeNo: "", now: fixedNow)
      }
      await #expect(
        throws: EcpayError.validation(
          call: .queryTradeInfo,
          "the MerchantTradeNo is 21 characters long, and ECPay takes 20 at most: give the one the trade was made with"
        )
      ) {
        try await client.queryTradeInfo(
          merchantTradeNo: String(repeating: "測", count: 21), now: fixedNow)
      }
      // sent, the signature of each would be one that ECPay never gave: of a callback that says the trade A1 is paid
      for tradeNo in ["A1&RtnCode=1", "A1&", "A1=1"] {
        await #expect(
          throws: EcpayError.validation(
            call: .queryTradeInfo,
            "the MerchantTradeNo is \"\(tradeNo)\", and ECPay takes no & and no = in one: give the one the trade was made with"
          )
        ) {
          try await client.queryTradeInfo(merchantTradeNo: tradeNo, now: fixedNow)
        }
      }
      #expect(fake.received.count == 1)
      // twenty characters are sent; the fake's reply is about another trade
      let twenty = String(repeating: "測", count: 20)
      await #expect(
        throws: EcpayError.replyForAnotherTrade(asked: twenty, answered: "order_abc")
      ) {
        try await client.queryTradeInfo(merchantTradeNo: twenty, now: fixedNow)
      }
      #expect(fake.received.count == 2)
    }
  }

  @Test func theTimeStampIsTheWholeSecondsBeforeNow() {
    #expect(unixSeconds(fixedNow) == fixedNowUnixSeconds)
    #expect(unixSeconds(Date(timeIntervalSince1970: 0)) == 0)
    #expect(unixSeconds(Date(timeIntervalSince1970: 1.5)) == 1)
    #expect(unixSeconds(Date(timeIntervalSince1970: -0.5)) == -1)
  }

  // ecpay-rs tests/conformance.rs: test_api_non_2xx_errors.
  @Test func queryTradeInfoThrowsAStatusOutside2xxWithItsBody() async throws {
    try await withFakeECPay(answering: FakeAnswer(status: 500, body: "boom")) { fake in
      let client = try paymentClient(fake.origin)
      await #expect(throws: EcpayError.httpStatus(call: .queryTradeInfo, status: 500, body: "boom"))
      {
        try await client.queryTradeInfo(merchantTradeNo: "order_x", now: fixedNow)
      }
    }
  }
}

@Suite struct QueryTradeInfoReplyTests {
  @Test(arguments: ["a field's name", "MerchantTradeNo"])
  func aSignedReplyWithATextOf1MiBIsReadWithoutComparingItAsAString(longText: String) async throws {
    let isName = longText == "a field's name"
    let keys = try stagePaymentKeys()
    let text = slowestTextAsAString
    let ended = await resultWithin(.seconds(10)) {
      let fields: [(name: String, value: String)] =
        isName
        ? [(name: "MerchantTradeNo", value: "order_abc"), (name: text, value: "1")]
        : [(name: "MerchantTradeNo", value: text)]
      let mac = checkMacValueFor(
        params: fields, hashKey: stagePaymentKey, hashIV: stagePaymentIV)
      let body =
        fields.map { "\($0.name)=\($0.value)" }.joined(separator: "&") + "&CheckMacValue=\(mac)"
      return Result { () throws(EcpayError) in
        try tradeInfo(ofReply: body, askedFor: "order_abc", merchantID: stageMerchantID, keys: keys)
      }
    }
    let read = try #require(
      ended,
      """
      tradeInfo had not ended after 10 s on a signed reply in which \(longText) is 1 MiB of combining marks, which \
      takes it well under a second. Its time grows with the square of the length of that text: look on its way for a \
      text that == or != takes as a String, and compare it with sameBytes.
      """)
    switch read {
    case .success(let output):
      #expect(isName)
      #expect(
        output.fields.map(\.name.utf8.count) == ["MerchantTradeNo".utf8.count, text.utf8.count])
    case .failure(.replyForAnotherTrade(let asked, let answered)):
      #expect(!isName)
      #expect(asked == "order_abc")
      #expect(answered?.utf8.count == text.utf8.count)
    case .failure(let error): throw error
    }
  }

  @Test func aSignedReplyThatSpellsTheAccentOfItsTradeAnotherWayIsAboutAnotherTrade() throws {
    let body = signedTradeInfoReply([(name: "MerchantTradeNo", value: "\u{E9}")])
    #expect(try answered(body, askedFor: "\u{E9}").fields.count == 1)
    #expect(throws: EcpayError.replyForAnotherTrade(asked: "e\u{301}", answered: "\u{E9}")) {
      try answered(body, askedFor: "e\u{301}")
    }
  }

  /// What the reply `body` says to one who asked about `tradeNo`.
  private func answered(
    _ body: String, askedFor tradeNo: String = "order_abc"
  ) throws -> EcpayQueryTradeInfoOutput {
    try tradeInfo(
      ofReply: body, askedFor: tradeNo, merchantID: stageMerchantID, keys: stagePaymentKeys())
  }

  /// What the reply `body`, signed by the published merchant 3002607, says about `tradeNo`.
  private func answeredBy3002607(
    _ body: String, askedFor tradeNo: String
  ) throws -> EcpayQueryTradeInfoOutput {
    try tradeInfo(
      ofReply: body, askedFor: tradeNo, merchantID: sampleMerchantID, keys: samplePaymentKeys())
  }

  // Each reply is one that this package's own stage test was given by ECPay's stage on 2026-12-24, about a trade nobody
  // has paid. The checkout form of the first had the ItemName "A%41 B+C 50% x1 B&C=2 玫瑰".
  @Test(arguments: [
    (
      "SP17980829244001002", "A%41 B+C 50% x1 B C 2 玫瑰",
      "CustomField1=&CustomField2=&CustomField3=&CustomField4=&HandlingCharge=0&ItemName=A%41 B+C 50% x1 B C 2 玫瑰&MerchantID=3002607&MerchantTradeNo=SP17980829244001002&PaymentDate=&PaymentType=&PaymentTypeChargeFee=0&StoreID=&TradeAmt=100&TradeDate=2026/12/24 11:28:44&TradeNo=2612241128444792&TradeStatus=0&CheckMacValue=943C6D2CAE6349CB9CD45EDADE5E94D6568E5A26EDAFEBC84CF3A8055783D4B9"
    ),
    (
      "SP17980829261691003", "A%2BB 玫瑰",
      "CustomField1=&CustomField2=&CustomField3=&CustomField4=&HandlingCharge=0&ItemName=A%2BB 玫瑰&MerchantID=3002607&MerchantTradeNo=SP17980829261691003&PaymentDate=&PaymentType=&PaymentTypeChargeFee=0&StoreID=&TradeAmt=100&TradeDate=2026/12/24 11:28:46&TradeNo=2612241128464793&TradeStatus=0&CheckMacValue=B50EBCE1AACD176FC30AC3DF860D0C6B403FD880884084B76192E4442D658489"
    ),
    (
      "SP17980829280201004", "Phone case",
      "CustomField1=&CustomField2=&CustomField3=&CustomField4=&HandlingCharge=0&ItemName=Phone case&MerchantID=3002607&MerchantTradeNo=SP17980829280201004&PaymentDate=&PaymentType=&PaymentTypeChargeFee=0&StoreID=&TradeAmt=100&TradeDate=2026/12/24 11:28:48&TradeNo=2612241128484794&TradeStatus=0&CheckMacValue=B18D18B981EE7C86C5072F35E7B71B94E5A847129803BB7DC53FD431577D7E2C"
    ),
  ])
  func aReplyRecordedFromStageVerifiesAndGivesItsItemNameAsItCame(
    _ tradeNo: String, _ itemName: String, _ reply: String
  ) throws {
    let out = try answeredBy3002607(reply, askedFor: tradeNo)
    #expect(out.field("ItemName") == itemName)
    #expect(out.merchantTradeNo == tradeNo)
    #expect(out.tradeStatus == "0")
    #expect(out.tradeAmt == "100")
    #expect(out.fields.count == 16)
  }

  // ECPay's stage gives a paid trade's reply in this form: the same fields in this order, and nothing escaped. The values
  // are made up, and the CheckMacValue is Python's hashlib.sha256 over the documented preimage, under 3002607's payment
  // keys.
  @Test func aPaidTradeWhoseItemNameHasAPlusAndAPercentIsReadAsPaid() async throws {
    let reply =
      "CustomField1=&CustomField2=&CustomField3=&CustomField4=&HandlingCharge=3&ItemName=A%41 B+C 50% x1#玫瑰&MerchantID=3002607&MerchantTradeNo=paid0001&PaymentDate=2024/01/02 03:04:05&PaymentType=Credit_CreditCard&PaymentTypeChargeFee=4&StoreID=&TradeAmt=100&TradeDate=2024/01/02 03:00:00&TradeNo=2401020300000001&TradeStatus=1&CheckMacValue=263E0151AF415B645CC4D08D8842DED3D36A6C0916AAA14AB2002E8B44DB8CCF"
    try await withFakeECPay(answering: FakeAnswer(body: reply)) { fake in
      let client = try paymentClient(
        fake.origin, merchantID: sampleMerchantID, keys: samplePaymentKeys())
      let out = try await client.queryTradeInfo(merchantTradeNo: "paid0001", now: fixedNow)
      #expect(out.tradeStatus == "1")
      #expect(out.paymentDate == "2024/01/02 03:04:05")
      #expect(out.field("ItemName") == "A%41 B+C 50% x1#玫瑰")
    }
  }

  // Recorded from ECPay's stage on 2026-12-24. The checkout form's CustomField1 was "a+b%41&c=d 測 %2B". The CheckMacValue
  // is that of the reply's text as it stands, the `&` inside CustomField1 too: Python's hashlib.sha256 gives it.
  @Test func aReplyWithAnAmpersandInACustomFieldIsRefusedAsItCannotBeToldFromTwoFields() {
    #expect(throws: EcpayError.replyNotSigned(merchantID: "3002607", hasCheckMacValue: true)) {
      try answeredBy3002607(
        "CustomField1=a bA&c=d 測 +&CustomField2=&CustomField3=&CustomField4=&HandlingCharge=0&ItemName=plain&MerchantID=3002607&MerchantTradeNo=SP17980829354881008&PaymentDate=&PaymentType=&PaymentTypeChargeFee=0&StoreID=&TradeAmt=100&TradeDate=2026/12/24 11:28:55&TradeNo=2612241128554798&TradeStatus=0&CheckMacValue=BA3F793ED8B53C7DD539BF3CECC3583FA86C56344B8C5097C4A94C999974AA4B",
        askedFor: "SP17980829354881008")
    }
  }

  // The CheckMacValue is Python's hashlib.sha256 over the text as ECPay signs it, under 3002607's payment keys, for a
  // CustomField1 of "x&CustomField1a=y".
  @Test func anAmpersandInACustomFieldWithAFieldInItsPlaceAfterItCutsTheCustomField() throws {
    let out = try answeredBy3002607(
      "CustomField1=x&CustomField1a=y&MerchantID=3002607&MerchantTradeNo=order0001&TradeStatus=1&CheckMacValue=72A8F57006C871FA62C1AE851C02628C9841846CD075096726578B812017DBF7",
      askedFor: "order0001")
    #expect(out.customField1 == "x")
    #expect(out.field("CustomField1a") == "y")
    #expect(out.tradeStatus == "1")
  }

  // The buyer's text is in CustomField1, and ECPay's own TradeStatus is the 0 after it. The CheckMacValue is that of the
  // reply's text as it stands, as ECPay signs it: Python's hashlib.sha256 over the documented preimage, under 3002607's
  // payment keys.
  @Test func aBuyersTextInACustomFieldCannotMakeATradePaid() {
    #expect(throws: EcpayError.replyNotSigned(merchantID: "3002607", hasCheckMacValue: true)) {
      try answeredBy3002607(
        "CustomField1=x&TradeStatus=1&MerchantID=3002607&MerchantTradeNo=order0001&TradeStatus=0&CheckMacValue=466DBCFEE2F2C6FFB9701C83934F5D74CA54D613ED870031E7DB14719328A872",
        askedFor: "order0001")
    }
  }

  @Test func anHTMLPageWithStatus200IsRefusedAsAReplyThatIsNotSigned() async throws {
    let page =
      "<!DOCTYPE html><html><head><title>ECPay</title></head><body><a href=\"/?a=1&TradeStatus=1\">系統維護中</a></body></html>"
    try await withFakeECPay(answering: FakeAnswer(body: page)) { fake in
      let client = try paymentClient(
        fake.origin, merchantID: sampleMerchantID, keys: samplePaymentKeys())
      await #expect(
        throws: EcpayError.replyNotSigned(merchantID: "3002607", hasCheckMacValue: false)
      ) {
        try await client.queryTradeInfo(merchantTradeNo: "order0001", now: fixedNow)
      }
      #expect(fake.received.count == 1)
    }
  }

  @Test func aReplyIsSplitAtEachAmpersandAndAtTheFirstEqualsAndNothingInItIsDecoded() {
    func fields(_ reply: String) -> [String] {
      queryTradeInfoReplyFields(reply).map { "\($0.name)|\($0.value)" }
    }
    #expect(fields("k&blank=&dup=1&dup=2") == ["k|", "blank|", "dup|2"])
    #expect(fields("a=1&&b=x=y&=v&%41=%41+%zz%") == ["a|1", "b|x=y", "|v", "%41|%41+%zz%"])
    #expect(fields("") == [])
    // U+00E9, and "e" with U+0301 after it: Swift compares the two as equal, and they are two names.
    #expect(
      fields("\u{E9}=1&e\u{301}=2&\u{E9}=3").map { Array($0.utf8) }
        == [Array("\u{E9}|3".utf8), Array("e\u{301}|2".utf8)])
  }

  @Test func aReplyOf200000FieldsIsReadWithoutLookingForEachNameAmongAllBeforeIt() async {
    let reply = (0..<200_000).map { "f\($0)=1" }.joined(separator: "&")
    let count = await resultWithin(.seconds(30)) { queryTradeInfoReplyFields(reply).count }
    #expect(
      count == 200_000,
      """
      nil: queryTradeInfoReplyFields had not ended after 30 s on 200,000 fields of different names, which take it about a \
      second. Its time grows with the square of the number of fields again: look for a loop over all fields inside a loop \
      over all fields (lastValueOfEachName). A number: fields were lost.
      """)
  }

  // ecpay-rs tests/payment_apis.rs: query_trade_info_verifies_the_response_mac,
  // order_search_rejects_a_tampered_response_mac, order_search_ignores_a_response_chosen_encrypt_type.
  @Test func aReplyECPayDidNotSignIsRefused() throws {
    let unsigned: [(name: String, value: String)] = [
      (name: "MerchantTradeNo", value: "order_abc"), (name: "TradeStatus", value: "1"),
    ]
    let sha = checkMacValueFor(params: unsigned, hashKey: stagePaymentKey, hashIV: stagePaymentIV)
    let md5 = checkMacValueFor(
      params: unsigned, hashKey: stagePaymentKey, hashIV: stagePaymentIV, encryptType: .md5)
    let refused: [(body: String, hasCheckMacValue: Bool)] = [
      ("MerchantTradeNo=order_abc&TradeStatus=1&CheckMacValue=DEADBEEF", true),
      ("MerchantTradeNo=order_abc&TradeStatus=1", false),
      ("MerchantTradeNo=order_abc&TradeStatus=1&CheckMacValue=", true),
      ("MerchantTradeNo=order_abc&TradeStatus=1&CheckMacValue=\(md5)", true),
      ("MerchantTradeNo=order_abc&TradeStatus=0&CheckMacValue=\(sha)", true),
      ("MerchantTradeNo=order_abc&TradeStatus=1&CheckMacValue=\(sha)&TradeAmt=1", true),
      ("", false),
    ]
    for (body, hasCheckMacValue) in refused {
      #expect(
        throws: EcpayError.replyNotSigned(
          merchantID: "2000132", hasCheckMacValue: hasCheckMacValue), "\(body)"
      ) { try answered(body) }
    }
    let accepted = "MerchantTradeNo=order_abc&TradeStatus=1&CheckMacValue=\(sha)"
    #expect(try answered(accepted).tradeStatus == "1")
  }

  // ecpay-rs tests/payment_apis.rs: order_search_accepts_a_lowercase_response_mac,
  // query_payment_info_accepts_a_response_with_blank_merchant_id.
  @Test func aLowercaseCheckMacValueAndAnUnknownTradesEmptyMerchantAreAccepted() throws {
    let fields: [(name: String, value: String)] = [
      (name: "MerchantID", value: ""), (name: "MerchantTradeNo", value: "order_abc"),
      (name: "TradeStatus", value: "10200047"),
    ]
    let mac = checkMacValueFor(params: fields, hashKey: stagePaymentKey, hashIV: stagePaymentIV)
      .lowercased()
    let out = try answered(tradeInfoReply(fields, mac: mac))
    #expect(out.merchantID == "")
    #expect(out.tradeStatus == "10200047")
  }

  // ecpay-rs tests/payment_apis.rs: order_search_ignores_a_response_chosen_encrypt_type.
  @Test func aReplyThatNamesMD5ForItselfIsStillVerifiedWithSHA256() throws {
    let fields: [(name: String, value: String)] = [
      (name: "MerchantTradeNo", value: "order_abc"), (name: "TradeStatus", value: "1"),
      (name: "EncryptType", value: "0"),
    ]
    let md5 = checkMacValueFor(
      params: fields, hashKey: stagePaymentKey, hashIV: stagePaymentIV, encryptType: .md5)
    #expect(md5.count == 32)
    #expect(throws: EcpayError.replyNotSigned(merchantID: "2000132", hasCheckMacValue: true)) {
      try answered(tradeInfoReply(fields, mac: md5))
    }
    let sha = checkMacValueFor(params: fields, hashKey: stagePaymentKey, hashIV: stagePaymentIV)
    let out = try answered(tradeInfoReply(fields, mac: sha))
    #expect(out.tradeStatus == "1")
    #expect(out.field("EncryptType") == "0")
  }

  @Test func aCheckMacValueWithOneDigitChangedIsRefused() throws {
    let fields: [(name: String, value: String)] = [
      (name: "MerchantTradeNo", value: "order_abc"), (name: "TradeStatus", value: "1"),
    ]
    let mac = checkMacValueFor(params: fields, hashKey: stagePaymentKey, hashIV: stagePaymentIV)
    #expect(try answered(tradeInfoReply(fields, mac: mac)).tradeStatus == "1")
    for position in [0, 31, 63] {
      var digits = Array(mac)
      digits[position] = digits[position] == "0" ? "1" : "0"
      #expect(
        throws: EcpayError.replyNotSigned(merchantID: "2000132", hasCheckMacValue: true),
        "digit \(position)"
      ) {
        try answered(tradeInfoReply(fields, mac: String(digits)))
      }
    }
    for length in [mac + "0", String(mac.dropLast())] {
      #expect(throws: EcpayError.replyNotSigned(merchantID: "2000132", hasCheckMacValue: true)) {
        try answered(tradeInfoReply(fields, mac: length))
      }
    }
  }

  @Test func bytesAreEqualOnlyWhenEveryOneIs() {
    #expect(constantTimeEqual([], []))
    #expect(constantTimeEqual([1, 2, 3], [1, 2, 3]))
    #expect(!constantTimeEqual([1, 2, 3], [9, 2, 3]))
    #expect(!constantTimeEqual([1, 2, 3], [1, 9, 3]))
    #expect(!constantTimeEqual([1, 2, 3], [1, 2, 9]))
    #expect(!constantTimeEqual([1, 2, 3], [1, 2]))
    #expect(!constantTimeEqual([1, 2], [1, 2, 3]))
    #expect(!constantTimeEqual([], [0]))
    #expect(!constantTimeEqual([0x80], [0x00]))
  }

  @Test func aVerifiedReplyAboutAnotherTradeIsRefusedAndSoIsOneThatNamesNone() throws {
    func signed(tradeNo: String) -> String {
      signedTradeInfoReply([
        (name: "MerchantID", value: stageMerchantID), (name: "MerchantTradeNo", value: tradeNo),
        (name: "TradeStatus", value: "1"),
      ])
    }
    let want = EcpayError.replyForAnotherTrade(asked: "order_abc", answered: "order_abd")
    #expect(throws: want) {
      try answered(signed(tradeNo: "order_abd"))
    }
    #expect(
      want.description
        == #"ecpay QueryTradeInfo: ECPay's signed reply is about MerchantTradeNo "order_abd", and "order_abc" was asked about: take nothing from it. The call changes nothing at ECPay, and may be made again"#
    )
    #expect(
      throws: EcpayError.replyForAnotherTrade(asked: "order_abc", answered: "ORDER_ABC")
    ) {
      try answered(signed(tradeNo: "ORDER_ABC"))
    }
    #expect(try answered(signed(tradeNo: "order_abc")).merchantTradeNo == "order_abc")
    #expect(throws: EcpayError.replyForAnotherTrade(asked: "order_abc", answered: "")) {
      try answered(signed(tradeNo: ""))
    }
    #expect(throws: EcpayError.replyForAnotherTrade(asked: "order_abc", answered: nil)) {
      try answered(signedTradeInfoReply([(name: "TradeStatus", value: "1")]))
    }
  }

  @Test func everyFieldOfAVerifiedReplyIsReturnedInTheOrderECPaySentIt() throws {
    let fields: [(name: String, value: String)] = [
      (name: "TradeStatus", value: "1"), (name: "ItemName", value: "手機殼"),
      (name: "MerchantTradeNo", value: "order_abc"), (name: "card4no", value: "2222"),
      (name: "ATMAccBank", value: "測 試"), (name: "CustomField1", value: "a~b"),
    ]
    let mac = checkMacValueFor(params: fields, hashKey: stagePaymentKey, hashIV: stagePaymentIV)
    let out = try answered(tradeInfoReply(fields, mac: mac))
    #expect(out.fields.map(\.name) == fields.map(\.name))
    #expect(out.fields.map(\.value) == fields.map(\.value))
    #expect(out.field("ItemName") == "手機殼")
    #expect(out.field("ATMAccBank") == "測 試")
    #expect(out.field("CheckMacValue") == nil)
    #expect(out.field("itemname") == nil)
    #expect(out.tradeStatus == "1")
    #expect(out.customField1 == "a~b")
    // a field that the reply does not have is nil both ways
    #expect(out.merchantID == nil)
    #expect(out.field("MerchantID") == nil)
    #expect(out == EcpayQueryTradeInfoOutput(merchantTradeNo: "order_abc", fields: fields))
  }

  @Test func queryTradeInfoNamesThePlatformOnlyWhenTheClientHasOne() async throws {
    let reply = signedTradeInfoReply([(name: "MerchantTradeNo", value: "order_abc")])
    try await withFakeECPay(answering: FakeAnswer(body: reply)) { fake in
      #expect(try paymentClient(fake.origin).platformID == nil)
      let throughPlatform = try paymentClient(fake.origin, platformID: "3002607")
      #expect(throughPlatform.platformID == "3002607")
      _ = try await throughPlatform.queryTradeInfo(merchantTradeNo: "order_abc", now: fixedNow)
      // Python's hashlib.sha256 over the documented preimage, under the stage payment keys.
      #expect(
        fake.received.last?.text
          == "CheckMacValue=E6D29A283CD51909684C2AFD2477CD8858D48AE126E84B4175CE67EAB32FDC65&MerchantID=2000132&MerchantTradeNo=order_abc&PlatformID=3002607&TimeStamp=1788753600"
      )
    }
  }
}
