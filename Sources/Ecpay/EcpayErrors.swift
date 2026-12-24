public enum EcpayService: String, Equatable, Sendable {
  case payment
  case invoice
}

/// What the clients and the keys throw. A case keeps the whole text ECPay answered with; `description`
/// escapes its control characters and cuts it at the length README.md says, so a hostile answer can
/// neither forge a log line nor flood a log.
public enum EcpayError: Error, Equatable, Sendable, CustomStringConvertible {
  case validation(String)
  case api(code: Int64, message: String)
  case httpStatus(service: EcpayService, status: Int, body: String)
  case httpStatusBodyReadFailed(service: EcpayService, status: Int, reason: String)
  case responseTooLarge(declaredLength: Int64?)
  case transCode(code: Int64, message: String)
  case notAnEnvelope(body: String)
  case checkMacValueMismatch
  /// A QueryTradeInfo reply ECPay signed, about another trade than the one asked for.
  case replyForAnotherTrade(asked: String, answered: String)
  /// A callback with two fields of the name `name`, `CheckMacValue` too: ECPay gives each name once.
  case callbackRepeatsField(name: String)
  /// A callback whose `CheckMacValue` is missing, or is not the one of its fields under the payment keys of `merchantID`:
  /// ECPay did not send it, or the keys are not that merchant's.
  case callbackNotSigned(merchantID: String, hasCheckMacValue: Bool)
  /// A form to sign whose `EncryptType` is there and is neither `0` nor `1`.
  case unsupportedEncryptType(String)
  case aesKeySize(Int)
  case invalidIVLength(got: Int, want: Int)
  case invalidCiphertextLength(Int)
  /// One error for every way the padding can be wrong: telling them apart would make a CBC padding oracle.
  case invalidPKCS7Padding
  case invalidBase64(String)
  case invalidDecryptedUTF8
  case invalidURLEscape(String)
  case invalidJSON(String)
  case invalidWireFloat(String)
  case cryptoFailure(String)
  case bodyReadFailed(String)
  case transportUnreachable(String)

  /// Whether no HTTP status arrived: the network failed, the request timed out, or the proxy setting cannot be
  /// used.
  public var isTransportUnreachable: Bool {
    if case .transportUnreachable = self { return true }
    return false
  }

  /// Whether ECPay could not be reached or answered with a status outside 2xx.
  public var isConnectivityFailure: Bool {
    switch self {
    case .transportUnreachable, .httpStatus, .httpStatusBodyReadFailed:
      true
    case .validation, .api, .responseTooLarge, .transCode, .notAnEnvelope,
      .checkMacValueMismatch, .replyForAnotherTrade, .callbackRepeatsField, .callbackNotSigned,
      .unsupportedEncryptType, .aesKeySize,
      .invalidIVLength,
      .invalidCiphertextLength, .invalidPKCS7Padding, .invalidBase64, .invalidDecryptedUTF8,
      .invalidURLEscape, .invalidJSON, .invalidWireFloat, .cryptoFailure, .bodyReadFailed:
      false
    }
  }

  public static func == (a: Self, b: Self) -> Bool {
    let (a, b) = (a.parts, b.parts)
    return a.numbers == b.numbers && sameBytes(a.texts, b.texts)
  }

  /// All that tells one error from another: its numbers, and its texts, of which the first is the name of its case.
  private var parts: (numbers: [Int64?], texts: [String]) {
    switch self {
    case .validation(let message): ([], ["validation", message])
    case .api(let code, let message): ([code], ["api", message])
    case .httpStatus(let service, let status, let body):
      ([Int64(status)], ["httpStatus", service.rawValue, body])
    case .httpStatusBodyReadFailed(let service, let status, let reason):
      ([Int64(status)], ["httpStatusBodyReadFailed", service.rawValue, reason])
    case .responseTooLarge(let declared): ([declared], ["responseTooLarge"])
    case .transCode(let code, let message): ([code], ["transCode", message])
    case .notAnEnvelope(let body): ([], ["notAnEnvelope", body])
    case .checkMacValueMismatch: ([], ["checkMacValueMismatch"])
    case .replyForAnotherTrade(let asked, let answered):
      ([], ["replyForAnotherTrade", asked, answered])
    case .callbackRepeatsField(let name): ([], ["callbackRepeatsField", name])
    case .callbackNotSigned(let merchantID, let hasCheckMacValue):
      ([hasCheckMacValue ? 1 : 0], ["callbackNotSigned", merchantID])
    case .unsupportedEncryptType(let type): ([], ["unsupportedEncryptType", type])
    case .aesKeySize(let size): ([Int64(size)], ["aesKeySize"])
    case .invalidIVLength(let got, let want): ([Int64(got), Int64(want)], ["invalidIVLength"])
    case .invalidCiphertextLength(let length): ([Int64(length)], ["invalidCiphertextLength"])
    case .invalidPKCS7Padding: ([], ["invalidPKCS7Padding"])
    case .invalidBase64(let reason): ([], ["invalidBase64", reason])
    case .invalidDecryptedUTF8: ([], ["invalidDecryptedUTF8"])
    case .invalidURLEscape(let escape): ([], ["invalidURLEscape", escape])
    case .invalidJSON(let reason): ([], ["invalidJSON", reason])
    case .invalidWireFloat(let reason): ([], ["invalidWireFloat", reason])
    case .cryptoFailure(let reason): ([], ["cryptoFailure", reason])
    case .bodyReadFailed(let reason): ([], ["bodyReadFailed", reason])
    case .transportUnreachable(let reason): ([], ["transportUnreachable", reason])
    }
  }

