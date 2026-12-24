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
  ///
  /// The error says which step failed (base64, length, padding, UTF-8, JSON). A program that decrypts what an
  /// untrusted sender chose must answer every failure the same way: told apart, the padding failure alone lets
  /// the sender decrypt a ciphertext one guess at a time.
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
    // Without its last slash, `https://` would make `Cashier` the host.
    let trimmed =
      origin.hasSuffix("/") && !origin.hasSuffix("://") ? String(origin.dropLast()) : origin
    return EcpayURLs(payment: trimmed + "/Cashier/", invoice: trimmed + "/B2CInvoice/")
  }
}

/// The only hosts a request goes to over `http://`, and the ones no proxy is used for.
private let loopbackHosts = ["127.0.0.1", "localhost", "::1"]

/// Whether `host`, in lowercase and without brackets, is a loopback one.
func isLoopbackHost(_ host: String) -> Bool {
  loopbackHosts.contains { sameBytes($0, host) }
}

/// The parsed `urlString`, refused when a signed or encrypted request must not go to it: anything but `https://`
/// with a host, except `http://` to a loopback host. That host is read twice and both readings must be loopback:
/// from the text byte by byte (no userinfo, nothing after a bracketed address but a port), and from the URL as
/// Foundation parses it, which is the host the request is dialed to.
@discardableResult
func ensureEcpayHTTPS(_ urlString: String) throws(EcpayError) -> URL {
  let lowerPrefix = urlString.prefix(8).lowercased()
  if lowerPrefix.hasPrefix("https://") {
    guard let parsed = URL(string: urlString), let host = parsed.host, !host.isEmpty else {
      throw .validation(
        "refusing to send signed payload to a URL without a host: \(urlString) (write it as https://host/path)"
      )
    }
    return parsed
  }
  if lowerPrefix.hasPrefix("http://"), let host = loopbackHost(ofHTTP: urlString),
    let parsed = URL(string: urlString), parsed.user == nil, parsed.password == nil,
    let dialed = parsed.host.map({ asciiLowercased($0.utf8) }),
    dialed.elementsEqual(host.utf8) || dialed.elementsEqual(("[" + host + "]").utf8)
  {
    return parsed
  }
  throw .validation(
    "refusing to send signed payload over a non-https URL: \(urlString) (use https; http is allowed only for loopback hosts: \(loopbackHosts.joined(separator: ", ")))"
  )
}

