import Foundation

/// The HashKey and HashIV of one ECPay API family (payment, or invoice), checked for the lengths AES takes.
/// Printing or reflecting a value never shows the key or the IV.
public struct EcpayKeys: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible,
  CustomReflectable
{
  let key: String
  let iv: String

  public init(key: String, iv: String) throws(EcpayError) {
    if key.isEmpty || iv.isEmpty {
      throw .validation("HashKey and HashIV must both be set — an empty pair signs nothing")
    }
    let keyCount = key.utf8.count
    if keyCount != 16 && keyCount != 24 && keyCount != 32 {
      throw .validation("HashKey must be 16, 24, or 32 bytes for AES (got \(keyCount) bytes)")
    }
    let ivCount = iv.utf8.count
    if ivCount != 16 {
      throw .validation("HashIV must be exactly 16 bytes for AES-CBC (got \(ivCount) bytes)")
    }
    self.key = key
    self.iv = iv
  }

  public var description: String { "Keys{key: ***, iv: ***}" }
  public var debugDescription: String { description }
  public var customMirror: Mirror { Mirror(self, children: EmptyCollection()) }

  /// The `CheckMacValue` ECPay computes over `params` with these keys: what a program standing in for ECPay signs
  /// a reply or a callback with. A `CheckMacValue` among `params` is left out, and of a repeated name the last
  /// value is signed. To sign a request as a merchant, use `EcpayClient.checkMacValue(_:)`.
  public func checkMacValue(
    _ params: [(name: String, value: String)], encryptType: EcpayEncryptType
  ) -> String {
    checkMacValueFor(params: params, hashKey: key, hashIV: iv, encryptType: encryptType)
  }

  /// Encrypts `json`, the text of one JSON value, into the `Data` field of an invoice request or reply. The text
  /// is encrypted as given, so the member order and spacing it has are the ones ECPay reads. Text that is not JSON
  /// throws `.invalidJSON`.
  public func encryptData(json: String) throws(EcpayError) -> String {
    do {
      _ = try parseJSON(json.utf8)
    } catch {
      throw .invalidJSON(String(describing: error))
    }
    return try ecpayEncryptJSONText(json, key: Array(key.utf8), iv: Array(iv.utf8))
  }

  /// Decrypts the `Data` field of an invoice request or reply into the JSON text it carries.
  public func decryptData(_ ciphertext: String) throws(EcpayError) -> String {
    try ecpayDecryptJSON(ciphertext, key: Array(key.utf8), iv: Array(iv.utf8)).json
  }
}

/// The base URL of each ECPay API family; an empty one is a family the client refuses to call.
public struct EcpayURLs: Equatable, Sendable {
  public var payment: String
  public var invoice: String

  public init(payment: String = "", invoice: String = "") {
    self.payment = payment
    self.invoice = invoice
  }

  public static let stage = EcpayURLs(
    payment: "https://payment-stage.ecpay.com.tw/Cashier/",
    invoice: "https://einvoice-stage.ecpay.com.tw/B2CInvoice/")

  public static let production = EcpayURLs(
    payment: "https://payment.ecpay.com.tw/Cashier/",
    invoice: "https://einvoice.ecpay.com.tw/B2CInvoice/")

  /// The URLs of a server standing in for ECPay at `origin`: `<origin>/Cashier/` and `<origin>/B2CInvoice/`.
  public static func custom(origin: String) -> EcpayURLs {
    let trimmed = origin.hasSuffix("/") ? String(origin.dropLast()) : origin
    return EcpayURLs(payment: trimmed + "/Cashier/", invoice: trimmed + "/B2CInvoice/")
  }
}

