private let upperHex = Array("0123456789ABCDEF".utf8)
private let lowerHex = Array("0123456789abcdef".utf8)

/// A form's body as ECPay's payment API takes it: the pairs sorted by the bytes of their names, each side with
/// letters, digits and `-_.~` as they are, a space as `+`, every other byte `%XX` in uppercase hex.
func formEncoded(_ pairs: [(name: String, value: String)]) -> String {
  pairs.sorted { $0.name.utf8.lexicographicallyPrecedes($1.name.utf8) }
    .map { queryEscape($0.name) + "=" + queryEscape($0.value) }
    .joined(separator: "&")
}

private func queryEscape(_ text: String) -> String {
  percentEncode(text.utf8, hex: upperHex) { byte in
    isAlphaNum(byte) || byte == UInt8(ascii: "-") || byte == UInt8(ascii: "_")
      || byte == UInt8(ascii: ".") || byte == UInt8(ascii: "~")
  }
}

/// .NET's `HttpUtility.UrlEncode`, which ECPay applies before hashing `CheckMacValue`: letters, digits and
/// `-_.!*()` as they are, a space as `+`, every other byte (`~` too) `%xx` in lowercase hex.
func dotNetURLEncode(_ text: String) -> String {
  percentEncode(text.utf8, hex: lowerHex) { byte in
    isAlphaNum(byte) || byte == UInt8(ascii: "-") || byte == UInt8(ascii: "_")
      || byte == UInt8(ascii: ".") || byte == UInt8(ascii: "!") || byte == UInt8(ascii: "*")
      || byte == UInt8(ascii: "(") || byte == UInt8(ascii: ")")
  }
}

/// PHP's `urlencode`, which ECPay reverses after decrypting an invoice `Data` payload: letters, digits and `-_.`
/// as they are, a space as `+`, every other byte (`~` too) `%XX` in uppercase hex. Not `dotNetURLEncode`: a
/// payload encoded with it is answered with a `TransCode` other than 1.
func phpURLEncode(_ text: String) -> String {
  percentEncode(text.utf8, hex: upperHex) { byte in
    isAlphaNum(byte) || byte == UInt8(ascii: "-") || byte == UInt8(ascii: "_")
      || byte == UInt8(ascii: ".")
  }
}

enum QueryUnescapeError: Error, Equatable {
  case invalidEscape(String)
  case invalidUTF8
}

/// Reverses `phpURLEncode`: `+` becomes a space and `%XX` a byte; a malformed `%` escape or a result that is not
/// UTF-8 is refused.
func queryUnescapeStrict(_ text: String) throws(QueryUnescapeError) -> String {
  let bytes = Array(text.utf8)
  var out: [UInt8] = []
  out.reserveCapacity(bytes.count)
  var i = 0
  while i < bytes.count {
    switch bytes[i] {
    case UInt8(ascii: "%"):
      guard i + 2 < bytes.count, let hi = unhexNibble(bytes[i + 1]),
        let lo = unhexNibble(bytes[i + 2])
      else {
        let rest = String(decoding: bytes[i...], as: UTF8.self)
        throw .invalidEscape(String(rest.unicodeScalars.prefix(3)))
      }
      out.append((hi << 4) | lo)
      i += 3
    case UInt8(ascii: "+"):
      out.append(UInt8(ascii: " "))
      i += 1
    default:
      out.append(bytes[i])
      i += 1
    }
  }
  guard isValidUTF8(out) else { throw .invalidUTF8 }
  return String(decoding: out, as: UTF8.self)
}

/// A form body ECPay answers with, as name and value pairs in the order their names first appear: `+` becomes a
/// space, `%XX` a byte, a malformed `%` stays as it is, bytes that are not UTF-8 become U+FFFD, and of a repeated
/// name the last value is kept.
func parseEcpayForm(_ body: String) -> [(name: String, value: String)] {
  var pairs: [(name: String, value: String)] = []
  for segment in Array(body.utf8).split(
    separator: UInt8(ascii: "&"), omittingEmptySubsequences: false)
  {
    if segment.isEmpty { continue }
    let name: String
    let value: String
    if let equals = segment.firstIndex(of: UInt8(ascii: "=")) {
      name = lenientDecode(segment[..<equals])
      value = lenientDecode(segment[(equals + 1)...])
    } else {
      name = lenientDecode(segment)
      value = ""
    }
    if let existing = pairs.firstIndex(where: { $0.name.utf8.elementsEqual(name.utf8) }) {
      pairs[existing].value = value
    } else {
      pairs.append((name: name, value: value))
    }
  }
  return pairs
}

private func lenientDecode(_ bytes: ArraySlice<UInt8>) -> String {
  var out: [UInt8] = []
  out.reserveCapacity(bytes.count)
  var i = bytes.startIndex
  while i < bytes.endIndex {
    let byte = bytes[i]
    if byte == UInt8(ascii: "+") {
      out.append(UInt8(ascii: " "))
      i += 1
    } else if byte == UInt8(ascii: "%"), i + 2 < bytes.endIndex,
      let hi = unhexNibble(bytes[i + 1]), let lo = unhexNibble(bytes[i + 2])
    {
      out.append((hi << 4) | lo)
      i += 3
    } else {
      out.append(byte)
      i += 1
    }
  }
  return decodeLossyUTF8(out)
}

private func percentEncode(
  _ bytes: some Sequence<UInt8>, hex: [UInt8], keep: (UInt8) -> Bool
) -> String {
  var out: [UInt8] = []
  for byte in bytes {
    if keep(byte) {
      out.append(byte)
    } else if byte == UInt8(ascii: " ") {
      out.append(UInt8(ascii: "+"))
    } else {
      out.append(UInt8(ascii: "%"))
      out.append(hex[Int(byte >> 4)])
      out.append(hex[Int(byte & 0x0F)])
    }
  }
  return String(decoding: out, as: UTF8.self)
}

private func isAlphaNum(_ byte: UInt8) -> Bool {
  (byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z"))
    || (byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z"))
    || (byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9"))
}

func unhexNibble(_ byte: UInt8) -> UInt8? {
  switch byte {
  case UInt8(ascii: "0")...UInt8(ascii: "9"): byte - UInt8(ascii: "0")
  case UInt8(ascii: "a")...UInt8(ascii: "f"): byte - UInt8(ascii: "a") + 10
  case UInt8(ascii: "A")...UInt8(ascii: "F"): byte - UInt8(ascii: "A") + 10
  default: nil
  }
}
