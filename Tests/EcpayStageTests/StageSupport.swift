import Foundation
import Synchronization
import Testing

@testable import Ecpay

// This target is the one place that sends to ECPay: to its stage hosts, as the merchants ECPay publishes for them,
// and nowhere else. This file holds every client, key and merchant of the target;
// `theStageTestsReachOnlyTheStageHostsAsThePublishedMerchants`, in the unit tests, holds that.

/// The most requests that one run of the step `stage` sends, those of its clean-ups too. The comment of `StageTests` says how
/// they are counted, as it does for the next.
let stageMaxRunRequests = 69

/// The most requests that go out while no test and no case of one begins or ends, which are those of one test: OneGate hears
/// of these events, and of no request that is sent or answered.
let stageMaxSingleTestRequests = 11

/// What one request to stage may take. A step that is ended at a bound of one-gate.json may leave an invoice standing at ECPay:
/// `oneGateGivesEachStageStepMoreTimeThanItsRequestsMayTake`, in the unit tests, reads these three and holds that each bound is
/// more than its requests take when every one lasts this long.
let stageRequestBound = Duration.seconds(15)

private func stagePaymentClient(
  merchantID: String, keys: EcpayPaymentKeys
) throws -> EcpayPaymentClient {
  var client = try EcpayPaymentClient(
    merchantID: merchantID, keys: keys, url: EcpayURLs.stage.payment,
    environment: ProcessInfo.processInfo.environment)
  client.sender.requestBound = stageRequestBound
  return client
}

/// ECPay's two published stage merchants, each with its All-in-One payment keys.
let stagePaymentClients = Result {
  [
    try stagePaymentClient(
      merchantID: "3002607",
      keys: EcpayPaymentKeys(key: "pwFHCqoQZGmho4w6", iv: "EkRm7iFT261dpevs")),
    try stagePaymentClient(
      merchantID: "2000132",
      keys: EcpayPaymentKeys(key: "5294y06JbISpM5x9", iv: "v77hoKGq4kWxNNIS")),
  ]
}

/// A client of ECPay's published stage merchant for B2C e-invoices.
private func makeStageInvoiceClient(keys: EcpayInvoiceKeys) throws -> EcpayInvoiceClient {
  var client = try EcpayInvoiceClient(
    merchantID: "2000132", keys: keys, url: EcpayURLs.stage.invoice,
    environment: ProcessInfo.processInfo.environment)
  client.sender.requestBound = stageRequestBound
  return client
}

let stageInvoiceKeys = Result {
  try EcpayInvoiceKeys(key: "ejCk326UnaZWKisg", iv: "q9jcZX8Ib9LM8wYk")
}
let stageInvoiceClient = Result { try makeStageInvoiceClient(keys: stageInvoiceKeys.get()) }

/// The invoice merchant with keys that are not its invoice keys: the other merchant's published payment keys.
let stageInvoiceClientWithOtherKeys = Result {
  try makeStageInvoiceClient(
    keys: EcpayInvoiceKeys(key: "pwFHCqoQZGmho4w6", iv: "EkRm7iFT261dpevs"))
}

/// The stage host gave no answer: the network or ECPay's host, not a behaviour of this package. The steps `stage`
/// and `stage-certificate` of one-gate.json tell who reads their failures to look for this text.
struct StageUnreachable: Error, CustomStringConvertible {
  var reason: String
  /// Whether not one byte of the request went out.
  var nothingWasSent = false
  var description: String {
    "ECPay's stage host was unreachable, so nothing about its behaviour was tested: \(reason)"
  }
}

enum StageAnswer<Value> {
  case accepted(Value)
  /// A `RtnCode` other than 1, with ECPay's own message.
  case refused(call: EcpayCall, code: Int64, message: String)

  /// The accepted value; a refusal throws ECPay's own code and message.
  func accepted() throws(EcpayError) -> Value {
    switch self {
    case .accepted(let value): return value
    case .refused(let call, let code, let message):
      throw .api(call: call, code: code, message: message)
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
    case .api(let call, let code, let message):
      return .refused(call: call, code: code, message: message)
    case .notSent(_, let reason): throw StageUnreachable(reason: reason, nothingWasSent: true)
    case .noAnswer(_, let reason): throw StageUnreachable(reason: reason)
    default:
      throw error
    }
  }
}

/// One call to stage that ECPay is expected to accept.
func stage<Value>(_ call: () async throws(EcpayError) -> Value) async throws -> Value {
  try await stageAnswer(call).accepted()
}

/// Stage was to find an invoice for `query`, and says with `message` that there is none.
struct StageFoundNoInvoice: Error {
  var query: EcpayLookUpInvoiceQuery
  var message: String
}

/// The invoice that stage finds for `query`, which it is expected to find.
func foundOnStage(_ query: EcpayLookUpInvoiceQuery) async throws -> EcpayFoundInvoice {
  let client = try stageInvoiceClient.get()
  let answer = try await stage { () async throws(EcpayError) in
    try await client.lookUpInvoice(query, now: Date())
  }
  switch answer {
  case .invoice(let found): return found
  case .noInvoice(let message): throw StageFoundNoInvoice(query: query, message: message)
  }
}

