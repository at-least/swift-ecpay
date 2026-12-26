enum FloatFormatError: Error, Equatable {
  case nonFinite
  case outOfFixedRange
}

/// The most decimals ECPay takes of an item's number, by its document of `Issue` (https://developers.ecpay.com.tw/7896/).
private let mostDecimals = 7

/// A quantity or an amount of an invoice item as its JSON number: the shortest digits that read back as `value`, rounded to
/// `mostDecimals` decimals, half away from zero, and always with a fraction (`100.0`). It is those digits that are rounded
/// and not the Double, whose value is a little beside what they say: `1.1 * 3` is `3.3000000000000003` and is written `3.3`.
/// A value that is not finite, or whose decimal exponent before the rounding is outside `-5...15`, is refused.
func ecpayWireFloat(_ value: Double) throws(FloatFormatError) -> String {
  guard value.isFinite else { throw .nonFinite }
  let parts = decimalParts(of: value)
  guard (-5...15).contains(parts.exponent) else { throw .outOfFixedRange }
  return formatFixed(rounded(parts))
}

private struct DecimalParts {
  var negative: Bool
  var isZero: Bool
  /// Shortest round-trip significant ASCII digits, with no leading or trailing zeros (except `"0"` for zero).
  var digits: [UInt8]
  /// Base-10 exponent of `digits[0]` (so `value = (-1)^negative * d0.d1... * 10^exponent`).
  var exponent: Int
}

private func decimalParts(of value: Double) -> DecimalParts {
  let negative = value.sign == .minus
  if value == 0 {
    return DecimalParts(negative: negative, isZero: true, digits: [UInt8(ascii: "0")], exponent: 0)
  }
  let text = String(abs(value))
  let bytes = Array(text.utf8)
  let eIndex = bytes.firstIndex { $0 == UInt8(ascii: "e") || $0 == UInt8(ascii: "E") }
  let coeffSlice = eIndex.map { bytes[..<$0] } ?? bytes[...]
  let rawExponent: Int
  if let eIndex {
    let expText = String(decoding: bytes[bytes.index(after: eIndex)...], as: UTF8.self)
    guard let parsed = Int(expText) else {
      fatalError(
        "swift-ecpay cannot write a Double for ECPay: Swift describes it as \(text), and what follows the e, \"\(expText)\", is not the integer exponent that decimalParts(of:) in WireFloat.swift reads there"
      )
    }
    rawExponent = parsed
  } else {
    rawExponent = 0
  }

  var rawDigits: [UInt8] = []
  rawDigits.reserveCapacity(coeffSlice.count)
  var dotPosition: Int?
  for byte in coeffSlice {
    if byte == UInt8(ascii: ".") {
      dotPosition = rawDigits.count
    } else if byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9") {
      rawDigits.append(byte)
    }
  }
  let integerDigits = dotPosition ?? rawDigits.count
  guard let firstNonZero = rawDigits.firstIndex(where: { $0 != UInt8(ascii: "0") }),
    let lastNonZero = rawDigits.lastIndex(where: { $0 != UInt8(ascii: "0") })
  else {
    return DecimalParts(negative: negative, isZero: true, digits: [UInt8(ascii: "0")], exponent: 0)
  }
  let digits = Array(rawDigits[firstNonZero...lastNonZero])
  let exponent = rawExponent + (integerDigits - 1 - firstNonZero)
  return DecimalParts(negative: negative, isZero: false, digits: digits, exponent: exponent)
}

/// `parts` with no more than `mostDecimals` digits after the point, half away from zero. The exponent is -5 at least, so a
/// digit always stays that is not zero.
private func rounded(_ parts: DecimalParts) -> DecimalParts {
  let count = parts.exponent + 1 + mostDecimals
  guard count < parts.digits.count else { return parts }
  var rounded = parts
  rounded.digits = Array(parts.digits[..<count])
  if parts.digits[count] >= UInt8(ascii: "5") {
    while rounded.digits.last == UInt8(ascii: "9") { rounded.digits.removeLast() }
    if let last = rounded.digits.indices.last {
      rounded.digits[last] += 1
    } else {
      rounded.digits = [UInt8(ascii: "1")]
      rounded.exponent += 1
    }
  } else {
    while rounded.digits.last == UInt8(ascii: "0") { rounded.digits.removeLast() }
  }
  return rounded
}

private func formatFixed(_ parts: DecimalParts) -> String {
  if parts.isZero {
    return parts.negative ? "-0.0" : "0.0"
  }
  var out: [UInt8] = []
  if parts.negative { out.append(UInt8(ascii: "-")) }
  if parts.exponent < 0 {
    out.append(contentsOf: "0.".utf8)
    let leadingZeros = -parts.exponent - 1
    if leadingZeros > 0 {
      out.append(contentsOf: repeatElement(UInt8(ascii: "0"), count: leadingZeros))
    }
    out.append(contentsOf: parts.digits)
  } else if parts.exponent + 1 >= parts.digits.count {
    out.append(contentsOf: parts.digits)
    let trailingZeros = parts.exponent + 1 - parts.digits.count
    if trailingZeros > 0 {
      out.append(contentsOf: repeatElement(UInt8(ascii: "0"), count: trailingZeros))
    }
    out.append(contentsOf: ".0".utf8)
  } else {
    let split = parts.exponent + 1
    out.append(contentsOf: parts.digits[..<split])
    out.append(UInt8(ascii: "."))
    out.append(contentsOf: parts.digits[split...])
  }
  return String(decoding: out, as: UTF8.self)
}