/// Refuses a URL a signed or encrypted request must not go to: anything but `https://`, except `http://` to a
/// loopback host (`localhost`, `127.0.0.1`, `::1`). An authority with userinfo is refused even when it looks like
/// loopback: the host a client dials is the one after the `@`.
func ensureEcpayHTTPS(_ urlString: String) throws(EcpayError) {
  let lowerPrefix = urlString.prefix(8).lowercased()
  if lowerPrefix.hasPrefix("https://") {
    return
  }
  if lowerPrefix.hasPrefix("http://") {
    let rest = String(urlString.dropFirst(7))
    let authorityEnd =
      rest.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? rest.endIndex
    let authority = String(rest[..<authorityEnd])
    if !authority.contains("@") {
      let host: String
      if authority.hasPrefix("[") {
        let inner = authority.dropFirst()
        if let close = inner.firstIndex(of: "]") {
          host = String(inner[..<close])
        } else {
          host = String(inner)
        }
      } else if let colon = authority.lastIndex(of: ":") {
        host = String(authority[..<colon])
      } else {
        host = authority
      }
      switch host.lowercased() {
      case "localhost", "127.0.0.1", "::1":
        return
      default:
        break
      }
    }
  }
  throw .validation(
    "refusing to send signed payload over a non-https URL: \(urlString) (use https; http is allowed only for loopback hosts: 127.0.0.1, localhost, ::1)"
  )
}

func joinEcpayURL(_ base: String, action: String) -> String {
  if !base.isEmpty && !base.hasSuffix("/") {
    return base + "/" + action
  }
  return base + action
}

/// The whole seconds since 1970 at `date`, as ECPay's `TimeStamp` and `Timestamp` take them.
func unixSeconds(_ date: Date) -> Int64 {
  Int64(date.timeIntervalSince1970.rounded(.down))
}

