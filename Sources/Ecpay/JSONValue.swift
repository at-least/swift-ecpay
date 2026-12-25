/// A JSON number kept as its literal, so writing it back gives the same bytes. The literal is ASCII, for which `==` of
/// two Strings compares the bytes.
struct JSONNumber: Sendable, Equatable {
  let raw: String

  init(_ value: Int64) {
    raw = String(value)
  }

  init(unchecked raw: String) {
    self.raw = raw
  }

  /// Whether the literal is written with a fraction or an exponent (`1.0`, `1e3`), whatever its value.
  var hasFractionOrExponent: Bool {
    raw.utf8.contains {
      $0 == UInt8(ascii: ".") || $0 == UInt8(ascii: "e") || $0 == UInt8(ascii: "E")
    }
  }

  /// The number as a signed 64-bit integer: digits alone with an optional leading `-`. A literal that
  /// `hasFractionOrExponent` is nil, as is one outside Int64.
  var int64: Int64? {
    hasFractionOrExponent ? nil : Int64(raw)
  }

  /// The number as a Double, or nil when the literal is outside its range.
  var double: Double? {
    guard let value = Double(raw), value.isFinite else { return nil }
    return value
  }
}

/// JSON whose object members keep the order they were given: ECPay's published ciphertexts are over one member
/// order, and Foundation's encoder keeps none but sorted.
enum JSONValue: Sendable, Equatable {
  case null
  case bool(Bool)
  case number(JSONNumber)
  case string(String)
  case array([JSONValue])
  case object([Member])

  struct Member: Sendable, Equatable {
    var name: String
    var value: JSONValue

    init(_ name: String, _ value: JSONValue) {
      self.name = name
      self.value = value
    }

    static func == (a: Self, b: Self) -> Bool {
      sameBytes(a.name, b.name) && a.value == b.value
    }
  }

  static func == (a: Self, b: Self) -> Bool {
    switch (a, b) {
    case (.null, .null): true
    case (.bool(let a), .bool(let b)): a == b
    case (.number(let a), .number(let b)): a == b
    case (.string(let a), .string(let b)): sameBytes(a, b)
    case (.array(let a), .array(let b)): a == b
    case (.object(let a), .object(let b)): a == b
    case (.null, _), (.bool, _), (.number, _), (.string, _), (.array, _), (.object, _): false
    }
  }

  static func int(_ value: Int64) -> JSONValue {
    .number(JSONNumber(value))
  }

  /// The value's compact bytes. A string escapes only what JSON requires (`"`, `\` and the controls): `<`, `>`,
  /// `&` and every character above ASCII are written as they are.
  func bytes() -> [UInt8] {
    var out: [UInt8] = []
    write(into: &out)
    return out
  }

  /// The value of an object's last member named `name`; nil for no such member and for a value that is no object.
  func member(_ name: String) -> JSONValue? {
    guard case .object(let members) = self else { return nil }
    return members.last { sameBytes($0.name, name) }?.value
  }

  private func write(into out: inout [UInt8]) {
    switch self {
    case .null: out += Array("null".utf8)
    case .bool(let value): out += Array((value ? "true" : "false").utf8)
    case .number(let value): out += Array(value.raw.utf8)
    case .string(let value): writeString(value, into: &out)
    case .array(let elements):
      out.append(UInt8(ascii: "["))
      for (index, element) in elements.enumerated() {
        if index > 0 { out.append(UInt8(ascii: ",")) }
        element.write(into: &out)
      }
      out.append(UInt8(ascii: "]"))
    case .object(let members):
      out.append(UInt8(ascii: "{"))
      for (index, member) in members.enumerated() {
        if index > 0 { out.append(UInt8(ascii: ",")) }
        writeString(member.name, into: &out)
        out.append(UInt8(ascii: ":"))
        member.value.write(into: &out)
      }
      out.append(UInt8(ascii: "}"))
    }
  }
}

private let hexDigits = Array("0123456789abcdef".utf8)

private func writeString(_ value: String, into out: inout [UInt8]) {
  out.append(UInt8(ascii: "\""))
  for scalar in value.unicodeScalars {
    switch scalar {
    case "\"": out += Array("\\\"".utf8)
    case "\\": out += Array("\\\\".utf8)
    case "\u{08}": out += Array("\\b".utf8)
    case "\u{0C}": out += Array("\\f".utf8)
    case "\n": out += Array("\\n".utf8)
    case "\r": out += Array("\\r".utf8)
    case "\t": out += Array("\\t".utf8)
    default:
      if scalar.value < 0x20 {
        out += Array("\\u".utf8)
        for shift in [12, 8, 4, 0] {
          out.append(hexDigits[Int((scalar.value >> UInt32(shift)) & 0xF)])
        }
      } else {
        out += Array(String(scalar).utf8)
      }
    }
  }
  out.append(UInt8(ascii: "\""))
}
