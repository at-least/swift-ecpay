public import Foundation

/// A merchant's client for ECPay's All-in-One payment API, whole as it is made. Printing it never shows its keys. The
/// B2C e-invoice API has a client and keys of its own: `EcpayInvoiceClient`.
///
/// Requests to an `https://` URL go through the proxy that `HTTPS_PROXY` names in the environment the client is
/// made with, unless `NO_PROXY` names the host (each also in lowercase): only an `http://host:port` proxy without
/// credentials. A request to a loopback host is never proxied. An `HTTPS_PROXY` that is set and cannot be used
/// fails each request it covers instead of sending it directly.
public struct EcpayPaymentClient: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
  public let merchantID: String
  /// The platform (特約合作平台商) the merchant's requests are made through, nil for a merchant that calls for itself.
  public let platformID: String?
  public let urls: EcpayURLs
  let keys: EcpayPaymentKeys
  var sender: EcpaySender

  /// A client whose requests name `platformID`, where it is not nil, as a `PlatformID` field of QueryTradeInfo. A
  /// checkout form's own `PlatformID` is a field the caller signs. `environment` is the process's environment as the
  /// program's entry read it (`ProcessInfo.processInfo.environment`); only its proxy variables are used.
  public init(
    merchantID: String, platformID: String? = nil, keys: EcpayPaymentKeys, urls: EcpayURLs,
    environment: [String: String]
  ) throws(EcpayError) {
    try checkMerchant(merchantID, platformID: platformID)
    try ensureEcpayHTTPS(urls.payment)
    self.merchantID = merchantID
    self.platformID = platformID
    self.keys = keys
    self.urls = urls
    self.sender = EcpaySender(environment: environment)
  }

  public var description: String {
    "EcpayPaymentClient(merchantID: \(merchantID), platformID: \(platformID ?? "nil"), url: \(urls.payment), keys: \(keys))"
  }

  public var debugDescription: String { description }

  /// The URL a browser POSTs the signed All-in-One checkout form to.
  public var checkoutURL: String {
    joinEcpayURL(urls.payment, action: "AioCheckOut/V5")
  }

  /// The `CheckMacValue` of a payment request's `params`, signed as they are with the payment keys. `EncryptType` among
  /// them chooses the hash: `1`, or none, is SHA-256, `0` MD5, and any other is refused. So is a form whose `MerchantID`
  /// is missing or is not the client's own: it would be sent with a signature ECPay refuses.
  public func checkMacValue(_ params: [(name: String, value: String)]) throws(EcpayError) -> String
  {
    let merchants = params.filter { sameBytes($0.name, "MerchantID") }.map(\.value)
    guard !merchants.isEmpty else {
      throw .validation(
        call: nil,
        "the form to sign has no MerchantID: add the client's own, \(merchantID), to its fields")
    }
    for other in merchants where !sameBytes(other, merchantID) {
      throw .validation(
        call: nil,
        "the MerchantID of the form to sign is \(bodyExcerpt(other)): make it the client's own, \(merchantID), or sign with a client of that merchant"
      )
    }
    return keys.checkMacValue(params, encryptType: try parseEncryptType(from: params))
  }

  /// The fields of a callback ECPay POSTed (`ReturnURL`, `OrderResultURL`), once they are verified; `params` are the
  /// decoded fields of its body, and are not to be read themselves. The `CheckMacValue` is the SHA-256 one of the other
  /// fields under the payment keys: an `EncryptType` field is never obeyed, as a callback cannot choose MD5 for itself.
  ///
  /// Throws `.callbackRepeatsField` where a name comes twice, and `.callbackNotSigned` where the `CheckMacValue` is
  /// missing or another. That ECPay signed the fields does not say that they are about your order: compare the merchant,
  /// the trade and the amount with your own record.
  public func verifiedCallback(
    _ params: [(name: String, value: String)]
  ) throws(EcpayError) -> EcpayCallback {
    var names: Set<[UInt8]> = []
    for param in params where !names.insert(Array(param.name.utf8)).inserted {
      throw .callbackRepeatsField(name: param.name)
    }
    guard let got = lastParamValue("CheckMacValue", in: params) else {
      throw .callbackNotSigned(merchantID: merchantID, hasCheckMacValue: false)
    }
    guard verifyMac(got: got, params: params, hashKey: keys.key, hashIV: keys.iv) else {
      throw .callbackNotSigned(merchantID: merchantID, hasCheckMacValue: true)
    }
    return EcpayCallback(fields: params.filter { !sameBytes($0.name, "CheckMacValue") })
  }

  /// Asks ECPay for the state of the trade `merchantTradeNo`, sending `now` as the request's `TimeStamp`. The
  /// reply's `CheckMacValue` is verified with SHA-256 over the fields as received, whatever `EncryptType` the
  /// reply names; a reply that fails it throws `.replyNotSigned` and none of it is returned. A verified
  /// reply that names another `MerchantTradeNo` throws `.replyForAnotherTrade`; one that names none is returned.
  public func queryTradeInfo(
    merchantTradeNo: String, now: Date
  ) async throws(EcpayError) -> EcpayQueryTradeInfoOutput {
    guard !merchantTradeNo.isEmpty else {
      throw .validation(
        call: .queryTradeInfo,
        "the MerchantTradeNo is empty: give the one the trade was made with")
    }
    guard merchantTradeNo.unicodeScalars.count <= 20 else {
      throw .validation(
        call: .queryTradeInfo,
        "the MerchantTradeNo is \(merchantTradeNo.unicodeScalars.count) characters long, and ECPay takes 20 at most: give the one the trade was made with"
      )
    }
    var params: [(name: String, value: String)] = [
      (name: "MerchantID", value: merchantID),
      (name: "MerchantTradeNo", value: merchantTradeNo),
      (name: "TimeStamp", value: String(unixSeconds(now))),
    ]
    if let platformID {
      params.append((name: "PlatformID", value: platformID))
    }
    params.append((name: "CheckMacValue", value: try checkMacValue(params)))
    let url = try ensureEcpayHTTPS(joinEcpayURL(urls.payment, action: "QueryTradeInfo/V5"))
    let body = try await sender.send(
      call: .queryTradeInfo, body: Data(formEncoded(params).utf8),
      contentType: "application/x-www-form-urlencoded", to: url)
    return try tradeInfo(
      ofReply: decodeLossyUTF8(body), askedFor: merchantTradeNo, merchantID: merchantID, keys: keys)
  }
}

