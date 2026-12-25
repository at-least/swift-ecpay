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
  do {
    return try ecpayDecryptJSON(data, keys: keys).value
  } catch {
    throw .dataUnreadable(call: call, error)
  }
}

/// The `TransCode`s by which ECPay refuses a request and does nothing of what it asks: 104 for a `Timestamp` more than ten
/// minutes off, and 110 for `Data` it does not take. That is `Data` it cannot decrypt, and also `Data` it decrypted with a
/// member it cannot read, which its message then names: stage answered an `InvoiceDate` of `20261225` with "The parameter
/// [Data] decrypt fail. InvoiceDate 格式錯誤" on 2026-12-25. No other `TransCode` is known to say that nothing was done.
let transCodesOfARefusal: Set<Int64> = [104, 110]

/// ECPay's refusal of a request to `call` by one of `transCodesOfARefusal`, where `body`, that of an answer with a status
/// other than 2xx, says so; nil where it does not, and ECPay may have done what the request asks. Stage sends it so, with
/// status 500 and the envelope as the body.
func refusalByTransCode(_ body: String, of call: EcpayCall) -> EcpayError? {
  guard let envelope = parseEnvelope(body),
    transCodesOfARefusal.contains(envelope.transCode)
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
