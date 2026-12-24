/// A call of ECPay's by ECPay's own name of it, as an error says it.
public enum EcpayCall: String, Equatable, Sendable {
  /// `EcpayPaymentClient.queryTradeInfo`
  case queryTradeInfo = "QueryTradeInfo"
  /// `EcpayInvoiceClient.issueInvoice`
  case issue = "Issue"
  /// `EcpayInvoiceClient.voidInvoice`
  case invalid = "Invalid"
  /// `EcpayInvoiceClient.lookUpInvoice`
  case getIssue = "GetIssue"
}

/// What the clients and the keys throw. A program tells one error from another by its case, never by its text, which is
/// for a person and changes. A case keeps the whole text ECPay answered with; `description` quotes it, escapes what is not
/// printable in it and cuts it at the length README.md says, so a hostile answer can neither forge a log line nor flood a
/// log.
public enum EcpayError: Error, Equatable, Sendable, CustomStringConvertible {
  /// What the program gave cannot be used; `call` is the call it was given to, nil where it was given to none (keys, a
  /// client, a form to sign).
  case validation(call: EcpayCall?, String)
  /// ECPay did the call's work or refused to, and says so with a `RtnCode` other than 1.
  case api(call: EcpayCall, code: Int64, message: String)
  case httpStatus(call: EcpayCall, status: Int, body: String)
  case httpStatusBodyReadFailed(call: EcpayCall, status: Int, reason: String)
  case responseTooLarge(call: EcpayCall, declaredLength: Int64?)
  /// ECPay refused an invoice request before it read its `Data`.
  case transCode(call: EcpayCall, code: Int64, message: String)
  case notAnEnvelope(call: EcpayCall, body: String)
  /// The `Data` of an invoice reply is not what ECPay's document says: `reason` names the member, and never its value.
  case unexpectedReply(call: EcpayCall, reason: String)
  /// A QueryTradeInfo reply whose `CheckMacValue` is missing, or is not the one of its fields under the payment keys of
  /// `merchantID`.
  case replyNotSigned(merchantID: String, hasCheckMacValue: Bool)
  /// A QueryTradeInfo reply ECPay signed, about another trade than the one asked for.
  case replyForAnotherTrade(asked: String, answered: String)
  /// A callback with two fields of the name `name`, `CheckMacValue` too: ECPay gives each name once.
  case callbackRepeatsField(name: String)
  /// A callback whose `CheckMacValue` is missing, or is not the one of its fields under the payment keys of `merchantID`:
  /// ECPay did not send it, or the keys are not that merchant's.
  case callbackNotSigned(merchantID: String, hasCheckMacValue: Bool)
  /// A form to sign whose `EncryptType` is there and is neither `0` nor `1`.
  case unsupportedEncryptType(String)
  case invalidCiphertextLength(Int)
  /// One error for every way the padding can be wrong: telling them apart would make a CBC padding oracle.
  case invalidPKCS7Padding
  case invalidBase64(String)
  case invalidDecryptedUTF8
  case invalidURLEscape(String)
  case invalidJSON(String)
  /// The encryption library failed on a request that is right.
  case cryptoFailure(String)
  case bodyReadFailed(call: EcpayCall, String)
  case transportUnreachable(call: EcpayCall, String)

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
    case .validation, .api, .responseTooLarge, .transCode, .notAnEnvelope, .unexpectedReply,
      .replyNotSigned, .replyForAnotherTrade, .callbackRepeatsField, .callbackNotSigned,
      .unsupportedEncryptType, .invalidCiphertextLength, .invalidPKCS7Padding, .invalidBase64,
      .invalidDecryptedUTF8, .invalidURLEscape, .invalidJSON, .cryptoFailure, .bodyReadFailed:
      false
    }
  }

  public static func == (a: Self, b: Self) -> Bool {
    let (a, b) = (a.parts, b.parts)
    return a.call == b.call && a.numbers == b.numbers && sameBytes(a.texts, b.texts)
  }

  /// All that tells one error from another: its call, its numbers, and its texts, of which the first is the name of its
  /// case.
  private var parts: (call: EcpayCall?, numbers: [Int64?], texts: [String]) {
    switch self {
    case .validation(let call, let message): (call, [], ["validation", message])
    case .api(let call, let code, let message): (call, [code], ["api", message])
    case .httpStatus(let call, let status, let body):
      (call, [Int64(status)], ["httpStatus", body])
    case .httpStatusBodyReadFailed(let call, let status, let reason):
      (call, [Int64(status)], ["httpStatusBodyReadFailed", reason])
    case .responseTooLarge(let call, let declared): (call, [declared], ["responseTooLarge"])
    case .transCode(let call, let code, let message): (call, [code], ["transCode", message])
    case .notAnEnvelope(let call, let body): (call, [], ["notAnEnvelope", body])
    case .unexpectedReply(let call, let reason): (call, [], ["unexpectedReply", reason])
    case .replyNotSigned(let merchantID, let hasCheckMacValue):
      (nil, [hasCheckMacValue ? 1 : 0], ["replyNotSigned", merchantID])
    case .replyForAnotherTrade(let asked, let answered):
      (nil, [], ["replyForAnotherTrade", asked, answered])
    case .callbackRepeatsField(let name): (nil, [], ["callbackRepeatsField", name])
    case .callbackNotSigned(let merchantID, let hasCheckMacValue):
      (nil, [hasCheckMacValue ? 1 : 0], ["callbackNotSigned", merchantID])
    case .unsupportedEncryptType(let type): (nil, [], ["unsupportedEncryptType", type])
    case .invalidCiphertextLength(let length): (nil, [Int64(length)], ["invalidCiphertextLength"])
    case .invalidPKCS7Padding: (nil, [], ["invalidPKCS7Padding"])
    case .invalidBase64(let reason): (nil, [], ["invalidBase64", reason])
    case .invalidDecryptedUTF8: (nil, [], ["invalidDecryptedUTF8"])
    case .invalidURLEscape(let escape): (nil, [], ["invalidURLEscape", escape])
    case .invalidJSON(let reason): (nil, [], ["invalidJSON", reason])
    case .cryptoFailure(let reason): (nil, [], ["cryptoFailure", reason])
    case .bodyReadFailed(let call, let reason): (call, [], ["bodyReadFailed", reason])
    case .transportUnreachable(let call, let reason): (call, [], ["transportUnreachable", reason])
    }
  }

  public var description: String {
    switch self {
    case .validation(let call, let message):
      "ecpay\(call.map { " " + $0.rawValue } ?? ""): \(message)"
    case .api(let call, let code, let message):
      "ecpay \(call.rawValue): ECPay refused it with RtnCode \(code) and says \(bodyExcerpt(message)): look to what that names"
    case .httpStatus(let call, let status, let body):
      "ecpay \(call.rawValue): the answer has HTTP status \(status), where 200 was wanted, and the body \(bodyExcerpt(body)): look to what that names"
    case .httpStatusBodyReadFailed(let call, let status, let reason):
      "ecpay \(call.rawValue): the answer has HTTP status \(status), where 200 was wanted, and its body could not be read: \(reason)"
    case .responseTooLarge(let call, let declared):
      "ecpay \(call.rawValue): the answer is \(overTheLimit(declared)), and no answer of ECPay's is: look to what answers at the base URL and to the proxy"
    case .transCode(let call, let code, let message):
      "ecpay \(call.rawValue): ECPay refused the request before it read its Data, with TransCode \(code), and says \(bodyExcerpt(message)): check the invoice HashKey and HashIV, the MerchantID and this machine's clock"
    case .notAnEnvelope(let call, let body):
      "ecpay \(call.rawValue): the answer is no envelope of ECPay's, which is a JSON object with a TransCode, but \(bodyExcerpt(body)): look to what answers at the base URL and to the proxy"
    case .unexpectedReply(let call, let reason):
      "ecpay \(call.rawValue): in the Data of ECPay's answer \(reason): ECPay's document says otherwise, so tell https://github.com/at-least/swift-ecpay"
    case .replyNotSigned(let merchantID, let hasCheckMacValue):
      "ecpay QueryTradeInfo: \(hasCheckMacValue ? "the CheckMacValue of ECPay's reply is not the one of its fields under the payment keys" : "ECPay's reply has no CheckMacValue"): check that the payment HashKey and HashIV are those of merchant \(merchantID)"
    case .replyForAnotherTrade(let asked, let answered):
      "ecpay QueryTradeInfo: ECPay's signed reply is about MerchantTradeNo \(bodyExcerpt(answered)), and \(bodyExcerpt(asked)) was asked about: take nothing from it and ask again"
    case .callbackRepeatsField(let name):
      "ecpay callback: the field \(bodyExcerpt(name)) comes more than once, and ECPay gives each name once: take it as forged and record nothing"
    case .callbackNotSigned(let merchantID, let hasCheckMacValue):
      "ecpay callback: \(hasCheckMacValue ? "the CheckMacValue is not the one of its fields under the payment keys" : "there is no CheckMacValue"): record nothing; it is forged, or, if ECPay sent it, check that the payment HashKey and HashIV are those of merchant \(merchantID)"
    case .unsupportedEncryptType(let n):
      "ecpay: the EncryptType of the form to sign is \(bodyExcerpt(n)): make it 1 for SHA-256 or 0 for MD5"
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
    case .cryptoFailure(let reason):
      "ecpay: the encryption library failed on a request that is right (\(reason)): tell https://github.com/at-least/swift-ecpay"
    case .bodyReadFailed(let call, let reason):
      "ecpay \(call.rawValue): the answer broke off: \(reason)"
    case .transportUnreachable(let call, let reason):
      "ecpay \(call.rawValue): \(reason)"
    }
  }
}

/// What is wrong with an answer of `declared` bytes, nil where it did not say how many.
func overTheLimit(_ declared: Int64?) -> String {
  "\(declared.map { "\($0) bytes long, " } ?? "")over the \(ecpayBodyLimit >> 20) MiB this package reads"
}

let ecpayBodyExcerptChars = 512

/// `body`, a text of ECPay's or of somebody else's, as every error writes one: in quotes, what is not printable escaped,
/// and cut at `ecpayBodyExcerptChars`.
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