/// The lowercased host of an `http://` URL's text when it is a loopback one and the authority is nothing but
/// that host and an optional port of digits. Bytes are compared, never Characters: an `@` followed by a combining
/// scalar is one Character that is not "@".
private func loopbackHost(ofHTTP urlString: String) -> String? {
  let rest = urlString.utf8.dropFirst(7)
  let authority = Array(
    rest.prefix { $0 != UInt8(ascii: "/") && $0 != UInt8(ascii: "?") && $0 != UInt8(ascii: "#") })
  let hostBytes: ArraySlice<UInt8>
  let port: ArraySlice<UInt8>
  if authority.first == UInt8(ascii: "[") {
    guard let close = authority.firstIndex(of: UInt8(ascii: "]")) else { return nil }
    hostBytes = authority[1..<close]
    port = authority[(close + 1)...]
  } else if let colon = authority.firstIndex(of: UInt8(ascii: ":")) {
    hostBytes = authority[..<colon]
    port = authority[colon...]
  } else {
    hostBytes = authority[...]
    port = []
  }
  if let colon = port.first {
    guard colon == UInt8(ascii: ":"),
      port.dropFirst().allSatisfy({ $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") })
    else { return nil }
  }
  let host = String(decoding: asciiLowercased(hostBytes), as: UTF8.self)
  let bracketed = authority.first == UInt8(ascii: "[")
  let isIPv6 = host.utf8.contains(UInt8(ascii: ":"))
  return isLoopbackHost(host) && bracketed == isIPv6 ? host : nil
}

private func asciiLowercased(_ bytes: some Sequence<UInt8>) -> [UInt8] {
  bytes.map { $0 >= UInt8(ascii: "A") && $0 <= UInt8(ascii: "Z") ? $0 + 32 : $0 }
}

/// The URL of `action` under `base`: the one rule every endpoint is made by, so the checkout form and the calls
/// of one client go to one root.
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
  /// The platform a request is made through (`PlatformID`), empty for a merchant calling for itself.
  public private(set) var platformID = ""
  /// How long one request may take, connecting through the last byte of the answer.
  var requestBound = ecpayRequestBound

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
    "EcpayClient(merchantID: \(merchantID), urls: \(urls), payment: \(payment?.description ?? "nil"), invoice: \(invoice?.description ?? "nil"))"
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

  /// A client whose requests name `platformID` as the platform (特約合作平台商) they are made through: the
  /// invoice envelope's `PlatformID`, and a `PlatformID` field of QueryTradeInfo. A checkout form's own
  /// `PlatformID` is a field the caller signs.
  public func withPlatformID(_ platformID: String) -> EcpayClient {
    var copy = self
    copy.platformID = platformID
    return copy
  }

  /// The URL a browser POSTs the signed All-in-One checkout form to.
  public func checkoutURL() throws(EcpayError) -> String {
    joinEcpayURL(try paymentBaseURL(), action: "AioCheckOut/V5")
  }

  /// The `CheckMacValue` of a payment request's `params`, signed as this merchant with the payment keys: a
  /// `MerchantID` among them is replaced by the client's own. `EncryptType` among them chooses the hash: absent
  /// or not a number is SHA-256, `1` SHA-256, `0` MD5, any other number is refused.
  ///
  /// Put no `&` in a `CustomField` of a checkout form: `queryTradeInfo` cannot read what ECPay answers about its trade.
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
    return verifyMac(got: got, params: params, hashKey: keys.key, hashIV: keys.iv)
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

  /// POSTs `body` and returns the body of a 2xx answer. Both families fail the same way: a status outside 2xx
  /// keeps its status even when its body could not be read or was over the limit.
  func send(
    service: EcpayService, body: Data, contentType: String, to url: URL
  ) async throws(EcpayError) -> Data {
    let answer: HTTPAnswer
    do {
      answer = try await post(
        body, contentType: contentType, to: url, proxies: proxies, within: requestBound)
    } catch {
      switch error {
      case .answerTooLarge(let status, let declared):
        let limitError = EcpayError.responseTooLarge(declaredLength: declared)
        if status < 200 || status >= 300 {
          throw .httpStatusBodyReadFailed(
            service: service, status: status, reason: limitError.description)
        }
        throw limitError
      case .bodyReadFailed(let status, let reason):
        if status < 200 || status >= 300 {
          throw .httpStatusBodyReadFailed(service: service, status: status, reason: reason)
        }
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

  func postForm(
    endpoint: String, params: [(name: String, value: String)]
  ) async throws(EcpayError) -> Data {
    try await send(
      service: .payment, body: Data(formEncoded(params).utf8),
      contentType: "application/x-www-form-urlencoded", to: try ensureEcpayHTTPS(endpoint))
  }

  func callInvoiceAPI(
    action: String, payload: JSONValue, now: Date
  ) async throws(EcpayError) -> JSONValue {
    let url = try ensureEcpayHTTPS(joinEcpayURL(try invoiceBaseURL(), action: action))
    let keys = try requireInvoiceKeys()
    let keyBytes = Array(keys.key.utf8)
    let ivBytes = Array(keys.iv.utf8)
    let encryptedData = try ecpayEncryptJSONText(
      String(decoding: payload.bytes(), as: UTF8.self), key: keyBytes, iv: ivBytes)
    let envelope = JSONValue.object([
      .init("PlatformID", .string(platformID)),
      .init("MerchantID", .string(merchantID)),
      .init(
        "RqHeader",
        .object([
          .init("Timestamp", .int(unixSeconds(now))),
          .init("Revision", .string(b2cInvoiceRevision)),
        ])),
      .init("Data", .string(encryptedData)),
    ])
    let answer = try await send(
      service: .invoice, body: Data(envelope.bytes()),
      contentType: "application/json; charset=utf-8", to: url)
    return try decodeEnvelope(body: decodeLossyUTF8(answer), key: keyBytes, iv: ivBytes)
  }
}

let b2cInvoiceRevision = "3.0.0"

/// The decrypted `Data` of the envelope an invoice call is answered with:
/// `{"PlatformID":0,"MerchantID":2000132,"RpHeader":{"Timestamp":..,"RqID":"..","Revision":"3.0.0"},"TransCode":1,"TransMsg":"Success","Data":".."}`
/// as stage sends it, the two IDs as numbers. A body that is no envelope (not an object, an HTML error page,
/// `{}`: anything without a whole-number `TransCode`) throws `.notAnEnvelope`, never read as `TransCode` 0; a
/// `TransCode` other than 1 throws `.transCode` before `Data` is looked at.
///
/// Stage answers what it refuses before reading `Data` (a `Timestamp` more than ten minutes off: `TransCode`
/// 104; `Data` it cannot decrypt: 110) with status 500 and this envelope as the body, so those reach the caller
/// as `.httpStatus` with the envelope in its text, not as `.transCode`.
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
  // ECPay answers with `RpHeader` (Timestamp, RqID, Revision), where a request carries `RqHeader`.
  if let header = root.member("RpHeader") {
    switch header {
    case .null:
      break
    case .object:
      if let ts = header.member("Timestamp") {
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
