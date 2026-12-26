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