  public var description: String {
    switch self {
    case .validation(let message):
      "ecpay: \(message)"
    case .api(let code, let message):
      "ecpay: RtnCode=\(code), RtnMsg=\"\(truncateForDisplay(message))\""
    case .httpStatus(let service, let status, let body):
      "ecpay \(service.rawValue) API error: status=\(status) body=\(truncateForDisplay(body))"
    case .httpStatusBodyReadFailed(let service, let status, let reason):
      "ecpay \(service.rawValue) API error: status=\(status) (body read failed: \(reason))"
    case .responseTooLarge(let declared):
      if let declared {
        "ecpay: response body exceeds the \(ecpayBodyLimit >> 20) MiB safety limit (\(declared) bytes)"
      } else {
        "ecpay: response body exceeds the \(ecpayBodyLimit >> 20) MiB safety limit"
      }
    case .transCode(let code, let message):
      "ecpay TransCode error: code=\(code) msg=\(truncateForDisplay(message))"
    case .notAnEnvelope(let body):
      "ecpay: body is not an AES-JSON envelope: \(bodyExcerpt(body))"
    case .checkMacValueMismatch:
      "ecpay: CheckMacValue is error!"
    case .replyForAnotherTrade(let asked, let answered):
      "ecpay: asked about MerchantTradeNo \(bodyExcerpt(asked)), the signed reply is about \(bodyExcerpt(answered))"
    case .callbackRepeatsField(let name):
      "ecpay callback: the field \(bodyExcerpt(name)) comes more than once, and ECPay gives each name once: take it as forged and record nothing"
    case .callbackNotSigned(let merchantID, let hasCheckMacValue):
      "ecpay callback: \(hasCheckMacValue ? "the CheckMacValue is not the one of its fields under the payment keys" : "there is no CheckMacValue"): record nothing; it is forged, or, if ECPay sent it, check that the payment HashKey and HashIV are those of merchant \(merchantID)"
    case .unsupportedEncryptType(let n):
      "ecpay: the EncryptType of the form to sign is \(bodyExcerpt(n)): make it 1 for SHA-256 or 0 for MD5"
    case .aesKeySize(let size):
      "crypto/aes: invalid key size \(size)"
    case .invalidIVLength(let got, let want):
      "invalid IV length: \(got) (must be \(want))"
    case .invalidCiphertextLength(let length):
      "invalid ciphertext length: \(length)"
    case .invalidPKCS7Padding:
      "invalid PKCS7 padding"
    case .invalidBase64(let reason):
      "illegal base64 data: \(reason)"
    case .invalidDecryptedUTF8:
      "decrypted payload is not UTF-8"
    case .invalidURLEscape(let escape):
      "invalid URL escape \(quotedAndEscaped(escape))"
    case .invalidJSON(let reason):
      reason
    case .invalidWireFloat(let reason):
      reason
    case .cryptoFailure(let reason):
      "ecpay crypto failure: \(reason)"
    case .bodyReadFailed(let reason):
      reason
    case .transportUnreachable(let reason):
      reason
    }
  }
}

let ecpayBodyExcerptChars = 512

func truncateForDisplay(_ body: String) -> String {
  var head = ""
  var count = 0
  for scalar in body.unicodeScalars {
    if count >= ecpayBodyExcerptChars {
      return "\(head)… (truncated; \(body.utf8.count) bytes total)"
    }
    if scalar.properties.generalCategory == .control {
      head.append(backslashEscape(scalar))
    } else {
      head.unicodeScalars.append(scalar)
    }
    count += 1
  }
  return head
}

func bodyExcerpt(_ body: String) -> String {
  var count = 0
  var index = body.unicodeScalars.startIndex
  while index < body.unicodeScalars.endIndex {
    if count == ecpayBodyExcerptChars {
      let prefix = String(body.unicodeScalars[..<index])
      return "\(quotedAndEscaped(prefix))… (\(body.utf8.count) bytes total)"
    }
    count += 1
    index = body.unicodeScalars.index(after: index)
  }
  return quotedAndEscaped(body)
}

func backslashEscape(_ scalar: Unicode.Scalar) -> String {
  switch scalar.value {
  case 0x09: return #"\t"#
  case 0x0D: return #"\r"#
  case 0x0A: return #"\n"#
  case 0x00: return #"\0"#
  case 0x5C: return #"\\"#
  case 0x22: return #"\""#
  default:
    return #"\u{"# + String(scalar.value, radix: 16, uppercase: false) + "}"
  }
}

func quotedAndEscaped(_ text: String) -> String {
  var out = "\""
  for scalar in text.unicodeScalars {
    switch scalar.value {
    case 0x09, 0x0D, 0x0A, 0x00, 0x5C, 0x22:
      out.append(backslashEscape(scalar))
    default:
      if !isPrintable(scalar) {
        out.append(backslashEscape(scalar))
      } else {
        out.unicodeScalars.append(scalar)
      }
    }
  }
  out.append("\"")
  return out
}

private func isPrintable(_ scalar: Unicode.Scalar) -> Bool {
  if scalar.value == 0x20 { return true }
  switch scalar.properties.generalCategory {
  case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
    .spacingMark,
    .decimalNumber, .letterNumber, .otherNumber,
    .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
    .initialPunctuation, .finalPunctuation, .otherPunctuation,
    .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol:
    return true
  case .nonspacingMark, .enclosingMark,
    .spaceSeparator, .lineSeparator, .paragraphSeparator,
    .control, .format, .surrogate, .privateUse, .unassigned:
    return false
  @unknown default:
    return false
  }
}
