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
    // the fake's reply has its names in the order of their bytes, as formEncoded writes them
    let reply = signedFormReply(fields)
    let inReplyOrder = fields.sorted { $0.name.utf8.lexicographicallyPrecedes($1.name.utf8) }
    try await withFakeECPay(answering: FakeAnswer(body: reply)) { fake in
      let client = try paymentClient(fake.origin)
      let out = try await client.queryTradeInfo(merchantTradeNo: "order_abc", now: fixedNow)
      #expect(
        out
          == QueryTradeInfoOutput(
            merchantID: stageMerchantID, merchantTradeNo: "order_abc", storeID: "s", tradeNo: "TN1",
            tradeAmt: "300", paymentDate: "2024/01/02 03:04:05", paymentType: "Credit_CreditCard",
            handlingCharge: "5", paymentTypeChargeFee: "6", tradeDate: "2024/01/02 03:00:00",
            tradeStatus: "1", customField1: " x ", customField2: "b", customField3: "c",
            customField4: "測", fields: inReplyOrder))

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

      await #expect(throws: EcpayError.validation("MerchantTradeNo content is required.")) {
        try await client.queryTradeInfo(merchantTradeNo: "", now: fixedNow)
      }
      await #expect(throws: EcpayError.validation("MerchantTradeNo max langth is 20.")) {
        try await client.queryTradeInfo(
          merchantTradeNo: String(repeating: "測", count: 21), now: fixedNow)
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

  // ecpay-rs tests/payment_apis.rs: query_trade_info_verifies_the_response_mac,
  // order_search_rejects_a_tampered_response_mac, order_search_ignores_a_response_chosen_encrypt_type.
  @Test func queryTradeInfoRefusesAReplyECPayDidNotSign() async throws {
    let unsigned: [(name: String, value: String)] = [
      (name: "MerchantID", value: "2000132"), (name: "TradeStatus", value: "1"),
    ]
    let sha = checkMacValueFor(params: unsigned, hashKey: stagePaymentKey, hashIV: stagePaymentIV)
    let md5 = checkMacValueFor(
      params: unsigned, hashKey: stagePaymentKey, hashIV: stagePaymentIV, encryptType: .md5)
    let refused = [
      "MerchantID=2000132&TradeStatus=1&CheckMacValue=DEADBEEF",
      "MerchantID=2000132&TradeStatus=1",
      "MerchantID=2000132&TradeStatus=1&CheckMacValue=",
      "MerchantID=2000132&TradeStatus=1&CheckMacValue=\(md5)",
      "MerchantID=2000132&TradeStatus=0&CheckMacValue=\(sha)",
      "MerchantID=2000132&TradeStatus=1&CheckMacValue=\(sha)&TradeAmt=1",
      "",
    ]
    for body in refused {
      try await withFakeECPay(answering: FakeAnswer(body: body)) { fake in
        let client = try paymentClient(fake.origin)
        await #expect(throws: EcpayError.checkMacValueMismatch, "\(body)") {
          try await client.queryTradeInfo(merchantTradeNo: "order_abc", now: fixedNow)
        }
      }
    }
    #expect(EcpayError.checkMacValueMismatch.description == "ecpay: CheckMacValue is error!")
    let accepted = "MerchantID=2000132&TradeStatus=1&CheckMacValue=\(sha)"
    try await withFakeECPay(answering: FakeAnswer(body: accepted)) { fake in
      let out = try await paymentClient(fake.origin).queryTradeInfo(
        merchantTradeNo: "order_abc", now: fixedNow)
      #expect(out.tradeStatus == "1")
    }
  }

  // ecpay-rs tests/payment_apis.rs: order_search_accepts_a_lowercase_response_mac,
  // query_payment_info_accepts_a_response_with_blank_merchant_id.
  @Test func queryTradeInfoAcceptsALowercaseCheckMacValueAndAnUnknownTradesEmptyMerchant()
    async throws
  {
    let fields: [(name: String, value: String)] = [
      (name: "MerchantID", value: ""), (name: "TradeStatus", value: "10200047"),
    ]
    let mac = checkMacValueFor(params: fields, hashKey: stagePaymentKey, hashIV: stagePaymentIV)
      .lowercased()
    let reply = formEncoded(fields + [(name: "CheckMacValue", value: mac)])
    try await withFakeECPay(answering: FakeAnswer(body: reply)) { fake in
      let out = try await paymentClient(fake.origin).queryTradeInfo(
        merchantTradeNo: "missing_ord", now: fixedNow)
      #expect(out.merchantID == "")
      #expect(out.tradeStatus == "10200047")
    }
  }

  // ecpay-rs tests/conformance.rs: test_api_non_2xx_errors.
  @Test func queryTradeInfoThrowsAStatusOutside2xxWithItsBody() async throws {
    try await withFakeECPay(answering: FakeAnswer(status: 500, body: "boom")) { fake in
      let client = try paymentClient(fake.origin)
      await #expect(throws: EcpayError.httpStatus(service: .payment, status: 500, body: "boom")) {
        try await client.queryTradeInfo(merchantTradeNo: "order_x", now: fixedNow)
      }
    }
  }
}