/// A merchant's client for ECPay's All-in-One payment API and B2C e-invoice API. Printing a client never shows
/// its keys.
///
/// Requests to an `https://` URL go through the proxy that `HTTPS_PROXY` names in the environment the client is
/// made with, unless `NO_PROXY` names the host (each also in lowercase): only an `http://host:port` proxy without
/// credentials. A request to a loopback host is never proxied. An `HTTPS_PROXY` that is set and cannot be used
/// fails each request it covers instead of sending it directly.
public struct EcpayClient: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
  public let merchantID: String
  public let urls: EcpayURLs
  private var payment: EcpayKeys?
  private var invoice: EcpayKeys?
  private let proxies: ProxySettings

  /// `environment` is the process's environment as the program's entry read it
  /// (`ProcessInfo.processInfo.environment`); only its proxy variables are used.
  public init(
    merchantID: String, urls: EcpayURLs, environment: [String: String]
  ) throws(EcpayError) {
    guard !merchantID.isEmpty else {
      throw .validation("MerchantID must be set — an empty merchant signs nothing ECPay accepts")
    }
    for url in [urls.payment, urls.invoice] where !url.isEmpty {
      try ensureEcpayHTTPS(url)
    }
    self.merchantID = merchantID
    self.urls = urls
    self.payment = nil
    self.invoice = nil
    self.proxies = ProxySettings(environment: environment)
  }

  public var description: String {
    "EcpayClient(merchantID: \(merchantID), urls: \(urls), payment: \(payment == nil ? "nil" : "Keys{key: ***, iv: ***}"), invoice: \(invoice == nil ? "nil" : "Keys{key: ***, iv: ***}"))"
  }

  public var debugDescription: String { description }

  public func withPaymentKeys(_ keys: EcpayKeys) -> EcpayClient {
    var copy = self
    copy.payment = keys
    return copy
  }

  public func withInvoiceKeys(_ keys: EcpayKeys) -> EcpayClient {
    var copy = self
    copy.invoice = keys
    return copy
  }

  /// The URL a browser POSTs the signed All-in-One checkout form to.
  public func checkoutURL() throws(EcpayError) -> String {
    let base = try paymentBaseURL()
    var trimmed = base
    while trimmed.hasSuffix("/") {
      trimmed.removeLast()
    }
    return trimmed + "/AioCheckOut/V5"
  }

  /// The `CheckMacValue` of a payment request's `params`, signed as this merchant with the payment keys: a
  /// `MerchantID` among them is replaced by the client's own. `EncryptType` among them chooses the hash: absent
  /// or not a number is SHA-256, `1` SHA-256, `0` MD5, any other number is refused.
  public func checkMacValue(_ params: [(name: String, value: String)]) throws(EcpayError) -> String
  {
    let encryptType = try parseEncryptType(from: params)
    let keys = try requirePaymentKeys()
    var signed = params
    signed.append((name: "MerchantID", value: merchantID))
    return checkMacValueFor(
      params: signed, hashKey: keys.key, hashIV: keys.iv, encryptType: encryptType)
  }

  /// Whether the `CheckMacValue` among `params`, the decoded fields of a callback ECPay POSTed, is the SHA-256
  /// one of the other fields under the payment keys. Of a repeated name the last value counts. An `EncryptType`
  /// field is never obeyed: a callback cannot choose MD5 for itself. False for a client without payment keys.
  public func verifyCheckMacValue(_ params: [(name: String, value: String)]) -> Bool {
    guard let keys = payment, let got = lastParamValue("CheckMacValue", in: params) else {
      return false
    }
    return verifyMac(
      got: got, params: params, hashKey: keys.key, hashIV: keys.iv, encryptType: .sha256)
  }

  func paymentBaseURL() throws(EcpayError) -> String {
    try familyURL(service: .payment, url: urls.payment)
  }

  func invoiceBaseURL() throws(EcpayError) -> String {
    try familyURL(service: .invoice, url: urls.invoice)
  }

  func requirePaymentKeys() throws(EcpayError) -> EcpayKeys {
    try familyKeys(service: .payment, setter: "withPaymentKeys", keys: payment)
  }

  func requireInvoiceKeys() throws(EcpayError) -> EcpayKeys {
    try familyKeys(service: .invoice, setter: "withInvoiceKeys", keys: invoice)
  }

  private func familyURL(service: EcpayService, url: String) throws(EcpayError) -> String {
    guard !url.isEmpty else {
      throw .validation(
        "the \(service.rawValue) API base URL was never configured — stage/production URLs set every family, a custom URLs needs `\(service.rawValue)`; refusing to guess an endpoint for signed traffic"
      )
    }
    return url
  }

  private func familyKeys(
    service: EcpayService, setter: String, keys: EcpayKeys?
  ) throws(EcpayError) -> EcpayKeys {
    guard let keys else {
      throw .validation(
        "the \(service.rawValue) HashKey/HashIV were never configured — call \(setter)(EcpayKeys(..)) on the client; refusing to sign or MAC-verify with an unconfigured family"
      )
    }
    return keys
  }

  func postForm(
    service: EcpayService, endpoint: String, params: [(name: String, value: String)]
  ) async throws(EcpayError) -> Data {
    try ensureEcpayHTTPS(endpoint)
    guard let url = URL(string: endpoint) else {
      throw .validation("invalid URL: \(endpoint)")
    }
    let answer: HTTPAnswer
    do {
      answer = try await post(
        Data(formEncoded(params).utf8), contentType: "application/x-www-form-urlencoded",
        to: url, proxies: proxies, within: ecpayRequestBound)
    } catch {
      switch error {
      case .answerTooLarge(_, let declared):
        throw .responseTooLarge(declaredLength: declared)
      case .bodyReadFailed(_, let reason):
        throw .bodyReadFailed(reason)
      case .unreachable(let text):
        throw .transportUnreachable(text)
      }
    }
    guard (200...299).contains(answer.status) else {
      throw .httpStatus(
        service: service, status: answer.status, body: decodeLossyUTF8(answer.body))
    }
    return answer.body
  }

  func callInvoiceAPI(
    action: String, payload: JSONValue, now: Date
  ) async throws(EcpayError) -> JSONValue {
    let base = try invoiceBaseURL()
    let endpoint = joinEcpayURL(base, action: action)
    try ensureEcpayHTTPS(endpoint)
    guard let url = URL(string: endpoint) else {
      throw .validation("invalid URL: \(endpoint)")
    }
    let keys = try requireInvoiceKeys()
    let keyBytes = Array(keys.key.utf8)
    let ivBytes = Array(keys.iv.utf8)
    let encryptedData = try ecpayEncryptJSONText(
      String(decoding: payload.bytes(), as: UTF8.self), key: keyBytes, iv: ivBytes)
    let envelope = JSONValue.object([
      .init("PlatformID", .string("")),
      .init("MerchantID", .string(merchantID)),
      .init(
        "RqHeader",
        .object([
          .init("Timestamp", .int(unixSeconds(now))),
          .init("Revision", .string(b2cInvoiceRevision)),
        ])),
      .init("Data", .string(encryptedData)),
    ])
    let answer: HTTPAnswer
    do {
      answer = try await post(
        Data(envelope.bytes()), contentType: "application/json; charset=utf-8", to: url,
        proxies: proxies, within: ecpayRequestBound)
    } catch {
      switch error {
      case .answerTooLarge(let status, let declared):
        let limitError = EcpayError.responseTooLarge(declaredLength: declared)
        if status < 200 || status >= 300 {
          throw .httpStatusBodyReadFailed(
            service: .invoice, status: status, reason: limitError.description)
        }
        throw limitError
      case .bodyReadFailed(let status, let reason):
        if status < 200 || status >= 300 {
          throw .httpStatusBodyReadFailed(service: .invoice, status: status, reason: reason)
        }
        throw .bodyReadFailed(reason)
      case .unreachable(let text):
        throw .transportUnreachable(text)
      }
    }
    guard (200...299).contains(answer.status) else {
      throw .httpStatus(
        service: .invoice, status: answer.status, body: decodeLossyUTF8(answer.body))
    }
    return try decodeEnvelope(body: decodeLossyUTF8(answer.body), key: keyBytes, iv: ivBytes)
  }
}

