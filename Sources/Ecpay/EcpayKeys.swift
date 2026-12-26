/// The HashKey and HashIV of ECPay's payment API, which sign a request, a callback and a reply. Printing or reflecting a
/// value never shows either. The invoice API has keys of its own: `EcpayInvoiceKeys`.
public struct EcpayPaymentKeys: Equatable, Sendable, CustomStringConvertible,
  CustomDebugStringConvertible, CustomReflectable
{
  let key: String
  let iv: String

  /// Throws where the HashKey or the HashIV is empty, or of a length that `EcpayInvoiceKeys` does not take either. These keys
  /// only sign, which a key of any length can: the check is there to find one that was cut short. The error names each part
  /// that is at fault and never its value.
  public init(key: String, iv: String) throws(EcpayInputError) {
    try checkKeys(family: "payment", key: key, iv: iv)
    self.key = key
    self.iv = iv
  }

  /// Keys of any length: the CheckMacValue vectors with keys of one letter are signed with them.
  init(uncheckedKey key: String, iv: String) {
    self.key = key
    self.iv = iv
  }

  public var description: String { "EcpayPaymentKeys(key: ***, iv: ***)" }
  public var debugDescription: String { description }
  public var customMirror: Mirror { Mirror(self, children: EmptyCollection()) }

  /// The `CheckMacValue` ECPay computes over `params` with these keys: what a program standing in for ECPay signs
  /// a reply or a callback with. A `CheckMacValue` among `params` is left out, and of a repeated name the last
  /// value is signed. To sign a request as a merchant, use `EcpayPaymentClient.checkMacValue(_:)`.
  public func checkMacValue(
    _ params: [(name: String, value: String)], encryptType: EcpayEncryptType
  ) -> String {
    checkMacValueFor(params: params, keys: self, encryptType: encryptType)
  }
}

/// The HashKey and HashIV of ECPay's B2C e-invoice API, which encrypt the `Data` of a request and a reply. Printing or
/// reflecting a value never shows either. The payment API has keys of its own: `EcpayPaymentKeys`.
public struct EcpayInvoiceKeys: Equatable, Sendable, CustomStringConvertible,
  CustomDebugStringConvertible, CustomReflectable
{
  let key: String
  let iv: String

  /// Throws where the HashKey or the HashIV is empty or of a length AES does not take. The error names each part that is
  /// at fault and never its value.
  public init(key: String, iv: String) throws(EcpayInputError) {
    try checkKeys(family: "invoice", key: key, iv: iv)
    self.key = key
    self.iv = iv
  }

  public var description: String { "EcpayInvoiceKeys(key: ***, iv: ***)" }
  public var debugDescription: String { description }
  public var customMirror: Mirror { Mirror(self, children: EmptyCollection()) }

  /// Encrypts `json`, the text of one JSON value, into the `Data` field of an invoice request or reply. The text
  /// is encrypted as given, so the member order and spacing it has are the ones ECPay reads. Text that is not JSON
  /// throws, and so does a failure of the encryption library.
  public func encryptData(json: String) throws(EcpayInputError) -> String {
    do {
      _ = try parseJSON(json.utf8)
    } catch {
      throw EcpayInputError(
        "the text to encrypt is not JSON (\(error)): give the text of one JSON value")
    }
    do {
      return try ecpayEncryptJSONText(json, keys: self)
    } catch {
      throw EcpayInputError(error.fault)
    }
  }

  /// Decrypts the `Data` field of an invoice request or reply into the JSON text it carries.
  ///
  /// Whatever is wrong with `ciphertext`, the error has one text. Which step failed is in its `stepForServerLog`, for this
  /// server's own log alone. The time the call takes still differs by the step that failed, and who measures that over many
  /// tries may learn what the text keeps from them. An endpoint that strangers can reach therefore makes sure who the sender
  /// is before it decrypts what they sent, and does not rely on the one text alone.
  public func decryptData(_ ciphertext: String) throws(EcpayUnreadableData) -> String {
    try ecpayDecryptJSON(ciphertext, keys: self).json
  }
}

/// Refuses a HashKey or a HashIV that is empty or of a length AES does not take, naming each that is. ECPay's payment keys
/// are held to the same lengths as its invoice keys, though no AES is done with them.
private func checkKeys(family: String, key: String, iv: String) throws(EcpayInputError) {
  var faults: [String] = []
  let parts = [
    (name: "HashKey", bytes: key.utf8.count, wanted: [16, 24, 32], words: "16, 24 or 32"),
    (name: "HashIV", bytes: iv.utf8.count, wanted: [16], words: "16"),
  ]
  for part in parts where !part.wanted.contains(part.bytes) {
    faults.append(
      part.bytes == 0
        ? "the \(family) \(part.name) is empty"
        : "the \(family) \(part.name) is \(part.bytes) bytes long and is to be \(part.words)")
  }
  guard faults.isEmpty else {
    throw EcpayInputError(
      "\(faults.joined(separator: ", and ")): copy it whole from ECPay's merchant console (廠商後台)")
  }
}
