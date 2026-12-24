let b2cInvoiceRevision = "3.0.0"

/// The decrypted `Data` of the envelope an invoice call is answered with:
/// `{"PlatformID":0,"MerchantID":2000132,"RpHeader":{"Timestamp":..,"RqID":"..","Revision":"3.0.0"},"TransCode":1,"TransMsg":"Success","Data":".."}`
/// as stage sends it, the two IDs as numbers. A body that is no envelope (not an object, an HTML error page,
/// `{}`: anything without a whole-number `TransCode`) throws `.notAnEnvelope`, never read as `TransCode` 0; a
/// `TransCode` other than 1 throws `.transCode` before `Data` is looked at.
///
/// Stage answers what it refuses before reading `Data` (a `Timestamp` more than ten minutes off: `TransCode`
/// 104; `Data` it cannot decrypt: 110) with status 500 and this envelope as the body, so those reach the caller
/// as `.httpStatus` with the envelope in its text, not as `.transCode`.
func decodeEnvelope(
  body: String, key: [UInt8], iv: [UInt8]
) throws(EcpayError) -> JSONValue {
  guard let envelope = parseEnvelope(body) else {
    throw .notAnEnvelope(body: body)
  }
  guard envelope.transCode == 1 else {
    throw .transCode(code: envelope.transCode, message: envelope.transMsg)
  }
  return try ecpayDecryptJSON(envelope.data, key: key, iv: iv).value
}

private struct ParsedEnvelope {
  var transCode: Int64
  var transMsg: String
  var data: String
}

private func parseEnvelope(_ body: String) -> ParsedEnvelope? {
  let root: JSONValue
  do {
    root = try parseJSON(body.utf8)
  } catch {
    return nil
  }
  guard case .object = root else { return nil }
  guard case .number(let codeNumber) = root.member("TransCode"), let transCode = codeNumber.int64
  else {
    return nil
  }
  let transMsg: String
  switch root.member("TransMsg") {
  case nil, .null:
    transMsg = ""
  case .string(let s):
    transMsg = s
  default:
    return nil
  }
  let data: String
  switch root.member("Data") {
  case nil, .null:
    data = ""
  case .string(let s):
    data = s
  default:
    return nil
  }
  // ECPay answers with `RpHeader` (Timestamp, RqID, Revision), where a request carries `RqHeader`.
  if let header = root.member("RpHeader") {
    switch header {
    case .null:
      break
    case .object:
      if let ts = header.member("Timestamp") {
        switch ts {
        case .null: break
        case .number(let n):
          guard n.int64 != nil else { return nil }
        case .bool, .string, .array, .object:
          return nil
        }
      }
    case .bool, .number, .string, .array:
      return nil
    }
  }
  return ParsedEnvelope(transCode: transCode, transMsg: transMsg, data: data)
}
