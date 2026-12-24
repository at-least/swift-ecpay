let b2cInvoiceRevision = "3.0.0"

/// The decrypted `Data` of the envelope an invoice call is answered with:
/// `{"PlatformID":0,"MerchantID":2000132,"RpHeader":{"Timestamp":..,"RqID":"..","Revision":"3.0.0"},"TransCode":1,"TransMsg":"Success","Data":".."}`
/// as stage sends it, the two IDs as numbers. A body that is no envelope (not an object, an HTML error page,
/// `{}`: anything without a whole-number `TransCode`) throws `.notAnEnvelope`, never read as `TransCode` 0. Nothing reads
/// `RpHeader`, the IDs or, beside a `TransCode` of 1, `TransMsg`, so that none of them makes an answer unreadable; a
/// `TransCode` other than 1 throws `.transCode` before `Data` is looked at.
///
/// Stage answers what it refuses before reading `Data` (a `Timestamp` more than ten minutes off: `TransCode`
/// 104; `Data` it cannot decrypt: 110) with status 500 and this envelope as the body, so those reach the caller
/// as `.httpStatus` with the envelope in its text, not as `.transCode`.
func decodeEnvelope(
  body: String, of call: EcpayCall, keys: EcpayInvoiceKeys
) throws(EcpayError) -> JSONValue {
  guard let envelope = parseEnvelope(body) else {
    throw .notAnEnvelope(call: call, body: body)
  }
  guard envelope.transCode == 1 else {
    throw .transCode(call: call, code: envelope.transCode, message: envelope.transMsg)
  }
  return try ecpayDecryptJSON(envelope.data, of: call, keys: keys).value
}

/// A message of ECPay's as text: a string's content, nothing for null, and any other JSON as it is written. What it says is
/// for a person, so that an answer is not thrown away for the kind of it.
func textOfMessage(_ message: JSONValue) -> String {
  switch message {
  case .string(let content): content
  case .null: ""
  case .bool, .number, .array, .object: String(decoding: message.bytes(), as: UTF8.self)
  }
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
  let transMsg = root.member("TransMsg").map(textOfMessage) ?? ""
  let data: String
  switch root.member("Data") {
  case nil, .null:
    data = ""
  case .string(let s):
    data = s
  default:
    return nil
  }
  return ParsedEnvelope(transCode: transCode, transMsg: transMsg, data: data)
}
