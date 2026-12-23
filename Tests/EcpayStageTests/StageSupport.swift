import Foundation
import Synchronization
import Testing

@testable import Ecpay

// This target is the one place that sends to ECPay: to its stage hosts, as the merchants ECPay publishes for them,
// and nowhere else. This file holds every client, key and merchant of the target;
// `theStageTestsReachOnlyTheStageHostsAsThePublishedMerchants`, in the unit tests, holds that.

/// What one request to stage may take: the thirty or so of a run then end inside the gate's bound for the step
/// even when every one of them waits it out.
let stageRequestBound = Duration.seconds(15)

private func stageClient(merchantID: String) throws -> EcpayClient {
  var client = try EcpayClient(
    merchantID: merchantID, urls: .stage, environment: ProcessInfo.processInfo.environment)
  client.requestBound = stageRequestBound
  return client
}

/// ECPay's two published stage merchants, each with its All-in-One payment keys.
let stagePaymentClients = Result {
  [
    try stageClient(merchantID: "3002607")
      .withPaymentKeys(EcpayKeys(key: "pwFHCqoQZGmho4w6", iv: "EkRm7iFT261dpevs")),
    try stageClient(merchantID: "2000132")
      .withPaymentKeys(EcpayKeys(key: "5294y06JbISpM5x9", iv: "v77hoKGq4kWxNNIS")),
  ]
}

/// ECPay's published stage merchant for B2C e-invoices.
let stageInvoiceKeys = Result { try EcpayKeys(key: "ejCk326UnaZWKisg", iv: "q9jcZX8Ib9LM8wYk") }
let stageInvoiceClient = Result {
  try stageClient(merchantID: "2000132").withInvoiceKeys(stageInvoiceKeys.get())
}

/// The invoice merchant with keys that are not its invoice keys: the other merchant's published payment keys.
let stageInvoiceClientWithOtherKeys = Result {
  try stageClient(merchantID: "2000132").withInvoiceKeys(
    EcpayKeys(key: "pwFHCqoQZGmho4w6", iv: "EkRm7iFT261dpevs"))
}

/// The stage host gave no answer: the network or ECPay's host, not a behaviour of this package. The step `stage` of
/// one-gate.json tells who reads its failure to look for this text.
struct StageUnreachable: Error, CustomStringConvertible {
  var reason: String
  var description: String {
    "ECPay's stage host was unreachable, so nothing about its behaviour was tested: \(reason)"
  }
}

enum StageAnswer<Value> {
  case accepted(Value)
  /// A `RtnCode` other than 1, with ECPay's own message.
  case refused(code: Int64, message: String)

  /// The accepted value; a refusal throws ECPay's own code and message.
  func accepted() throws(EcpayError) -> Value {
    switch self {
    case .accepted(let value): return value
    case .refused(let code, let message): throw .api(code: code, message: message)
    }
  }
}

/// One call to stage. No answer at all throws `StageUnreachable`; every other failure but ECPay's refusal throws
/// the `EcpayError` itself.
func stageAnswer<Value>(
  _ call: () async throws(EcpayError) -> Value
) async throws -> StageAnswer<Value> {
  do {
    return .accepted(try await call())
  } catch {
    switch error {
    case .api(let code, let message):
      return .refused(code: code, message: message)
    case .transportUnreachable(let reason):
      throw StageUnreachable(reason: reason)
    default:
      throw error
    }
  }
}

/// One call to stage that ECPay is expected to accept.
func stage<Value>(_ call: () async throws(EcpayError) -> Value) async throws -> Value {
  try await stageAnswer(call).accepted()
}

