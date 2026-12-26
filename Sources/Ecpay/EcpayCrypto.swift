import Crypto
import CryptoExtras
import Foundation

/// The hash of a `CheckMacValue`, ECPay's `EncryptType`: `1` is SHA-256, `0` is MD5.
public enum EcpayEncryptType: Equatable, Sendable {
  case sha256
  case md5
}

/// The hash the `EncryptType` among `params` chooses: `1`, or none, is SHA-256, `0` MD5, and any other text is refused.
func parseEncryptType(
  from params: [(name: String, value: String)]
) throws(EcpayInputError) -> EcpayEncryptType {
  var chosen = EcpayEncryptType.sha256
  for param in params where sameBytes(param.name, "EncryptType") {
    if sameBytes(param.value, "1") {
      chosen = .sha256
    } else if sameBytes(param.value, "0") {
      chosen = .md5
    } else {
      throw EcpayInputError(
        "the EncryptType of the form to sign is \(bodyExcerpt(param.value)): make it 1 for SHA-256 or 0 for MD5"
      )
    }
  }
  return chosen
}

/// ECPay's `CheckMacValue` over `params` under `keys`, in uppercase hex.
func checkMacValueFor(
  params: [(name: String, value: String)],
  keys: EcpayPaymentKeys,
  encryptType: EcpayEncryptType = .sha256
) -> String {
  let preimage = checkMacValuePreimage(params: params, keys: keys)
  let data = Array(preimage.utf8)
  switch encryptType {
  case .sha256:
    let digest = SHA256.hash(data: data)
    return uppercaseHex(digest)
  case .md5:
    let digest = Insecure.MD5.hash(data: data)
    return uppercaseHex(digest)
  }
}

