import Foundation

@testable import Ecpay

// ECPay's published stage merchants, the only credentials in this package: 2000132 (All-in-One payment, and the
// B2C invoice keys beside it) and 3002607 (the payment keys ECPay's CheckMacValue samples are computed with).
let stageMerchantID = "2000132"
let stagePaymentKey = "5294y06JbISpM5x9"
let stagePaymentIV = "v77hoKGq4kWxNNIS"
let stageInvoiceKey = "ejCk326UnaZWKisg"
let stageInvoiceIV = "q9jcZX8Ib9LM8wYk"
let sampleMerchantID = "3002607"
let samplePaymentKey = "pwFHCqoQZGmho4w6"
let samplePaymentIV = "EkRm7iFT261dpevs"

/// 2026-09-07 12:00:00.999999 in Taipei: a `TimeStamp` rounded to the nearest second would be one too many.
let fixedNow = Date(timeIntervalSince1970: 1_788_753_600.999_999)
let fixedNowUnixSeconds: Int64 = 1_788_753_600

/// Every proxy variable pointing at a port nothing listens on: a client made with it reaches 127.0.0.1 directly
/// (a loopback host is never proxied) and any other host not at all.
let deadProxyEnvironment = [
  "HTTPS_PROXY": "http://127.0.0.1:1",
  "HTTP_PROXY": "http://127.0.0.1:1",
]

/// The one way a test makes a client that sends a request (`theTestsMakeEachClientWithTheDeadProxy` holds it):
/// whatever its URLs, it cannot reach an ECPay host.
func testClient(merchantID: String = stageMerchantID, urls: EcpayURLs) throws -> EcpayClient {
  try EcpayClient(merchantID: merchantID, urls: urls, environment: deadProxyEnvironment)
}

func paymentClient(_ paymentURL: String) throws -> EcpayClient {
  try testClient(urls: EcpayURLs(payment: paymentURL))
    .withPaymentKeys(EcpayKeys(key: stagePaymentKey, iv: stagePaymentIV))
}

func invoiceClient(_ invoiceURL: String) throws -> EcpayClient {
  try testClient(urls: EcpayURLs(invoice: invoiceURL))
    .withInvoiceKeys(EcpayKeys(key: stageInvoiceKey, iv: stageInvoiceIV))
}

/// A QueryTradeInfo reply as ECPay signs it: the fields and their CheckMacValue under the stage payment keys.
func signedFormReply(_ fields: [(name: String, value: String)]) -> String {
  let mac = checkMacValueFor(
    params: fields, hashKey: stagePaymentKey, hashIV: stagePaymentIV, encryptType: .sha256)
  return formEncoded(fields + [(name: "CheckMacValue", value: mac)])
}

/// An invoice reply as ECPay sends it: `payload` encrypted under the stage invoice keys, in a `TransCode` 1
/// envelope.
func encryptedEnvelope(_ payload: JSONValue) throws -> String {
  let data = try ecpayEncryptJSONText(
    String(decoding: payload.bytes(), as: UTF8.self), key: Array(stageInvoiceKey.utf8),
    iv: Array(stageInvoiceIV.utf8))
  let envelope = JSONValue.object([
    .init("TransCode", .int(1)),
    .init("TransMsg", .string("OK")),
    .init("Data", .string(data)),
  ])
  return String(decoding: envelope.bytes(), as: UTF8.self)
}

func text(_ value: JSONValue) -> String {
  String(decoding: value.bytes(), as: UTF8.self)
}
