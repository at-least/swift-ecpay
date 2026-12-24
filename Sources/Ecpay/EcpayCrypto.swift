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
) throws(EcpayError) -> EcpayEncryptType {
  var chosen = EcpayEncryptType.sha256
  for param in params where sameBytes(param.name, "EncryptType") {
    if sameBytes(param.value, "1") {
      chosen = .sha256
    } else if sameBytes(param.value, "0") {
      chosen = .md5
    } else {
      throw .unsupportedEncryptType(param.value)
    }
  }
  return chosen
}

/// ECPay's `CheckMacValue` over `params` under `hashKey` and `hashIV`, in uppercase hex.
func checkMacValueFor(
  params: [(name: String, value: String)],
  hashKey: String,
  hashIV: String,
  encryptType: EcpayEncryptType = .sha256
) -> String {
  let preimage = checkMacValuePreimage(params: params, hashKey: hashKey, hashIV: hashIV)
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
  hashKey: String,
  hashIV: String
) -> Bool {
  guard !got.isEmpty else { return false }
  let want = checkMacValueFor(
    params: params, hashKey: hashKey, hashIV: hashIV, encryptType: .sha256)
  // Uppercase ASCII letters only: full Unicode uppercasing would expand ligatures such as U+FB00
  // ("ﬀ") into "FF" and accept a forged CheckMacValue.
  let gotASCIIUpper: [UInt8] = got.utf8.map { byte in
    (byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z")) ? (byte - 32) : byte
  }
  return constantTimeEqual(gotASCIIUpper, Array(want.utf8))
}

func checkMacValuePreimage(
  params: [(name: String, value: String)],
  hashKey: String,
  hashIV: String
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
  var raw = "HashKey=" + hashKey + "&"
  for entry in signed {
    raw += entry.key + "=" + entry.value + "&"
  }
  raw += "HashIV=" + hashIV
  return dotNetURLEncode(raw).lowercased()
}

/// `plaintext` under AES-CBC with PKCS7 padding, as standard base64.
func ecpayAESEncrypt(
  plaintext: [UInt8], key: [UInt8], iv: [UInt8]
) throws(EcpayError) -> String {
  guard key.count == 16 || key.count == 24 || key.count == 32 else {
    throw .aesKeySize(key.count)
  }
  guard iv.count == 16 else {
    throw .invalidIVLength(got: iv.count, want: 16)
  }
  let padLen = 16 - (plaintext.count % 16)
  var padded = plaintext
  padded.append(contentsOf: repeatElement(UInt8(padLen), count: padLen))
  let ciphertext: Data
  do {
    let ivValue = try AES._CBC.IV(ivBytes: iv)
    ciphertext = try AES._CBC.encrypt(
      padded, using: SymmetricKey(data: key), iv: ivValue, noPadding: true)
  } catch {
    throw .cryptoFailure(String(describing: error))
  }
  return ciphertext.base64EncodedString()
}

/// Reverses `ecpayAESEncrypt` into text. The checks run in this order, and the first to fail is the one
/// reported: base64, key size, ciphertext length, IV length, padding, UTF-8.
func ecpayAESDecrypt(
  ciphertext: String, key: [UInt8], iv: [UInt8]
) throws(EcpayError) -> String {
  let decoded = try decodeStrictStandardBase64(ciphertext)
  guard key.count == 16 || key.count == 24 || key.count == 32 else {
    throw .aesKeySize(key.count)
  }
  guard !decoded.isEmpty && decoded.count % 16 == 0 else {
    throw .invalidCiphertextLength(decoded.count)
  }
  guard iv.count == 16 else {
    throw .invalidIVLength(got: iv.count, want: 16)
  }
  let plainData: Data
  do {
    let ivValue = try AES._CBC.IV(ivBytes: iv)
    plainData = try AES._CBC.decrypt(
      decoded, using: SymmetricKey(data: key), iv: ivValue, noPadding: true)
  } catch {
    throw .cryptoFailure(String(describing: error))
  }
  let plain = Array(plainData)
  let padByte = plain[plain.count - 1]
  let padLen = Int(padByte)
  guard padLen >= 1 && padLen <= 16 && padLen <= plain.count else {
    throw .invalidPKCS7Padding
  }
  var diff: UInt8 = 0
  for byte in plain[(plain.count - padLen)...] {
    diff |= byte ^ padByte
  }
  guard diff == 0 else {
    throw .invalidPKCS7Padding
  }
  let unpadded = Array(plain[..<(plain.count - padLen)])
  guard isValidUTF8(unpadded) else {
    throw .invalidDecryptedUTF8
  }
  return String(decoding: unpadded, as: UTF8.self)
}

/// Encrypts JSON text into an invoice `Data` field: `phpURLEncode`, then AES.
func ecpayEncryptJSONText(
  _ json: String, key: [UInt8], iv: [UInt8]
) throws(EcpayError) -> String {
  try ecpayAESEncrypt(plaintext: Array(phpURLEncode(json).utf8), key: key, iv: iv)
}

/// Decrypts an invoice `Data` field into the JSON text it carries and that text's value.
func ecpayDecryptJSON(
  _ ciphertext: String, key: [UInt8], iv: [UInt8]
) throws(EcpayError) -> (json: String, value: JSONValue) {
  let decrypted = try ecpayAESDecrypt(ciphertext: ciphertext, key: key, iv: iv)
  let unescaped: String
  do {
    unescaped = try queryUnescapeStrict(decrypted)
  } catch {
    switch error {
    case .invalidEscape(let escape):
      throw .invalidURLEscape(escape)
    case .invalidUTF8:
      throw .invalidJSON("invalid UTF-8 in unescaped query")
    }
  }
  do {
    return (json: unescaped, value: try parseJSON(unescaped.utf8))
  } catch {
    throw .invalidJSON(String(describing: error))
  }
}

/// Standard base64 (RFC 4648) read strictly: a line break, whitespace, a byte outside the alphabet, missing
/// padding and unused trailing bits that are not zero are each refused. Foundation's decoder accepts the last.
func decodeStrictStandardBase64(_ text: String) throws(EcpayError) -> [UInt8] {
  let bytes = Array(text.utf8)
  for byte in bytes where byte == UInt8(ascii: "\r") || byte == UInt8(ascii: "\n") {
    throw .invalidBase64("line break in input")
  }
  if bytes.isEmpty { return [] }
  guard bytes.count % 4 == 0 else {
    throw .invalidBase64("length \(bytes.count) is not a multiple of 4")
  }
  var out: [UInt8] = []
  out.reserveCapacity((bytes.count / 4) * 3)
  var i = 0
  while i < bytes.count {
    let b0 = bytes[i]
    let b1 = bytes[i + 1]
    let b2 = bytes[i + 2]
    let b3 = bytes[i + 3]
    let isLastQuantum = (i + 4 == bytes.count)
    guard let v0 = base64Value(b0), let v1 = base64Value(b1) else {
      throw .invalidBase64("illegal character at byte \(i)")
    }
    if b2 == UInt8(ascii: "=") {
      guard isLastQuantum && b3 == UInt8(ascii: "=") else {
        throw .invalidBase64("misplaced padding at byte \(i + 2)")
      }
      guard (v1 & 0x0F) == 0 else {
        throw .invalidBase64("non-zero trailing bits before ==")
      }
      out.append((v0 << 2) | (v1 >> 4))
    } else if b3 == UInt8(ascii: "=") {
      guard isLastQuantum, let v2 = base64Value(b2) else {
        throw .invalidBase64("illegal padding at byte \(i + 3)")
      }
      guard (v2 & 0x03) == 0 else {
        throw .invalidBase64("non-zero trailing bits before =")
      }
      out.append((v0 << 2) | (v1 >> 4))
      out.append(((v1 & 0x0F) << 4) | (v2 >> 2))
    } else {
      guard let v2 = base64Value(b2), let v3 = base64Value(b3) else {
        throw .invalidBase64("illegal character at byte \(i + 2)")
      }
      out.append((v0 << 2) | (v1 >> 4))
      out.append(((v1 & 0x0F) << 4) | (v2 >> 2))
      out.append(((v2 & 0x03) << 6) | v3)
    }
    i += 4
  }
  return out
}

private func base64Value(_ byte: UInt8) -> UInt8? {
  switch byte {
  case UInt8(ascii: "A")...UInt8(ascii: "Z"): byte - UInt8(ascii: "A")
  case UInt8(ascii: "a")...UInt8(ascii: "z"): byte - UInt8(ascii: "a") + 26
  case UInt8(ascii: "0")...UInt8(ascii: "9"): byte - UInt8(ascii: "0") + 52
  case UInt8(ascii: "+"): 62
  case UInt8(ascii: "/"): 63
  default: nil
  }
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