/// POSTs to a stage URL with the package's own transport and returns the answer, whatever its status.
func stagePost(_ body: String, contentType: String, to endpoint: String) async throws -> HTTPAnswer
{
  let hosts = EcpayURLs.stage
  try #require(
    [hosts.payment, hosts.invoice].contains { endpoint.hasPrefix($0) },
    "\(endpoint) is not on a stage host")
  let url = try #require(URL(string: endpoint))
  let proxy = try ProxySettings(environment: ProcessInfo.processInfo.environment).proxy(for: url)
  do {
    return try await post(
      Data(body.utf8), contentType: contentType, to: url, proxy: proxy, within: stageRequestBound)
  } catch {
    switch error {
    case .notSent(let reason), .noAnswer(let reason): throw StageUnreachable(reason: reason)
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

/// ECPay's stage may hold an invoice that no test voided: a person has to void it.
struct StageInvoiceMayStand: Error, CustomStringConvertible {
  var relateNumber: String
  /// The invoice, nil where no answer told its number.
  var invoice: StageInvoice?
  /// An invoice of the same RelateNumber that is not the one meant, as its own test voids it.
  var known: StageInvoice?
  /// What was thrown before the clean-up, nil where nothing was.
  var failure: (any Error)?
  /// Why the clean-up did not void it.
  var cleanUp: any Error

  var description: String {
    let other = known.map { ", unless it is invoice \($0.no), which its own test voids" } ?? ""
    let byHand =
      invoice.map {
        "void invoice \($0.no) of \($0.numberAndDay?.day ?? bodyExcerpt($0.issuedAt)) with voidInvoice"
      }
      ?? "look it up with lookUpInvoice(.relateNumber(\"\(relateNumber)\")) and void what that finds with voidInvoice\(other)"
    let before =
      failure.map { "Before the clean-up the test had thrown: \($0)" }
      ?? "Nothing was thrown before the clean-up; an expectation that failed is reported on its own."
    return """
      the invoice with RelateNumber \(relateNumber) may stand at ECPay's stage and is to be voided by hand: \(byHand). \
      The clean-up failed: \(cleanUp)
      \(before)
      """
  }
}

/// An invoice that stage issued, by the two texts that it gave of it, so that a clean-up names one that it cannot void too.
struct StageInvoice {
  var no: String
  var issuedAt: String

  var numberAndDay: EcpayInvoiceNumberAndDay? {
    EcpayInvoiceNumberAndDay(number: no, issuedAt: issuedAt)
  }

  /// The invoice as `voidInvoice` takes it.
  func toVoid() throws(StageInvoiceHasNoDay) -> EcpayInvoiceNumberAndDay {
    guard let numberAndDay else { throw StageInvoiceHasNoDay(invoice: self) }
    return numberAndDay
  }
}

/// Stage gave the number of an invoice and no day that it was issued on, so that it cannot be voided by the two.
struct StageInvoiceHasNoDay: Error, CustomStringConvertible {
  var invoice: StageInvoice

  var description: String {
    "stage says that invoice \(bodyExcerpt(invoice.no)) was issued at \(bodyExcerpt(invoice.issuedAt)), where a number and a day, yyyy-MM-dd or yyyy/MM/dd, were wanted: look the invoice up for its day"
  }
}

/// `Issue` failed otherwise than by ECPay's refusal, and the look-up right after it finds no invoice it may have issued.
struct StageInvoiceNotFoundYet: Error, CustomStringConvertible {
  var description: String {
    "a look-up right after the Issue that failed does not find what it may have issued, and ECPay may issue it still: look again later"
  }
}

/// What `result` holds, once `cleanUp` has seen to it that `invoice` does not stand. A clean-up that fails throws
/// `StageInvoiceMayStand`, which holds what `result` failed with too.
func afterCleanUp<Value>(
  _ result: Result<Value, any Error>, relateNumber: String, invoice: StageInvoice,
  _ cleanUp: () async throws -> Void
) async throws -> Value {
  do {
    try await cleanUp()
  } catch {
    var failure: (any Error)?
    if case .failure(let before) = result { failure = before }
    throw StageInvoiceMayStand(
      relateNumber: relateNumber, invoice: invoice, failure: failure, cleanUp: error)
  }
  return try result.get()
}

/// Issues `input` on stage, as `issuedOrVoided` says. `known` is an invoice that `input`'s RelateNumber has already.
func issueOnStage(
  _ input: EcpayIssueInvoiceInput, besides known: StageInvoice?
) async throws -> StageAnswer<EcpayIssueInvoiceOutput> {
  let client = try stageInvoiceClient.get()
  return try await issuedOrVoided(relateNumber: input.relateNumber, besides: known) {
    () async throws(EcpayError) in
    try await client.issueInvoice(input, now: Date())
  } lookUp: {
    try await stage { () async throws(EcpayError) in
      try await client.lookUpInvoice(.relateNumber(input.relateNumber), now: Date())
    }
  } void: { invoice in
    try await voidStageInvoice(invoice)
  }
}

/// Whether no invoice can stand after `Issue` failed with `failure`: it was thrown before anything was sent, or ECPay
/// refused the request.
private func cannotHaveIssued(_ failure: any Error) -> Bool {
  if let unreachable = failure as? StageUnreachable { return unreachable.nothingWasSent }
  guard let failure = failure as? EcpayError else { return false }
  return failure.requestOutcome != .unknown
}

/// What `issueInvoice` answers. Where it throws what `cannotHaveIssued` knows, that error goes on and nothing is looked up.
/// Whatever else it throws but ECPay's refusal, a RtnCode ECPay sent, ECPay may have issued the invoice: `lookUp` then
/// looks for it by its RelateNumber, `void` voids the one it finds, and the error goes on. Where that voids nothing, or
/// finds `known` alone, which is not what this call issued, `StageInvoiceMayStand` is thrown.
///
/// A look-up whose answer cannot be read whole has found the invoice too where its error has the number and the date of the
/// one it was about. It is voided whatever the answer says of whether it stands: ECPay refuses to void it a second time,
/// and no run is to leave one standing.
func issuedOrVoided(
  relateNumber: String, besides known: StageInvoice?,
  issue: () async throws(EcpayError) -> EcpayIssueInvoiceOutput,
  lookUp: () async throws -> EcpayLookUpInvoiceOutput, void: (StageInvoice) async throws -> Void
) async throws -> StageAnswer<EcpayIssueInvoiceOutput> {
  do {
    return try await stageAnswer(issue)
  } catch {
    let failure = error
    if cannotHaveIssued(failure) { throw failure }
    var found: StageInvoice?
    do {
      let invoice: StageInvoice
      do {
        guard case .invoice(let answered) = try await lookUp(), answered.iisNumber != known?.no
        else { throw StageInvoiceNotFoundYet() }
        invoice = StageInvoice(no: answered.iisNumber, issuedAt: answered.iisCreateDate)
      } catch let error as EcpayError {
        guard
          case .unexpectedReply(.getIssue, let reason, .theOneTheCallWasAbout(let read)) = error,
          read.invoiceNo != known?.no, let date = read.invoiceDate
        else { throw error }
        Issue.record(
          "the clean-up voids invoice \(read.invoiceNo) by a look-up whose answer cannot be read whole: \(reason)",
          severity: .warning)
        invoice = StageInvoice(no: read.invoiceNo, issuedAt: date)
      }
      found = invoice
      try await void(invoice)
    } catch {
      throw StageInvoiceMayStand(
        relateNumber: relateNumber, invoice: found, known: known, failure: failure, cleanUp: error)
    }
    throw failure
  }
}

/// Issues `input` on stage, runs `body` with the invoice, and voids it however `body` ended: no run leaves an
/// invoice standing. Returns the invoice, voided.
@discardableResult
func withStageInvoice(
  _ input: EcpayIssueInvoiceInput, _ body: (EcpayIssueInvoiceOutput) async throws -> Void
) async throws -> EcpayIssueInvoiceOutput {
  let issued = try await issueOnStage(input, besides: nil).accepted()
  let result: Result<EcpayIssueInvoiceOutput, any Error>
  do {
    try await body(issued)
    result = .success(issued)
  } catch {
    result = .failure(error)
  }
  let invoice = StageInvoice(no: issued.invoiceNo, issuedAt: issued.invoiceDate)
  return try await afterCleanUp(result, relateNumber: input.relateNumber, invoice: invoice) {
    try await voidStageInvoice(invoice)
  }
}

/// The `RtnCode` of an `Invalid` for an invoice that is voided already.
let voidedAlready: Int64 = 5_070_453

/// Voids `invoice`. One that is voided already is what was asked for; every other refusal throws.
private func voidStageInvoice(_ invoice: StageInvoice) async throws {
  let client = try stageInvoiceClient.get()
  let toVoid = try invoice.toVoid()
  let answer = try await stageAnswer { () async throws(EcpayError) in
    try await client.voidInvoice(toVoid, reason: "stage test", now: Date())
  }
  if case .refused(_, voidedAlready, _) = answer { return }
  _ = try answer.accepted()
}

/// Voids an invoice that stage issued for `input` where it was to refuse it.
func voidWhatStageShouldHaveRefused(
  _ issued: EcpayIssueInvoiceOutput, input: EcpayIssueInvoiceInput
) async throws {
  let invoice = StageInvoice(no: issued.invoiceNo, issuedAt: issued.invoiceDate)
  try await afterCleanUp(.success(()), relateNumber: input.relateNumber, invoice: invoice) {
    try await voidStageInvoice(invoice)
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
