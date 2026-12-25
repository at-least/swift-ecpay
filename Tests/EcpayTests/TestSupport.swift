import Foundation
import Testing

@testable import Ecpay

// ECPay's published stage merchants, the only merchants with credentials in this package: 2000132 (All-in-One payment, and the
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

/// The proxy pointing at a port nothing listens on: a client made with it reaches 127.0.0.1 directly (a loopback
/// host is never proxied) and any other host not at all.
let deadProxyEnvironment = ["HTTPS_PROXY": "http://127.0.0.1:1"]

func stagePaymentKeys() throws(EcpayInputError) -> EcpayPaymentKeys {
  try EcpayPaymentKeys(key: stagePaymentKey, iv: stagePaymentIV)
}

func samplePaymentKeys() throws(EcpayInputError) -> EcpayPaymentKeys {
  try EcpayPaymentKeys(key: samplePaymentKey, iv: samplePaymentIV)
}

func stageInvoiceKeys() throws(EcpayInputError) -> EcpayInvoiceKeys {
  try EcpayInvoiceKeys(key: stageInvoiceKey, iv: stageInvoiceIV)
}

/// One of the two ways a test makes a client (`theTestsMakeEachClientWithTheDeadProxy` holds it), with ECPay's published
/// stage keys unless others are given: whatever its URL, it cannot reach an ECPay host.
func paymentClient(
  _ paymentURL: String, merchantID: String = stageMerchantID, platformID: String? = nil,
  keys: EcpayPaymentKeys? = nil
) throws(EcpayInputError) -> EcpayPaymentClient {
  // `??` would lose the type of what stagePaymentKeys throws
  let used = if let keys { keys } else { try stagePaymentKeys() }
  return try EcpayPaymentClient(
    merchantID: merchantID, platformID: platformID, keys: used,
    urls: EcpayURLs(payment: paymentURL, invoice: "not the payment API's"),
    environment: deadProxyEnvironment)
}

/// The other way, for the invoice API.
func invoiceClient(
  _ invoiceURL: String, merchantID: String = stageMerchantID, platformID: String? = nil
) throws(EcpayInputError) -> EcpayInvoiceClient {
  try EcpayInvoiceClient(
    merchantID: merchantID, platformID: platformID, keys: stageInvoiceKeys(),
    urls: EcpayURLs(payment: "not the invoice API's", invoice: invoiceURL),
    environment: deadProxyEnvironment)
}

/// A QueryTradeInfo reply as ECPay writes it: the fields in the order given, nothing escaped, and `mac` last.
func tradeInfoReply(_ fields: [(name: String, value: String)], mac: String) -> String {
  (fields + [(name: "CheckMacValue", value: mac)])
    .map { "\($0.name)=\($0.value)" }.joined(separator: "&")
}

/// `tradeInfoReply` with the CheckMacValue of its fields under the stage payment keys.
func signedTradeInfoReply(_ fields: [(name: String, value: String)]) -> String {
  tradeInfoReply(
    fields,
    mac: checkMacValueFor(params: fields, hashKey: stagePaymentKey, hashIV: stagePaymentIV))
}

/// The fields of a callback's well-formed body, decoded once: what a program that uses this package does itself, as the
/// package never does.
func callbackFields(ofBody body: String) throws -> [(name: String, value: String)] {
  try body.split(separator: "&").map { part in
    let sides = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
    let decoded = try sides.map {
      try #require(
        $0.replacing("+", with: " ").removingPercentEncoding, "\(part) is no part of a form's body")
    }
    try #require(decoded.count == 2, "\(part) has no =")
    return (name: decoded[0], value: decoded[1])
  }
}

/// An invoice reply as ECPay sends it: `json` encrypted under the stage invoice keys, in a `TransCode` 1
/// envelope.
func encryptedEnvelope(json: String) throws -> String {
  let data = try stageInvoiceKeys().encryptData(json: json)
  return #"{"TransCode":1,"TransMsg":"OK","Data":"\#(data)"}"#
}

func encryptedEnvelope(_ payload: JSONValue) throws -> String {
  try encryptedEnvelope(json: text(payload))
}

func text(_ value: JSONValue) -> String {
  String(decoding: value.bytes(), as: UTF8.self)
}

/// What `work` returns, or nil where it has not ended within `bound`. A loop that never waits cannot be cancelled, so
/// `work` has a thread of its own, which is left running past the bound and ends with the process: the test then fails
/// at its bound, with its message, and not when the gate stops the whole run.
func resultWithin<Result: Sendable>(
  _ bound: Duration, _ work: @escaping @Sendable () -> Result
) async -> Result? {
  let (results, sent) = AsyncStream.makeStream(of: Result.self)
  Thread.detachNewThread {
    sent.yield(work())
    sent.finish()
  }
  let limit = Task {
    try await Task.sleep(for: bound)
    sent.finish()
  }
  defer { limit.cancel() }
  for await result in results { return result }
  return nil
}

/// `ecpayBodyLimit` bytes, less a few, of the text that Swift compares slowest as a String: combining marks alone, the
/// marks of each combining class before those of every lower one. Swift sorts them by class before it compares, which
/// takes it more than a minute; its bytes are compared in milliseconds.
let slowestTextAsAString: String = {
  var markOfClass: [UInt8: Unicode.Scalar] = [:]
  // the marks of two bytes in UTF-8
  for scalar in (0x300..<0x800).compactMap(Unicode.Scalar.init) {
    let combiningClass = scalar.properties.canonicalCombiningClass.rawValue
    if combiningClass > 0 && markOfClass[combiningClass] == nil {
      markOfClass[combiningClass] = scalar
    }
  }
  return markOfClass.sorted { $0.key > $1.key }
    .map { String(repeating: String($0.value), count: ecpayBodyLimit / 2 / markOfClass.count) }
    .joined()
}()

/// The invoice `number` of `day`, whatever the two texts are: `EcpayInvoiceNumberAndDayTests` alone is about which of them a
/// program can give.
func numberAndDay(
  _ number: String = "AB12345678", _ day: String = "2024-01-02"
) -> EcpayInvoiceNumberAndDay {
  EcpayInvoiceNumberAndDay(uncheckedNumber: number, day: day)
}

/// The invoice of `output`, where the look-up is to have found one.
func foundInvoice(in output: EcpayLookUpInvoiceOutput) throws -> EcpayFoundInvoice {
  guard case .invoice(let found) = output else {
    throw LookUpFoundNoInvoice(output: output)
  }
  return found
}

struct LookUpFoundNoInvoice: Error {
  var output: EcpayLookUpInvoiceOutput
}

/// The error of `Data`, in the answer to `call`, that could not be read for what is wrong at `step`.
func unreadable(_ call: EcpayCall, _ step: EcpayUnreadableData.Step) -> EcpayError {
  .dataUnreadable(call: call, EcpayUnreadableData(stepForServerLog: step))
}
