import Foundation
import Testing

@testable import Ecpay

@Suite struct QueryTradeInfoTests {
  // ecpay-rs tests/conformance.rs: test_query_trade_info_request_params; tests/payment_apis.rs:
  // query_trade_info_verifies_the_response_mac, server_side_apis_validate_before_sending.
  @Test func queryTradeInfoSendsTheSignedFormAndReturnsEachFieldOfTheVerifiedReply() async throws {
    let reply = signedFormReply([
      (name: "MerchantID", value: stageMerchantID), (name: "MerchantTradeNo", value: "order_abc"),
      (name: "StoreID", value: "s"), (name: "TradeNo", value: "TN1"),
      (name: "TradeAmt", value: "300"), (name: "PaymentDate", value: "2024/01/02 03:04:05"),
      (name: "PaymentType", value: "Credit_CreditCard"), (name: "HandlingCharge", value: "5"),
      (name: "PaymentTypeChargeFee", value: "6"), (name: "TradeDate", value: "2024/01/02 03:00:00"),
      (name: "TradeStatus", value: "1"), (name: "CustomField1", value: " x "),
      (name: "CustomField2", value: "b"), (name: "CustomField3", value: "c"),
      (name: "CustomField4", value: "測"),
    ])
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
            customField4: "測"))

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
      let twenty = try await client.queryTradeInfo(
        merchantTradeNo: String(repeating: "測", count: 20), now: fixedNow)
      #expect(twenty.tradeStatus == "1")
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