private let b2cInvoiceRevision = "3.0.0"

/// The decrypted `Data` of the envelope an invoice call is answered with. A body that is no envelope (not an
/// object, an HTML error page, `{}`: anything without a whole-number `TransCode`) throws `.notAnEnvelope`, never
/// read as `TransCode` 0; a `TransCode` other than 1 throws `.transCode` before `Data` is looked at.
func decodeEnvelope(
  body: String, key: [UInt8], iv: [UInt8]
) throws(EcpayError) -> JSONValue {
  guard let envelope = parseEnvelope(body) else {
    throw .notAnEnvelope(body: body)
  }
  guard envelope.transCode == 1 else {
    throw .transCode(code: envelope.transCode, message: envelope.transMsg)
  }
  return try ecpayDecryptJSON(envelope.data, key: key, iv: iv).value
}

private struct ParsedEnvelope {
  var transCode: Int64
  var transMsg: String
  var data: String
}

private func parseEnvelope(_ body: String) -> ParsedEnvelope? {
  let root: JSONValue
  do {
    root = try parseJSON(body.utf8)
  } catch {
    return nil
  }
  guard case .object = root else { return nil }
  guard case .number(let codeNumber) = root.member("TransCode"), let transCode = codeNumber.int64
  else {
    return nil
  }
  let transMsg: String
  switch root.member("TransMsg") {
  case nil, .null:
    transMsg = ""
  case .string(let s):
    transMsg = s
  default:
    return nil
  }
  let data: String
  switch root.member("Data") {
  case nil, .null:
    data = ""
  case .string(let s):
    data = s
  default:
    return nil
  }
  if let rqHeader = root.member("RqHeader") {
    switch rqHeader {
    case .null:
      break
    case .object:
      if let ts = rqHeader.member("Timestamp") {
        switch ts {
        case .null: break
        case .number(let n):
          guard n.int64 != nil else { return nil }
        case .bool, .string, .array, .object:
          return nil
        }
      }
    case .bool, .number, .string, .array:
      return nil
    }
  }
  return ParsedEnvelope(transCode: transCode, transMsg: transMsg, data: data)
}