@Suite struct QueryTradeInfoReplyTests {
  @Test(arguments: ["a field's name", "MerchantTradeNo"])
  func aSignedReplyWithATextOf1MiBIsReadWithoutComparingItAsAString(longText: String) async throws {
    let isName = longText == "a field's name"
    let client = try paymentClient("https://ecpay.invalid")
    let text = slowestTextAsAString
    let ended = await resultWithin(.seconds(10)) {
      let field = isName ? (name: text, value: "1") : (name: "MerchantTradeNo", value: text)
      let mac = checkMacValueFor(
        params: [field], hashKey: stagePaymentKey, hashIV: stagePaymentIV)
      let body = Data("\(field.name)=\(field.value)&CheckMacValue=\(mac)".utf8)
      return Result { () throws(EcpayError) in
        try client.readTradeInfo(body, askedFor: "order_abc")
      }
    }
    let read = try #require(
      ended,
      """
      readTradeInfo had not ended after 10 s on a signed reply in which \(longText) is 1 MiB of combining marks, which \
      takes it well under a second. Its time grows with the square of the length of that text: look on its way for a \
      text that == or != takes as a String, and compare it with sameBytes.
      """)
    switch read {
    case .success(let output):
      #expect(isName)
      #expect(output.fields.map(\.name.utf8.count) == [text.utf8.count])
    case .failure(.replyForAnotherTrade(let asked, let answered)):
      #expect(!isName)
      #expect(asked == "order_abc")
      #expect(answered.utf8.count == text.utf8.count)
    case .failure(let error): throw error
    }
  }

  @Test func aSignedReplyThatSpellsTheAccentOfItsTradeAnotherWayIsAboutAnotherTrade() throws {
    let client = try paymentClient("https://ecpay.invalid")
    let body = Data(signedFormReply([(name: "MerchantTradeNo", value: "\u{E9}")]).utf8)
    #expect(try client.readTradeInfo(body, askedFor: "\u{E9}").fields.count == 1)
    #expect(throws: EcpayError.replyForAnotherTrade(asked: "e\u{301}", answered: "\u{E9}")) {
      try client.readTradeInfo(body, askedFor: "e\u{301}")
    }
  }

  /// What `queryTradeInfo` for `order_abc` makes of `body`.
  private func answered(_ body: String) async throws -> QueryTradeInfoOutput {
    try await withFakeECPay(answering: FakeAnswer(body: body)) { fake in
      try await paymentClient(fake.origin).queryTradeInfo(
        merchantTradeNo: "order_abc", now: fixedNow)
    }
  }

  /// A reply with its fields in the order given, each value escaped as ECPay escapes it.
  private func body(_ fields: [(name: String, value: String)], mac: String) -> String {
    (fields + [(name: "CheckMacValue", value: mac)])
      .map { "\($0.name)=\(dotNetURLEncode($0.value))" }.joined(separator: "&")
  }

  // ecpay-rs tests/payment_apis.rs: order_search_ignores_a_response_chosen_encrypt_type.
  @Test func aReplyThatNamesMD5ForItselfIsStillVerifiedWithSHA256() async throws {
    let fields: [(name: String, value: String)] = [
      (name: "MerchantID", value: stageMerchantID), (name: "TradeStatus", value: "1"),
      (name: "EncryptType", value: "0"),
    ]
    let md5 = checkMacValueFor(
      params: fields, hashKey: stagePaymentKey, hashIV: stagePaymentIV, encryptType: .md5)
    #expect(md5.count == 32)
    await #expect(throws: EcpayError.checkMacValueMismatch) {
      try await answered(body(fields, mac: md5))
    }
    let sha = checkMacValueFor(params: fields, hashKey: stagePaymentKey, hashIV: stagePaymentIV)
    let out = try await answered(body(fields, mac: sha))
    #expect(out.tradeStatus == "1")
    #expect(out.field("EncryptType") == "0")
  }

  @Test func aCheckMacValueWithOneDigitChangedIsRefused() async throws {
    let fields: [(name: String, value: String)] = [
      (name: "MerchantID", value: stageMerchantID), (name: "TradeStatus", value: "1"),
    ]
    let mac = checkMacValueFor(params: fields, hashKey: stagePaymentKey, hashIV: stagePaymentIV)
    #expect(try await answered(body(fields, mac: mac)).tradeStatus == "1")
    for position in [0, 31, 63] {
      var digits = Array(mac)
      digits[position] = digits[position] == "0" ? "1" : "0"
      await #expect(throws: EcpayError.checkMacValueMismatch, "digit \(position)") {
        try await answered(body(fields, mac: String(digits)))
      }
    }
    for length in [mac + "0", String(mac.dropLast())] {
      await #expect(throws: EcpayError.checkMacValueMismatch) {
        try await answered(body(fields, mac: length))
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

  @Test func aVerifiedReplyAboutAnotherTradeIsRefusedAndOneThatNamesNoTradeIsReturned() async throws
  {
    func signed(tradeNo: String) -> String {
      signedFormReply([
        (name: "MerchantID", value: stageMerchantID), (name: "MerchantTradeNo", value: tradeNo),
        (name: "TradeStatus", value: "1"),
      ])
    }
    let want = EcpayError.replyForAnotherTrade(asked: "order_abc", answered: "order_abd")
    await #expect(throws: want) {
      try await answered(signed(tradeNo: "order_abd"))
    }
    #expect(
      want.description
        == #"ecpay: asked about MerchantTradeNo "order_abc", the signed reply is about "order_abd""#
    )
    #expect(!want.isConnectivityFailure)
    await #expect(
      throws: EcpayError.replyForAnotherTrade(asked: "order_abc", answered: "ORDER_ABC")
    ) {
      try await answered(signed(tradeNo: "ORDER_ABC"))
    }
    #expect(try await answered(signed(tradeNo: "order_abc")).merchantTradeNo == "order_abc")
    #expect(try await answered(signed(tradeNo: "")).merchantTradeNo.isEmpty)
  }

  @Test func everyFieldOfAVerifiedReplyIsReturnedInTheOrderECPaySentIt() async throws {
    let fields: [(name: String, value: String)] = [
      (name: "TradeStatus", value: "1"), (name: "SimulatePaid", value: "1"),
      (name: "MerchantID", value: stageMerchantID), (name: "card4no", value: "2222"),
      (name: "ATMAccBank", value: "測 試"), (name: "CustomField1", value: "a~b"),
    ]
    let mac = checkMacValueFor(params: fields, hashKey: stagePaymentKey, hashIV: stagePaymentIV)
    let out = try await answered(body(fields, mac: mac))
    #expect(out.fields.map(\.name) == fields.map(\.name))
    #expect(out.fields.map(\.value) == fields.map(\.value))
    #expect(out.field("SimulatePaid") == "1")
    #expect(out.field("ATMAccBank") == "測 試")
    #expect(out.field("CheckMacValue") == nil)
    #expect(out.field("simulatepaid") == nil)
    #expect(out.tradeStatus == "1")
    #expect(out.customField1 == "a~b")
    var other = out
    try #require(other.fields.count == fields.count)
    other.fields[1].value = "0"
    #expect(other != out)
    #expect(
      out
        == QueryTradeInfoOutput(
          merchantID: stageMerchantID, tradeStatus: "1", customField1: "a~b", fields: fields))
  }

  @Test func queryTradeInfoNamesThePlatformOnlyWhenTheClientHasOne() async throws {
    let reply = signedFormReply([(name: "TradeStatus", value: "1")])
    try await withFakeECPay(answering: FakeAnswer(body: reply)) { fake in
      let client = try paymentClient(fake.origin)
      #expect(client.platformID.isEmpty)
      let throughPlatform = client.withPlatformID("3002607")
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
