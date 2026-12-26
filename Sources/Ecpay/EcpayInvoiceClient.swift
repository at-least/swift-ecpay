public import Foundation

/// A merchant's client for ECPay's B2C e-invoice API, whole as it is made. Printing it never shows its keys. Its requests
/// go through a proxy as `EcpayPaymentClient` says.
public struct EcpayInvoiceClient: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
  public let merchantID: String
  /// The platform (特約合作平台商) the merchant's requests are made through, nil for a merchant that calls for itself.
  public let platformID: String?
  /// The base URL that the client sends to.
  public var url: String { sender.base.absoluteString }
  let keys: EcpayInvoiceKeys
  var sender: EcpaySender

  /// A client whose requests name `platformID`, where it is not nil, as the `PlatformID` of their envelope.
  /// `environment` is the process's environment as the program's entry read it (`ProcessInfo.processInfo.environment`);
  /// only its proxy variables are used. `url` is the base URL of the invoice API, as `EcpayURLs.stage.invoice`.
  ///
  /// Throws where the client could not send, as `EcpayPaymentClient` does.
  public init(
    merchantID: String, platformID: String? = nil, keys: EcpayInvoiceKeys, url: String,
    environment: [String: String]
  ) throws(EcpayInputError) {
    try checkMerchant(merchantID, platformID: platformID)
    self.merchantID = merchantID
    self.platformID = platformID
    self.keys = keys
    self.sender = try EcpaySender(url: url, environment: environment)
  }

  public var description: String {
    "EcpayInvoiceClient(merchantID: \(merchantID), platformID: \(platformID ?? "nil"), url: \(url), keys: \(keys))"
  }

  public var debugDescription: String { description }

  /// Issues a B2C invoice by ECPay's `Issue` (開立發票), sending `now` as the request's `Timestamp`. A `RtnCode` other than 1
  /// throws `.api`.
  ///
  /// After an error whose `requestOutcome` is `.unknown`, as when no answer came, ECPay may have issued the invoice:
  /// look it up with `lookUpInvoice(.relateNumber(_:))` before you send again. ECPay takes a `RelateNumber` once, letter
  /// case aside, so that the same one sent again never makes a second invoice. It is refused, by `.api`, though the first
  /// invoice may stand: after a refusal too, look the `RelateNumber` up before you tell a buyer that there is no invoice.
  ///
  /// An answer with `RtnCode` 1 and no invoice number throws `.unexpectedReply` with `.theOneTheCallWasAboutWithNoNumber`:
  /// there is an invoice of the `RelateNumber`, so issue no other, and look it up for its number.
  public func issueInvoice(
    _ input: EcpayIssueInvoiceInput, now: Date
  ) async throws(EcpayError) -> EcpayIssueInvoiceOutput {
    guard !input.relateNumber.isEmpty else {
      throw .validation(
        call: .issue,
        "the RelateNumber is empty: give the shop's own number of the invoice, which differs from every other by more than letter case"
      )
    }
    guard input.salesAmount >= 0 else {
      throw .validation(
        call: .issue,
        "the SalesAmount is \(input.salesAmount): give the invoice's total with tax, a whole number from 0"
      )
    }
    let payload = try input.wireJSON(merchantID: merchantID)
    let reply = try await callInvoiceAPI(.issue, payload: payload, now: now)
    return try decodeIssueInvoiceOutput(reply)
  }

  /// Voids `invoice` by ECPay's `Invalid` (作廢發票), sending `now` as the request's `Timestamp`. The invoice is the
  /// `numberAndDay` of what `issueInvoice` or `lookUpInvoice` gave. A `RtnCode` other than 1 throws `.api`, and a reply that
  /// names another invoice `.replyForAnotherInvoice`.
  ///
  /// `reason` has at most 20 characters: an empty one throws `.validation` and nothing is sent, and a longer one is ECPay's to
  /// refuse, which it does with RtnCode 2009005.
  ///
  /// After an error whose `requestOutcome` is `.unknown`, as when no answer came, ECPay may have voided the invoice:
  /// look it up with `lookUpInvoice`, by `.invoice(_:)` with the same `invoice`, or by `.relateNumber(_:)`, before you send
  /// again. The `standing` of the invoice that is found says whether it is voided.
  @discardableResult
  public func voidInvoice(
    _ invoice: EcpayInvoiceNumberAndDay, reason: String, now: Date
  ) async throws(EcpayError) -> EcpayVoidInvoiceOutput {
    let payload = try voidInvoiceWireJSON(
      merchantID: merchantID, invoice: invoice, reason: reason)
    let reply = try await callInvoiceAPI(.invalid, payload: payload, now: now)
    return try decodeVoidInvoiceOutput(reply, askedFor: invoice.number)
  }

  /// Looks a B2C invoice up by ECPay's `GetIssue` (查詢發票), sending `now` as the request's `Timestamp`. Two answers are
  /// returned: `.invoice`, for ECPay's `RtnCode` 1, and `.noInvoice`, for its `RtnCode` 2, which ECPay's stage gives and its
  /// document does not say. Any other `RtnCode` says neither and throws `.api`. An invoice that is found is the one of
  /// `query`: a reply whose `RelateNumber`, or, for a query by number and day, whose number is another's throws
  /// `.replyForAnotherInvoice`. The day is ECPay's to compare, and is in `iisCreateDate`.
  ///
  /// An invoice that was voided or cancelled is found as any other: its `standing` says whether it stands. A reply with an
  /// invoice that does not say so, by an `IIS_Issue_Status` and an `IIS_Invalid_Status` of 1 or 0 each, or that does not give
  /// the invoice's number, throws `.unexpectedReply`, for either query: its `invoice` says that ECPay found one, with what the
  /// reply gave of its number, its date and its standing.
  ///
  /// No error says that there is no invoice, which `.noInvoice` alone does: issue and void nothing by what an error leaves
  /// unsaid.
  public func lookUpInvoice(
    _ query: EcpayLookUpInvoiceQuery, now: Date
  ) async throws(EcpayError) -> EcpayLookUpInvoiceOutput {
    let payload = try lookUpInvoiceWireJSON(merchantID: merchantID, query: query)
    let reply = try await callInvoiceAPI(.getIssue, payload: payload, now: now)
    return try decodeLookUpInvoiceOutput(reply, askedFor: query)
  }

  private func callInvoiceAPI(
    _ call: EcpayCall, payload: JSONValue, now: Date
  ) async throws(EcpayError) -> JSONValue {
    let encryptedData: String
    do {
      encryptedData = try ecpayEncryptJSONText(
        String(decoding: payload.bytes(), as: UTF8.self), keys: keys)
    } catch {
      throw .cryptoFailure(call: call, error.reason)
    }
    let envelope = JSONValue.object([
      // ECPay's documents have a merchant that calls for itself leave it empty
      .init("PlatformID", .string(platformID ?? "")),
      .init("MerchantID", .string(merchantID)),
      .init(
        "RqHeader",
        .object([
          .init("Timestamp", .int(unixSeconds(now))),
          .init("Revision", .string(b2cInvoiceRevision)),
        ])),
      .init("Data", .string(encryptedData)),
    ])
    let answer: Data
    do {
      answer = try await sender.send(
        call: call, action: call.rawValue, body: Data(envelope.bytes()),
        contentType: "application/json; charset=utf-8")
    } catch {
      if case .httpStatus(_, _, .text(let body)) = error,
        let refusal = refusalByTransCode(body, of: call)
      {
        throw refusal
      }
      throw error
    }
    return try decodeEnvelope(body: decodeLossyUTF8(answer), of: call, keys: keys)
  }
}
