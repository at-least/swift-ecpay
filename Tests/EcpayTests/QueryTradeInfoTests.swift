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
        out == EcpayQueryTradeInfoOutput(merchantTradeNo: "order_abc", fields: inReplyOrder))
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
    let body = signedFormReply([(name: "MerchantTradeNo", value: "\u{E9}")])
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

  /// A reply with its fields in the order given, each value escaped as ECPay escapes it.
  private func body(_ fields: [(name: String, value: String)], mac: String) -> String {
    (fields + [(name: "CheckMacValue", value: mac)])
      .map { "\($0.name)=\(dotNetURLEncode($0.value))" }.joined(separator: "&")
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
    let reply = formEncoded(fields + [(name: "CheckMacValue", value: mac)])
    let out = try answered(reply)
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
      try answered(body(fields, mac: md5))
    }
    let sha = checkMacValueFor(params: fields, hashKey: stagePaymentKey, hashIV: stagePaymentIV)
    let out = try answered(body(fields, mac: sha))
    #expect(out.tradeStatus == "1")
    #expect(out.field("EncryptType") == "0")
  }

  @Test func aCheckMacValueWithOneDigitChangedIsRefused() throws {
    let fields: [(name: String, value: String)] = [
      (name: "MerchantTradeNo", value: "order_abc"), (name: "TradeStatus", value: "1"),
    ]
    let mac = checkMacValueFor(params: fields, hashKey: stagePaymentKey, hashIV: stagePaymentIV)
    #expect(try answered(body(fields, mac: mac)).tradeStatus == "1")
    for position in [0, 31, 63] {
      var digits = Array(mac)
      digits[position] = digits[position] == "0" ? "1" : "0"
      #expect(
        throws: EcpayError.replyNotSigned(merchantID: "2000132", hasCheckMacValue: true),
        "digit \(position)"
      ) {
        try answered(body(fields, mac: String(digits)))
      }
    }
    for length in [mac + "0", String(mac.dropLast())] {
      #expect(throws: EcpayError.replyNotSigned(merchantID: "2000132", hasCheckMacValue: true)) {
        try answered(body(fields, mac: length))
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
      signedFormReply([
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
      try answered(signedFormReply([(name: "TradeStatus", value: "1")]))
    }
  }

  @Test func everyFieldOfAVerifiedReplyIsReturnedInTheOrderECPaySentIt() throws {
    let fields: [(name: String, value: String)] = [
      (name: "TradeStatus", value: "1"), (name: "ItemName", value: "手機殼"),
      (name: "MerchantTradeNo", value: "order_abc"), (name: "card4no", value: "2222"),
      (name: "ATMAccBank", value: "測 試"), (name: "CustomField1", value: "a~b"),
    ]
    let mac = checkMacValueFor(params: fields, hashKey: stagePaymentKey, hashIV: stagePaymentIV)
    let out = try answered(body(fields, mac: mac))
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
    var other = out
    try #require(other.fields.count == fields.count)
    other.fields[1].value = "0"
    #expect(other != out)
    #expect(
      out
        == blankTradeOutput {
          $0.merchantTradeNo = "order_abc"
          $0.fields = fields
        })
  }

  @Test func queryTradeInfoNamesThePlatformOnlyWhenTheClientHasOne() async throws {
    let reply = signedFormReply([(name: "MerchantTradeNo", value: "order_abc")])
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
