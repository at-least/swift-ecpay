enum JSONReadError: Error, Equatable {
  case malformed
  case invalidUTF8
  case trailingContent
  case nestingTooDeep
}

/// Reads one JSON value from `bytes`, as ECPay's replies are read: a repeated member name is kept (looking a name
/// up gives its last value), a string that is not UTF-8 or holds an unpaired surrogate escape is refused, and
/// after the value only JSON whitespace may follow.
func parseJSON(_ bytes: some Collection<UInt8>) throws(JSONReadError) -> JSONValue {
  var parser = JSONParser(bytes: Array(bytes))
  return try parser.parseDocument()
}

/// The index after the RFC 8259 number that starts at `start`, or nil when none does.
private func consumeJSONNumber(_ bytes: [UInt8], from start: Int) -> Int? {
  var index = start
  if index < bytes.count && bytes[index] == UInt8(ascii: "-") {
    index += 1
  }
  guard index < bytes.count else { return nil }
  if bytes[index] == UInt8(ascii: "0") {
    index += 1
  } else if bytes[index] >= UInt8(ascii: "1") && bytes[index] <= UInt8(ascii: "9") {
    index += 1
    while index < bytes.count && isDigit(bytes[index]) {
      index += 1
    }
  } else {
    return nil
  }
  if index < bytes.count && bytes[index] == UInt8(ascii: ".") {
    index += 1
    guard index < bytes.count && isDigit(bytes[index]) else { return nil }
    while index < bytes.count && isDigit(bytes[index]) {
      index += 1
    }
  }
  if index < bytes.count && (bytes[index] == UInt8(ascii: "e") || bytes[index] == UInt8(ascii: "E"))
  {
    index += 1
    if index < bytes.count
      && (bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-"))
    {
      index += 1
    }
    guard index < bytes.count && isDigit(bytes[index]) else { return nil }
    while index < bytes.count && isDigit(bytes[index]) {
      index += 1
    }
  }
  return index
}

private func isDigit(_ byte: UInt8) -> Bool {
  byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9")
}

// ECPay's replies nest three deep. A value's writer, comparison and release recurse once per level, so one read
// thousands deep would end the process when it is used.
private let maxNestingDepth = 128

private struct JSONParser {
  let bytes: [UInt8]
  var index: Int = 0

  mutating func parseDocument() throws(JSONReadError) -> JSONValue {
    skipWhitespace()
    let value = try parseValue()
    skipWhitespace()
    if index < bytes.count { throw .trailingContent }
    return value
  }

  private mutating func skipWhitespace() {
    while index < bytes.count {
      switch bytes[index] {
      case UInt8(ascii: " "), UInt8(ascii: "\t"), UInt8(ascii: "\r"), UInt8(ascii: "\n"):
        index += 1
      default:
        return
      }
    }
  }

  /// A list or an object whose end is not read yet.
  private struct OpenContainer {
    var elements: [JSONValue] = []
    var members: [JSONValue.Member] = []
    /// The name of the object's member whose value is read next; nil in a list.
    var pendingKey: String?
  }

  private mutating func parseValue() throws(JSONReadError) -> JSONValue {
    var stack: [OpenContainer] = []
    var current: JSONValue

    parseNext: while true {
      guard index < bytes.count else { throw .malformed }
      switch bytes[index] {
      case UInt8(ascii: "n"):
        try consumeLiteral("null")
        current = .null
      case UInt8(ascii: "t"):
        try consumeLiteral("true")
        current = .bool(true)
      case UInt8(ascii: "f"):
        try consumeLiteral("false")
        current = .bool(false)
      case UInt8(ascii: "\""):
        current = .string(try parseString())
      case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"):
        current = .number(try parseNumber())
      case UInt8(ascii: "["):
        guard stack.count < maxNestingDepth else { throw .nestingTooDeep }
        index += 1
        skipWhitespace()
        guard index < bytes.count else { throw .malformed }
        guard bytes[index] == UInt8(ascii: "]") else {
          stack.append(OpenContainer())
          continue parseNext
        }
        index += 1
        current = .array([])
      case UInt8(ascii: "{"):
        guard stack.count < maxNestingDepth else { throw .nestingTooDeep }
        index += 1
        skipWhitespace()
        guard index < bytes.count else { throw .malformed }
        guard bytes[index] == UInt8(ascii: "}") else {
          stack.append(OpenContainer(pendingKey: try parseObjectKey()))
          continue parseNext
        }
        index += 1
        current = .object([])
      default:
        throw .malformed
      }

      // The value is appended where its container lies on the stack: a container taken off the stack into a variable can
      // be held twice, and each append then copies all that was read before it.
      while let top = stack.indices.last {
        if let key = stack[top].pendingKey {
          stack[top].members.append(.init(key, current))
          skipWhitespace()
          guard index < bytes.count else { throw .malformed }
          if bytes[index] == UInt8(ascii: "}") {
            index += 1
            current = .object(stack.removeLast().members)
          } else if bytes[index] == UInt8(ascii: ",") {
            index += 1
            skipWhitespace()
            stack[top].pendingKey = try parseObjectKey()
            continue parseNext
          } else {
            throw .malformed
          }
        } else {
          stack[top].elements.append(current)
          skipWhitespace()
          guard index < bytes.count else { throw .malformed }
          if bytes[index] == UInt8(ascii: "]") {
            index += 1
            current = .array(stack.removeLast().elements)
          } else if bytes[index] == UInt8(ascii: ",") {
            index += 1
            skipWhitespace()
            continue parseNext
          } else {
            throw .malformed
          }
        }
      }
      return current
    }
  }

  private mutating func parseObjectKey() throws(JSONReadError) -> String {
    guard index < bytes.count, bytes[index] == UInt8(ascii: "\"") else { throw .malformed }
    let key = try parseString()
    skipWhitespace()
    guard index < bytes.count, bytes[index] == UInt8(ascii: ":") else { throw .malformed }
    index += 1
    skipWhitespace()
    return key
  }

  private mutating func consumeLiteral(_ literal: StaticString) throws(JSONReadError) {
    let expected = Array(literal.description.utf8)
    guard index + expected.count <= bytes.count else { throw .malformed }
    for offset in 0..<expected.count where bytes[index + offset] != expected[offset] {
      throw .malformed
    }
    index += expected.count
  }

  private mutating func parseNumber() throws(JSONReadError) -> JSONNumber {
    guard let end = consumeJSONNumber(bytes, from: index) else { throw .malformed }
    let raw = String(decoding: bytes[index..<end], as: UTF8.self)
    index = end
    return JSONNumber(unchecked: raw)
  }

  private mutating func parseString() throws(JSONReadError) -> String {
    index += 1
    var out: [UInt8] = []
    while index < bytes.count {
      let byte = bytes[index]
      if byte == UInt8(ascii: "\"") {
        index += 1
        return String(decoding: out, as: UTF8.self)
      }
      if byte < 0x20 {
        throw .malformed
      }
      if byte == UInt8(ascii: "\\") {
        try parseEscape(into: &out)
        continue
      }
      if byte < 0x80 {
        out.append(byte)
        index += 1
        continue
      }
      guard let length = validUTF8SequenceLength(bytes, at: index) else {
        throw .invalidUTF8
      }
      out.append(contentsOf: bytes[index..<(index + length)])
      index += length
    }
    throw .malformed
  }

  private mutating func parseEscape(into out: inout [UInt8]) throws(JSONReadError) {
    index += 1
    guard index < bytes.count else { throw .malformed }
    switch bytes[index] {
    case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"):
      out.append(bytes[index])
      index += 1
    case UInt8(ascii: "b"):
      out.append(0x08)
      index += 1
    case UInt8(ascii: "f"):
      out.append(0x0C)
      index += 1
    case UInt8(ascii: "n"):
      out.append(0x0A)
      index += 1
    case UInt8(ascii: "r"):
      out.append(0x0D)
      index += 1
    case UInt8(ascii: "t"):
      out.append(0x09)
      index += 1
    case UInt8(ascii: "u"):
      index += 1
      let unit1 = try parseHex4()
      if isSurrogate(unit1) {
        guard isHighSurrogate(unit1), index + 6 <= bytes.count,
          bytes[index] == UInt8(ascii: "\\"), bytes[index + 1] == UInt8(ascii: "u"),
          let unit2 = peekHex4(at: index + 2), isLowSurrogate(unit2)
        else {
          throw .invalidUTF8
        }
        index += 6
        let codePoint = 0x10000 + ((UInt32(unit1 - 0xD800) << 10) | UInt32(unit2 - 0xDC00))
        appendUTF8Scalar(codePoint, into: &out)
      } else {
        appendUTF8Scalar(UInt32(unit1), into: &out)
      }
    default:
      throw .malformed
    }
  }

  private mutating func parseHex4() throws(JSONReadError) -> UInt16 {
    guard let value = peekHex4(at: index) else { throw .malformed }
    index += 4
    return value
  }

  private func peekHex4(at offset: Int) -> UInt16? {
    guard offset + 4 <= bytes.count else { return nil }
    var value: UInt16 = 0
    for i in 0..<4 {
      guard let nibble = unhexNibble(bytes[offset + i]) else { return nil }
      value = (value << 4) | UInt16(nibble)
    }
    return value
  }
}

private func isSurrogate(_ unit: UInt16) -> Bool {
  unit >= 0xD800 && unit <= 0xDFFF
}

private func isHighSurrogate(_ unit: UInt16) -> Bool {
  unit >= 0xD800 && unit <= 0xDBFF
}

private func isLowSurrogate(_ unit: UInt16) -> Bool {
  unit >= 0xDC00 && unit <= 0xDFFF
}

private func appendUTF8Scalar(_ value: UInt32, into out: inout [UInt8]) {
  guard let scalar = Unicode.Scalar(value) else {
    out.append(contentsOf: [0xEF, 0xBF, 0xBD])
    return
  }
  out.append(contentsOf: String(scalar).utf8)
}