/// POSTs to a stage URL with the package's own transport and returns the answer, whatever its status.
func stagePost(_ body: String, contentType: String, to endpoint: String) async throws -> HTTPAnswer
{
  let hosts = EcpayURLs.stage
  try #require(
    [hosts.payment, hosts.invoice].contains { endpoint.hasPrefix($0) },
    "\(endpoint) is not on a stage host")
  let url = try #require(URL(string: endpoint))
  do {
    return try await post(
      Data(body.utf8), contentType: contentType, to: url,
      proxies: ProxySettings(environment: ProcessInfo.processInfo.environment),
      within: stageRequestBound)
  } catch {
    switch error {
    case .unreachable(let reason):
      throw StageUnreachable(reason: reason)
    default:
      throw error
    }
  }
}

/// The raw body of stage's 200 answer to an invoice call: the envelope before this package's parser reads it.
func stageEnvelope(action: String, payload: String, timestamp: Date) async throws -> String {
  let client = try stageInvoiceClient.get()
  let data = try stageInvoiceKeys.get().encryptData(json: payload)
  let request =
    #"{"PlatformID":"","MerchantID":"\#(client.merchantID)","RqHeader":{"Timestamp":\#(unixSeconds(timestamp)),"Revision":"3.0.0"},"Data":"\#(data)"}"#
  let answer = try await stagePost(
    request, contentType: "application/json; charset=utf-8", to: EcpayURLs.stage.invoice + action)
  let body = String(decoding: answer.body, as: UTF8.self)
  try #require(answer.status == 200, "\(body)")
  return body
}

/// Issues `input` on stage. When the call fails otherwise than by ECPay's refusal, ECPay may have issued and
/// the answer been lost: the invoice is then looked up by its RelateNumber and voided before the error goes on.
func issueOnStage(_ input: IssueInvoiceInput) async throws -> StageAnswer<IssueInvoiceOutput> {
  let client = try stageInvoiceClient.get()
  do {
    return try await stageAnswer { () async throws(EcpayError) in
      try await client.issue(input, now: Date())
    }
  } catch {
    if let found = try? await client.getIssue(.relateNumber(input.relateNumber), now: Date()),
      found.rtnCode == 1
    {
      _ = try? await client.invalid(
        InvalidInvoiceInput(
          invoiceNo: found.iisNumber, invoiceDate: String(found.iisCreateDate.prefix(10)),
          reason: "stage test"),
        now: Date())
    }
    throw error
  }
}

/// Issues `input` on stage, runs `body` with the invoice, and voids it however `body` ended: no run leaves an
/// invoice standing.
func withStageInvoice(
  _ input: IssueInvoiceInput, _ body: (IssueInvoiceOutput) async throws -> Void
) async throws {
  let issued = try await issueOnStage(input).accepted()
  var failure: (any Error)?
  do {
    try await body(issued)
  } catch {
    failure = error
  }
  try await voidStageInvoice(issued)
  if let failure { throw failure }
}

/// Voids `issued`; throws when stage does not.
func voidStageInvoice(_ issued: IssueInvoiceOutput) async throws {
  let client = try stageInvoiceClient.get()
  _ = try await stage { () async throws(EcpayError) in
    try await client.invalid(
      InvalidInvoiceInput(
        invoiceNo: issued.invoiceNo, invoiceDate: String(issued.invoiceDate.prefix(10)),
        reason: "stage test"),
      now: Date())
  }
}

private let numbersGiven = Mutex(0)

/// A number no earlier run used: ECPay refuses a RelateNumber or a MerchantTradeNo it has seen. Letters and
/// digits, 19 characters in all.
func uniqueNumber(_ prefix: String) -> String {
  let count = numbersGiven.withLock { given in
    given += 1
    return given
  }
  let milliseconds = Int64(Date().timeIntervalSince1970 * 1000)
  return prefix + String(milliseconds) + String(1000 + count)
}

/// `yyyy/MM/dd HH:mm:ss` in Taipei, as `MerchantTradeDate` takes it.
func taipeiNow() -> String {
  let formatter = DateFormatter()
  formatter.locale = Locale(identifier: "en_US_POSIX")
  formatter.timeZone = TimeZone(identifier: "Asia/Taipei")
  formatter.dateFormat = "yyyy/MM/dd HH:mm:ss"
  return formatter.string(from: Date())
}
