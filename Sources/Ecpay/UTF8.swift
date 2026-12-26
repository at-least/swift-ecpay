/// The bytes as text, each maximal invalid UTF-8 part replaced by one U+FFFD.
func decodeLossyUTF8(_ bytes: some Collection<UInt8>) -> String {
  String(decoding: bytes, as: UTF8.self)
}

/// Whether two texts are the same bytes: how this package compares a text that a callback, a form or a reply gives it.
/// Swift's `==` of two Strings takes two spellings of one accent as equal, and to find that out it sorts each run of
/// combining marks, in time that grows with the square of the run's length: more than a minute for a run of 1 MiB. A
/// String's hash does the same. The URLs, the keys and the proxy settings are the calling program's own, and are compared
/// as Strings.
func sameBytes(_ a: String, _ b: String) -> Bool {
  a.utf8.elementsEqual(b.utf8)
}

/// Whether two texts are the same bytes, or neither is there.
func sameBytes(_ a: String?, _ b: String?) -> Bool {
  switch (a, b) {
  case (nil, nil): true
  case (let a?, let b?): sameBytes(a, b)
  case (nil, _?), (_?, nil): false
  }
}

/// Whether two lists hold texts of the same bytes, one by one.
func sameBytes(_ a: [String], _ b: [String]) -> Bool {
  a.elementsEqual(b) { sameBytes($0, $1) }
}

/// `bytes` with the ASCII letters among them in lowercase and every other byte as it is.
func asciiLowercased(_ bytes: some Sequence<UInt8>) -> [UInt8] {
  bytes.map { (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains($0) ? $0 + 32 : $0 }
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
