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

/// The first escape in `text` that .NET's `HttpUtility.UrlDecode` reads as one of `characters`: `%XX`, or `%uXXXX` with a
/// lowercase `u`. nil where there is none.
func firstDotNetEscape(
  in text: String, of characters: [Unicode.Scalar]
) -> (escape: String, character: Unicode.Scalar)? {
  let bytes = Array(text.utf8)
  for percent in bytes.indices where bytes[percent] == UInt8(ascii: "%") {
    let isLong = bytes[(percent + 1)...].first == UInt8(ascii: "u")
    let digitCount = isLong ? 4 : 2
    let digits = bytes[(percent + (isLong ? 2 : 1))...].prefix(digitCount)
    let nibbles = digits.compactMap(unhexNibble)
    guard nibbles.count == digitCount else { continue }
    let code = nibbles.reduce(UInt32(0)) { $0 << 4 | UInt32($1) }
    if let character = characters.first(where: { $0.value == code }) {
      return (
        escape: String(decoding: bytes[percent..<digits.endIndex], as: UTF8.self),
        character: character
      )
    }
  }
  return nil
}

enum QueryUnescapeError: Error, Equatable {
  case invalidEscape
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
      else { throw .invalidEscape }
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
  guard let text = String(validating: out, as: UTF8.self) else { throw .invalidUTF8 }
  return text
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

func isAlphaNum(_ byte: UInt8) -> Bool {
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
