public import Foundation

/// A merchant's client for ECPay's B2C e-invoice API, whole as it is made. Printing it never shows its keys. Its requests
/// go through a proxy as `EcpayPaymentClient` says.
public struct EcpayInvoiceClient: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
  public let merchantID: String
  /// The platform (特約合作平台商) the merchant's requests are made through, nil for a merchant that calls for itself.
  public let platformID: String?
  public let urls: EcpayURLs
  let keys: EcpayInvoiceKeys
  var sender: EcpaySender

  /// A client whose requests name `platformID`, where it is not nil, as the `PlatformID` of their envelope.
  /// `environment` is the process's environment as the program's entry read it (`ProcessInfo.processInfo.environment`);
  /// only its proxy variables are used.
  public init(
    merchantID: String, platformID: String? = nil, keys: EcpayInvoiceKeys, urls: EcpayURLs,
    environment: [String: String]
  ) throws(EcpayError) {
    try checkMerchant(merchantID, platformID: platformID)
    try ensureEcpayHTTPS(urls.invoice)
    self.merchantID = merchantID
    self.platformID = platformID
    self.keys = keys
    self.urls = urls
    self.sender = EcpaySender(environment: environment)
  }

  public var description: String {
    "EcpayInvoiceClient(merchantID: \(merchantID), platformID: \(platformID ?? "nil"), url: \(urls.invoice), keys: \(keys))"
  }

  public var debugDescription: String { description }

  /// Issues a B2C invoice by ECPay's `Issue` (開立發票), sending `now` as the request's `Timestamp`. A `RtnCode` other than 1 throws
  /// `.api`.
  public func issueInvoice(
    _ input: EcpayIssueInvoiceInput, now: Date
  ) async throws(EcpayError) -> EcpayIssueInvoiceOutput {
    guard input.salesAmount >= 0 else {
      throw .validation("SalesAmount cannot be negative.")
    }
    let payload = try input.wireJSON(merchantID: merchantID)
    let reply = try await callInvoiceAPI(action: "Issue", payload: payload, now: now)
    let output = try decodeIssueInvoiceOutput(reply)
    guard output.rtnCode == 1 else {
      throw .api(code: output.rtnCode, message: output.rtnMsg)
    }
    return output
  }

  /// Voids a B2C invoice by ECPay's `Invalid` (作廢發票), sending `now` as the request's `Timestamp`. A `RtnCode` other than 1 throws `.api`.
  @discardableResult
  public func voidInvoice(
    _ input: EcpayVoidInvoiceInput, now: Date
  ) async throws(EcpayError) -> EcpayVoidInvoiceOutput {
    let payload = input.wireJSON(merchantID: merchantID)
    let reply = try await callInvoiceAPI(action: "Invalid", payload: payload, now: now)
    let output = try decodeVoidInvoiceOutput(reply)
    guard output.rtnCode == 1 else {
      throw .api(code: output.rtnCode, message: output.rtnMsg)
    }
    return output
  }

  /// Looks a B2C invoice up by ECPay's `GetIssue` (查詢發票), sending `now` as the request's `Timestamp`. The reply's `RtnCode` is returned, not checked: "no such invoice" (2) is
  /// an answer, not a failure.
  public func lookUpInvoice(
    _ query: EcpayLookUpInvoiceQuery, now: Date
  ) async throws(EcpayError) -> EcpayLookUpInvoiceOutput {
    let payload = lookUpInvoiceWireJSON(merchantID: merchantID, query: query)
    let reply = try await callInvoiceAPI(action: "GetIssue", payload: payload, now: now)
    return try decodeLookUpInvoiceOutput(reply)
  }

  private func callInvoiceAPI(
    action: String, payload: JSONValue, now: Date
  ) async throws(EcpayError) -> JSONValue {
    let url = try ensureEcpayHTTPS(joinEcpayURL(urls.invoice, action: action))
    let keyBytes = Array(keys.key.utf8)
    let ivBytes = Array(keys.iv.utf8)
    let encryptedData = try ecpayEncryptJSONText(
      String(decoding: payload.bytes(), as: UTF8.self), key: keyBytes, iv: ivBytes)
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
    let answer = try await sender.send(
      service: .invoice, body: Data(envelope.bytes()),
      contentType: "application/json; charset=utf-8", to: url)
    return try decodeEnvelope(body: decodeLossyUTF8(answer), key: keyBytes, iv: ivBytes)
  }
}
