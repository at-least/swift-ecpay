import Foundation

/// The base URL of each ECPay API family: `EcpayPaymentClient` sends to the one, `EcpayInvoiceClient` to the other, and
/// each refuses its own as it is made where nothing signed may be sent to it.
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

/// The parsed base URL `urlString`, refused when a signed or encrypted request must not go to it: anything but `https://`
/// with a host, except `http://` to a loopback host, and any with a user part, a query or a fragment, as an action is
/// joined to its end. A loopback host is read twice and both readings must be loopback: from the text byte by byte
/// (nothing after a bracketed address but a port), and from the URL as Foundation parses it, which is the host the
/// request is dialed to.
@discardableResult
func ensureEcpayHTTPS(_ urlString: String) throws(EcpayError) -> URL {
  let text = Array(urlString.utf8)
  let parsed = URL(string: urlString)
  let afterScheme =
    urlString.range(of: "://").map { urlString[$0.upperBound...].utf8 } ?? "".utf8[...]
  let authority = afterScheme.prefix { !authorityEnds.contains($0) }
  if authority.contains(UInt8(ascii: "@")) || parsed?.user != nil || parsed?.password != nil {
    throw .validation(
      call: nil,
      "the base URL has a user part, which is not repeated here as it may hold a password: write it as https://host/path"
    )
  }
  if text.contains(UInt8(ascii: "?")) || text.contains(UInt8(ascii: "#")) {
    throw .validation(
      call: nil,
      "the base URL \(quotedURL(urlString)) has a query or a fragment after it: write it as https://host/path"
    )
  }
  let lowerPrefix = urlString.prefix(8).lowercased()
  if lowerPrefix.hasPrefix("https://") {
    guard let parsed, let host = parsed.host, !host.isEmpty else {
      throw .validation(
        call: nil,
        "the base URL \(quotedURL(urlString)) names no host: write it as https://host/path")
    }
    return parsed
  }
  if lowerPrefix.hasPrefix("http://"), let host = loopbackHost(ofHTTP: urlString), let parsed,
    let dialed = parsed.host.map({ asciiLowercased($0.utf8) }),
    dialed.elementsEqual(host.utf8) || dialed.elementsEqual(("[" + host + "]").utf8)
  {
    return parsed
  }
  throw .validation(
    call: nil,
    "the base URL \(quotedURL(urlString)) is not https, and nothing signed is sent to it: write it as https://host/path; http:// is for a loopback host alone (\(loopbackHosts.joined(separator: ", ")))"
  )
}

/// The bytes that end the authority of a URL.
private let authorityEnds = Array("/?#".utf8)

/// `urlString` as an error quotes it: up to its query or fragment, which may hold a secret, and not at all where an `@`
/// may follow a password.
private func quotedURL(_ urlString: String) -> String {
  let bytes = urlString.utf8
  guard !bytes.contains(UInt8(ascii: "@")) else {
    return "(not repeated here, as it holds an @ and what stands before that may be a password)"
  }
  let path = bytes.prefix { $0 != UInt8(ascii: "?") && $0 != UInt8(ascii: "#") }
  return bodyExcerpt(String(decoding: path, as: UTF8.self))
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

/// Refuses the names no client can send as: an empty `MerchantID`, and an empty `PlatformID` where none is nil.
func checkMerchant(_ merchantID: String, platformID: String?) throws(EcpayError) {
  guard !merchantID.isEmpty else {
    throw .validation(call: nil, "the MerchantID is empty: give the merchant's own, as 2000132")
  }
  guard platformID != "" else {
    throw .validation(
      call: nil,
      "the PlatformID is empty: give nil for a merchant that calls for itself, or the platform's own"
    )
  }
}