/// What `text`, which QueryTradeInfo answered about `merchantTradeNo`, says once `keys`, those of `merchantID`, verify it.
func tradeInfo(
  ofReply text: String, askedFor merchantTradeNo: String, merchantID: String, keys: EcpayPaymentKeys
) throws(EcpayError) -> EcpayQueryTradeInfoOutput {
  let reply = parseEcpayForm(text)
  guard let got = lastParamValue("CheckMacValue", in: reply) else {
    throw .replyNotSigned(merchantID: merchantID, hasCheckMacValue: false)
  }
  guard verifyMac(got: got, params: reply, hashKey: keys.key, hashIV: keys.iv) else {
    throw .replyNotSigned(merchantID: merchantID, hasCheckMacValue: true)
  }
  func field(_ name: String) -> String { lastParamValue(name, in: reply) ?? "" }
  let answered = field("MerchantTradeNo")
  guard answered.isEmpty || sameBytes(answered, merchantTradeNo) else {
    throw .replyForAnotherTrade(asked: merchantTradeNo, answered: answered)
  }
  return EcpayQueryTradeInfoOutput(
    merchantID: field("MerchantID"),
    merchantTradeNo: answered,
    storeID: field("StoreID"),
    tradeNo: field("TradeNo"),
    tradeAmt: field("TradeAmt"),
    paymentDate: field("PaymentDate"),
    paymentType: field("PaymentType"),
    handlingCharge: field("HandlingCharge"),
    paymentTypeChargeFee: field("PaymentTypeChargeFee"),
    tradeDate: field("TradeDate"),
    tradeStatus: field("TradeStatus"),
    customField1: field("CustomField1"),
    customField2: field("CustomField2"),
    customField3: field("CustomField3"),
    customField4: field("CustomField4"),
    fields: reply.filter { !sameBytes($0.name, "CheckMacValue") })
}

