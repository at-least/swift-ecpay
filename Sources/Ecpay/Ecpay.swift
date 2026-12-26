import Foundation

/// The base URLs of one deployment of ECPay, one for each API: `EcpayPaymentClient` is made with `payment`, and
/// `EcpayInvoiceClient` with `invoice`. Each client refuses its own as it is made where nothing signed may be sent to it.
public struct EcpayURLs: Equatable, Sendable {
  public var payment: String
  public var invoice: String

  public init(payment: String, invoice: String) {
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
  ///
  /// How `origin` names its host decides what a connection that the stand-in refuses is, as one that is not running does:
  /// - at a name, as `http://localhost:8080`, it is `EcpayError.notSent`, whose `requestOutcome` is `.notSent`. ECPay's own
  ///   hosts are names, so a refusal of theirs is this;
  /// - at an address in numbers, as `http://127.0.0.1:8080`, it is `EcpayError.noAnswer`, whose `requestOutcome` is
  ///   `.unknown`, as the system may give the same error there for a connection that stood and then broke.
  ///
  /// So a test of what a program does where ECPay got nothing gives the stand-in by its name. A connection that is made and
  /// then cut is `.noAnswer` at both, as the request may have gone out.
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

/// The parsed base URL `urlString`, refused when it is no URL, and when a signed or encrypted request must not go to it:
/// anything but `https://` with a host, except `http://` to a loopback host; any with a query or a fragment, as an action is
/// joined to its end; any with an `@`, wherever it stands: `https://user:12/ss@host/` parses as the host `user`, and an error
/// or a client's description would print its password; and any with a port that `writesPortOutOfBounds`. A loopback host is
/// read twice and both readings must be loopback: from the text byte by byte (nothing after a bracketed address but a port),
/// and from the URL as Foundation parses it, which is the host the request is dialed to.
func ensureEcpayHTTPS(_ urlString: String) throws(EcpayInputError) -> URL {
  let text = Array(urlString.utf8)
  if text.contains(UInt8(ascii: "@")) {
    throw EcpayInputError(
      "the base URL has an @ in it, and is not repeated here as what stands before that may be a password: write it as https://host/path"
    )
  }
  if text.contains(UInt8(ascii: "?")) || text.contains(UInt8(ascii: "#")) {
    throw EcpayInputError(
      "the base URL \(quotedURL(urlString)) has a query or a fragment after it: write it as https://host/path"
    )
  }
  guard let parsed = URL(string: urlString),
    let components = URLComponents(url: parsed, resolvingAgainstBaseURL: false)
  else {
    throw EcpayInputError(
      "the base URL \(quotedURL(urlString)) is no URL: write it as https://host/path or https://host:port/path, with the port in digits alone and an IPv6 address in brackets, as https://[::1]:8443/path"
    )
  }
  let lowerPrefix = urlString.prefix(8).lowercased()
  if lowerPrefix.hasPrefix("https://") {
    guard let host = parsed.host, !host.isEmpty else {
      throw EcpayInputError(
        "the base URL \(quotedURL(urlString)) names no host: write it as https://host/path")
    }
    try checkPort(of: components, writtenAs: urlString)
    return parsed
  }
  if lowerPrefix.hasPrefix("http://"), let host = loopbackHost(ofHTTP: urlString),
    let dialed = parsed.host.map({ asciiLowercased($0.utf8) }),
    dialed.elementsEqual(host.utf8) || dialed.elementsEqual(("[" + host + "]").utf8)
  {
    try checkPort(of: components, writtenAs: urlString)
    return parsed
  }
  throw EcpayInputError(
    "the base URL \(quotedURL(urlString)) is not https, and nothing signed is sent to it: write it as https://host/path; http:// is for a loopback host alone (\(loopbackHosts.joined(separator: ", ")))"
  )
}

/// Refuses the URL of `components`, which `urlString` was parsed as, where it `writesPortOutOfBounds`.
private func checkPort(
  of components: URLComponents, writtenAs urlString: String
) throws(EcpayInputError) {
  guard !writesPortOutOfBounds(components) else {
    throw EcpayInputError(
      "the base URL \(quotedURL(urlString)) has a port outside 1 to 65535: write one of those, as https://host:8443/path, or none, as https://host/path, for the scheme's own (443 of https://, 80 of http://)"
    )
  }
}

/// Whether `components` has a port that no connection can be made to: one outside 1 to 65535. Such a port is never handed
/// to swift-nio, which ends the program for one over 65535 where the host is an address in numbers, and dials another port,
/// its last 16 bits, where the host is a name. A port too long for an Int is nil as `port`, as if none were written, and
/// the scheme's own would be dialed: it is seen by its place in the text. A `:` with nothing after it writes no port, as
/// RFC 3986 (3.2.3) has it.
func writesPortOutOfBounds(_ components: URLComponents) -> Bool {
  if let port = components.port { return !(1...65535).contains(port) }
  return components.rangeOfPort?.isEmpty == false
}

/// `urlString` as an error quotes it: up to its query or fragment, which may hold a secret.
private func quotedURL(_ urlString: String) -> String {
  let path = urlString.utf8.prefix { $0 != UInt8(ascii: "?") && $0 != UInt8(ascii: "#") }
  return bodyExcerpt(String(decoding: path, as: UTF8.self))
}

/// The lowercased host of an `http://` URL's text when it is a loopback one and the authority is nothing but
/// that host and an optional port of digits. Bytes are compared, never Characters: a `:` followed by a combining
/// scalar is one Character that is not ":".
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

/// The whole seconds since 1970 at `date`, as ECPay's `TimeStamp` and `Timestamp` take them.
func unixSeconds(_ date: Date) -> Int64 {
  Int64(date.timeIntervalSince1970.rounded(.down))
}

/// Refuses the names no client can send as: an empty `MerchantID`, and an empty `PlatformID` where none is nil.
func checkMerchant(_ merchantID: String, platformID: String?) throws(EcpayInputError) {
  guard !merchantID.isEmpty else {
    throw EcpayInputError("the MerchantID is empty: give the merchant's own, as 2000132")
  }
  guard platformID != "" else {
    throw EcpayInputError(
      "the PlatformID is empty: give nil for a merchant that calls for itself, or the platform's own"
    )
  }
}
