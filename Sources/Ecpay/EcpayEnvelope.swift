let b2cInvoiceRevision = "3.0.0"

/// The decrypted `Data` of the envelope an invoice call is answered with:
/// `{"PlatformID":0,"MerchantID":2000132,"RpHeader":{"Timestamp":..,"RqID":"..","Revision":"3.0.0"},"TransCode":1,"TransMsg":"Success","Data":".."}`
/// as stage sends it, the two IDs as numbers. A body that is no envelope (not an object, an HTML error page,
/// `{}`: anything without a whole-number `TransCode`) throws `.notAnEnvelope`, never read as `TransCode` 0. Nothing reads
/// `RpHeader`, the IDs or, beside a `TransCode` of 1, `TransMsg`, so that none of them makes an answer unreadable; a
/// `TransCode` other than 1 throws `.transCode` before `Data` is looked at, whatever that is.
func decodeEnvelope(
  body: String, of call: EcpayCall, keys: EcpayInvoiceKeys
) throws(EcpayError) -> JSONValue {
  guard let envelope = parseEnvelope(body) else {
    throw .notAnEnvelope(call: call, body: body)
  }
  guard envelope.transCode == 1 else {
    throw .transCode(call: call, code: envelope.transCode, message: envelope.transMsg)
  }
  let data: String
  switch envelope.data {
  case nil, .null: data = ""
  case .string(let text): data = text
  case .some: throw .notAnEnvelope(call: call, body: body)
  }
  return try ecpayDecryptJSON(data, of: call, keys: keys).value
}

/// The `TransCode`s by which ECPay refuses a request before it reads it: 104 for a `Timestamp` more than ten minutes off,
/// 110 for `Data` it cannot decrypt. No other `TransCode` is known to say that nothing was read.
let transCodesOfARequestNotRead: Set<Int64> = [104, 110]

/// ECPay's refusal of a request to `call` that it did not read, where `body`, that of an answer with a status other than
/// 2xx, says so; nil where it does not, and ECPay may have done what the request asks. Stage sends it so, with status 500
/// and the envelope as the body.
func refusalBeforeReading(_ body: String, of call: EcpayCall) -> EcpayError? {
  guard let envelope = parseEnvelope(body),
    transCodesOfARequestNotRead.contains(envelope.transCode)
  else { return nil }
  return .transCode(call: call, code: envelope.transCode, message: envelope.transMsg)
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
  var data: JSONValue?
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
  return ParsedEnvelope(
    transCode: transCode, transMsg: root.member("TransMsg").map(textOfMessage) ?? "",
    data: root.member("Data"))
}