/// A callback whose fields `EcpayPaymentClient.verifiedCallback(_:)` verified.
public struct EcpayCallback: Sendable {
  /// Every field of the callback but its `CheckMacValue`, one for each name, in the order they were given.
  public let fields: [(name: String, value: String)]

  /// The value of the field `name`, nil when the callback has none. Names are compared by their bytes.
  public func field(_ name: String) -> String? {
    lastParamValue(name, in: fields)
  }
}

/// A QueryTradeInfo reply whose `CheckMacValue` verified.
public struct EcpayQueryTradeInfoOutput: Equatable, Sendable {
  public var merchantID: String
  public var merchantTradeNo: String
  public var storeID: String
  public var tradeNo: String
  public var tradeAmt: String
  /// `yyyy/MM/dd HH:mm:ss` in Taipei.
  public var paymentDate: String
  public var paymentType: String
  public var handlingCharge: String
  public var paymentTypeChargeFee: String
  /// `yyyy/MM/dd HH:mm:ss` in Taipei.
  public var tradeDate: String
  /// `"0"` not paid, or the bank has not answered ECPay yet, or a BNPL application is not decided; `"1"` paid; and
  /// ECPay's document adds `"10200095"` for a payment that failed and `"10200163"` for a refused BNPL application. For a
  /// `MerchantTradeNo` ECPay does not know, stage answers `"10200047"` with the request's own `MerchantID` and
  /// `MerchantTradeNo`, amounts of `0`, every date and `TradeNo` empty, and no `StoreID` or `CustomField` at all.
  public var tradeStatus: String
  public var customField1: String
  public var customField2: String
  public var customField3: String
  public var customField4: String
  /// Every field of the reply but its `CheckMacValue`, decoded, in the order ECPay sent them: those above and
  /// whatever else the reply has (`ItemName`, a card's or a store code's own fields). Of a repeated name only its last
  /// value is here, the one that was verified.
  public var fields: [(name: String, value: String)]

  // Internal, and with no default: a member the decoder leaves out does not compile.
  init(
    merchantID: String,
    merchantTradeNo: String,
    storeID: String,
    tradeNo: String,
    tradeAmt: String,
    paymentDate: String,
    paymentType: String,
    handlingCharge: String,
    paymentTypeChargeFee: String,
    tradeDate: String,
    tradeStatus: String,
    customField1: String,
    customField2: String,
    customField3: String,
    customField4: String,
    fields: [(name: String, value: String)]
  ) {
    self.merchantID = merchantID
    self.merchantTradeNo = merchantTradeNo
    self.storeID = storeID
    self.tradeNo = tradeNo
    self.tradeAmt = tradeAmt
    self.paymentDate = paymentDate
    self.paymentType = paymentType
    self.handlingCharge = handlingCharge
    self.paymentTypeChargeFee = paymentTypeChargeFee
    self.tradeDate = tradeDate
    self.tradeStatus = tradeStatus
    self.customField1 = customField1
    self.customField2 = customField2
    self.customField3 = customField3
    self.customField4 = customField4
    self.fields = fields
  }

  /// The last value of the field `name`, nil when the reply has none.
  public func field(_ name: String) -> String? {
    lastParamValue(name, in: fields)
  }

  public static func == (a: Self, b: Self) -> Bool {
    sameBytes(a.fixedFields, b.fixedFields)
      && a.fields.elementsEqual(b.fields) {
        sameBytes($0.name, $1.name) && sameBytes($0.value, $1.value)
      }
  }

  private var fixedFields: [String] {
    [
      merchantID, merchantTradeNo, storeID, tradeNo, tradeAmt, paymentDate, paymentType,
      handlingCharge, paymentTypeChargeFee, tradeDate, tradeStatus, customField1, customField2,
      customField3, customField4,
    ]
  }
}