/// Whether `got` is the SHA-256 `CheckMacValue` of `params`, in either letter case. Never MD5: what ECPay sends
/// this package (a callback, a QueryTradeInfo reply) is signed with SHA-256, and a sender does not get to choose
/// a weaker hash by naming one.
func verifyMac(
  got: String,
  params: [(name: String, value: String)],
  keys: EcpayPaymentKeys
) -> Bool {
  guard !got.isEmpty else { return false }
  let want = checkMacValueFor(
    params: params, keys: keys, encryptType: .sha256)
  // Uppercase ASCII letters only: full Unicode uppercasing would expand ligatures such as U+FB00
  // ("ﬀ") into "FF" and accept a forged CheckMacValue.
  let gotASCIIUpper: [UInt8] = got.utf8.map { byte in
    (byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z")) ? (byte - 32) : byte
  }
  return constantTimeEqual(gotASCIIUpper, Array(want.utf8))
}

func checkMacValuePreimage(
  params: [(name: String, value: String)],
  keys: EcpayPaymentKeys
) -> String {
  var signed = lastValueOfEachName(params)
    .filter { !sameBytes($0.name, "CheckMacValue") }
    .map { (lower: $0.name.lowercased(), key: $0.name, value: $0.value) }
  signed.sort { a, b in
    if !sameBytes(a.lower, b.lower) {
      return a.lower.utf8.lexicographicallyPrecedes(b.lower.utf8)
    }
    // Names that differ only in case sort by their bytes, so one set of fields has one preimage.
    return a.key.utf8.lexicographicallyPrecedes(b.key.utf8)
  }
  var raw = "HashKey=" + keys.key + "&"
  for entry in signed {
    raw += entry.key + "=" + entry.value + "&"
  }
  raw += "HashIV=" + keys.iv
  return dotNetURLEncode(raw).lowercased()
}

/// The encryption library failed on a text and keys that are right. The `fault` is what an error of either kind says of it:
/// an `EcpayError` where a call was encrypting its request, an `EcpayInputError` where a program encrypts a text itself.
struct EncryptionFailure: Error {
  let reason: String

  var fault: String {
    "the encryption library failed on a request that is right (\(reason)): tell https://github.com/at-least/swift-ecpay"
  }
}

/// `plaintext` under AES-CBC with PKCS7 padding, as standard base64.
func ecpayAESEncrypt(
  plaintext: [UInt8], keys: EcpayInvoiceKeys
) throws(EncryptionFailure) -> String {
  let ciphertext: Data
  do {
    let ivValue = try AES._CBC.IV(ivBytes: keys.iv.utf8)
    ciphertext = try AES._CBC.encrypt(
      plaintext, using: SymmetricKey(data: Array(keys.key.utf8)), iv: ivValue)
  } catch {
    throw EncryptionFailure(reason: String(describing: error))
  }
  return ciphertext.base64EncodedString()
}

/// Reverses `ecpayAESEncrypt` into text.
func ecpayAESDecrypt(
  ciphertext: String, keys: EcpayInvoiceKeys
) throws(EcpayUnreadableData) -> String {
  guard let decoded = decodeStrictStandardBase64(ciphertext) else {
    throw EcpayUnreadableData(stepForServerLog: .base64)
  }
  guard !decoded.isEmpty && decoded.count % 16 == 0 else {
    throw EcpayUnreadableData(stepForServerLog: .length)
  }
  let plainData: Data
  do {
    let ivValue = try AES._CBC.IV(ivBytes: keys.iv.utf8)
    plainData = try AES._CBC.decrypt(
      decoded, using: SymmetricKey(data: Array(keys.key.utf8)), iv: ivValue, noPadding: true)
  } catch {
    throw EcpayUnreadableData(stepForServerLog: .cipher)
  }
  let plain = Array(plainData)
  let padByte = plain[plain.count - 1]
  let padLen = Int(padByte)
  guard padLen >= 1 && padLen <= 16 && padLen <= plain.count else {
    throw EcpayUnreadableData(stepForServerLog: .padding)
  }
  var diff: UInt8 = 0
  for byte in plain[(plain.count - padLen)...] {
    diff |= byte ^ padByte
  }
  guard diff == 0 else {
    throw EcpayUnreadableData(stepForServerLog: .padding)
  }
  guard let text = String(validating: plain[..<(plain.count - padLen)], as: UTF8.self) else {
    throw EcpayUnreadableData(stepForServerLog: .utf8)
  }
  return text
}

/// Encrypts JSON text into an invoice `Data` field: `phpURLEncode`, then AES.
func ecpayEncryptJSONText(
  _ json: String, keys: EcpayInvoiceKeys
) throws(EncryptionFailure) -> String {
  try ecpayAESEncrypt(plaintext: Array(phpURLEncode(json).utf8), keys: keys)
}

/// Decrypts an invoice `Data` field into the JSON text it carries and that text's value.
func ecpayDecryptJSON(
  _ ciphertext: String, keys: EcpayInvoiceKeys
) throws(EcpayUnreadableData) -> (json: String, value: JSONValue) {
  let decrypted = try ecpayAESDecrypt(ciphertext: ciphertext, keys: keys)
  let json: String
  do {
    json = try queryUnescapeStrict(decrypted)
  } catch {
    switch error {
    case .invalidEscape: throw EcpayUnreadableData(stepForServerLog: .urlEscape)
    case .invalidUTF8: throw EcpayUnreadableData(stepForServerLog: .utf8)
    }
  }
  do {
    return (json: json, value: try parseJSON(json.utf8))
  } catch {
    throw EcpayUnreadableData(stepForServerLog: .json)
  }
}

/// Standard base64 (RFC 4648) read strictly: a line break, whitespace, a byte outside the alphabet, missing padding, padding
/// that is not needed and unused trailing bits that are not zero are each refused, as nil. Foundation's decoder accepts the
/// last two, so what it read is encoded again and is to be the text that was given.
func decodeStrictStandardBase64(_ text: String) -> [UInt8]? {
  guard let decoded = Data(base64Encoded: text), sameBytes(decoded.base64EncodedString(), text)
  else { return nil }
  return Array(decoded)
}

private let upperHexDigits = Array("0123456789ABCDEF".utf8)

private func uppercaseHex(_ digest: some Sequence<UInt8>) -> String {
  var out: [UInt8] = []
  for byte in digest {
    out.append(upperHexDigits[Int(byte >> 4)])
    out.append(upperHexDigits[Int(byte & 0x0F)])
  }
  return String(decoding: out, as: UTF8.self)
}

func constantTimeEqual(_ a: [UInt8], _ b: [UInt8]) -> Bool {
  guard a.count == b.count else { return false }
  var diff: UInt8 = 0
  for i in a.indices {
    diff |= a[i] ^ b[i]
  }
  return diff == 0
}

/// `pairs` with each name once, where it first stands, and with the last value given to it. Two names are one where
/// their bytes are, and not as Swift compares a String, which takes two spellings of one accent as equal. The pairs may
/// be an unknown sender's, as many as they like, so a name is looked up once and never among all those before it.
func lastValueOfEachName(
  _ pairs: [(name: String, value: String)]
) -> [(name: String, value: String)] {
  var unique: [(name: String, value: String)] = []
  var indexOfName: [[UInt8]: Int] = [:]
  for pair in pairs {
    let name = Array(pair.name.utf8)
    if let index = indexOfName[name] {
      unique[index].value = pair.value
    } else {
      indexOfName[name] = unique.count
      unique.append(pair)
    }
  }
  return unique
}

func lastParamValue(_ name: String, in params: [(name: String, value: String)]) -> String? {
  for pair in params.reversed() where sameBytes(pair.name, name) {
    return pair.value
  }
  return nil
}
