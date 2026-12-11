/// The bytes as text, each maximal invalid UTF-8 part replaced by one U+FFFD.
func decodeLossyUTF8(_ bytes: some Collection<UInt8>) -> String {
  String(decoding: bytes, as: UTF8.self)
}

/// Whether `bytes` is valid UTF-8 by RFC 3629: no overlong form, no surrogate, nothing above U+10FFFF.
func isValidUTF8(_ bytes: [UInt8]) -> Bool {
  var i = 0
  while i < bytes.count {
    guard let length = validUTF8SequenceLength(bytes, at: i) else { return false }
    i += length
  }
  return true
}

/// The length of the valid UTF-8 sequence that starts at `offset`, or nil when none does.
func validUTF8SequenceLength(_ bytes: [UInt8], at offset: Int) -> Int? {
  let b0 = bytes[offset]
  if b0 < 0x80 { return 1 }
  if b0 >= 0xC2 && b0 <= 0xDF {
    guard offset + 1 < bytes.count, isContinuation(bytes[offset + 1]) else { return nil }
    return 2
  }
  if b0 >= 0xE0 && b0 <= 0xEF {
    guard offset + 2 < bytes.count else { return nil }
    let b1 = bytes[offset + 1]
    let b2 = bytes[offset + 2]
    guard isContinuation(b2) else { return nil }
    if b0 == 0xE0 {
      guard b1 >= 0xA0 && b1 <= 0xBF else { return nil }
    } else if b0 == 0xED {
      guard b1 >= 0x80 && b1 <= 0x9F else { return nil }
    } else {
      guard isContinuation(b1) else { return nil }
    }
    return 3
  }
  if b0 >= 0xF0 && b0 <= 0xF4 {
    guard offset + 3 < bytes.count else { return nil }
    let b1 = bytes[offset + 1]
    let b2 = bytes[offset + 2]
    let b3 = bytes[offset + 3]
    guard isContinuation(b2), isContinuation(b3) else { return nil }
    if b0 == 0xF0 {
      guard b1 >= 0x90 && b1 <= 0xBF else { return nil }
    } else if b0 == 0xF4 {
      guard b1 >= 0x80 && b1 <= 0x8F else { return nil }
    } else {
      guard isContinuation(b1) else { return nil }
    }
    return 4
  }
  return nil
}

private func isContinuation(_ byte: UInt8) -> Bool {
  byte >= 0x80 && byte <= 0xBF
}
