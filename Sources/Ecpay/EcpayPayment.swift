public import Foundation

/// A QueryTradeInfo reply whose `CheckMacValue` verified.
public struct QueryTradeInfoOutput: Equatable, Sendable {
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
  /// Every field of the reply but its `CheckMacValue`, each as ECPay sent it, in the order it sent them: those above
  /// and whatever else the reply has (`ItemName`, a card's or a store code's own fields). Of a repeated name only its
  /// last value is here, the one that was verified.
  ///
  /// A text is not always the one of the checkout form: stage answers an `ItemName` with a space for each `&` and `=` it
  /// had, which its document of QueryTradeInfo does not say, and a `CustomField` decoded once more than the form's body
  /// was, so that its `+` is a space and its `%41` an `A`.
  public var fields: [(name: String, value: String)]

  public init(
    merchantID: String = "",
    merchantTradeNo: String = "",
    storeID: String = "",
    tradeNo: String = "",
    tradeAmt: String = "",
    paymentDate: String = "",
    paymentType: String = "",
    handlingCharge: String = "",
    paymentTypeChargeFee: String = "",
    tradeDate: String = "",
    tradeStatus: String = "",
    customField1: String = "",
    customField2: String = "",
    customField3: String = "",
    customField4: String = "",
    fields: [(name: String, value: String)] = []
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

extension EcpayClient {
  /// Asks ECPay for the state of the trade `merchantTradeNo`, sending `now` as the request's `TimeStamp`. The
  /// reply's `CheckMacValue` is verified with SHA-256 over the fields as received, whatever `EncryptType` the
  /// reply names; a reply that fails it throws `.checkMacValueMismatch` and none of it is returned. A verified
  /// reply that names another `MerchantTradeNo` throws `.replyForAnotherTrade`; one that names none is returned.
  ///
  /// A trade whose checkout form had an `&` in a `CustomField` cannot be read: stage answers with that `&` as it is, which
  /// cannot be told from the one between two fields. The call then throws `.checkMacValueMismatch` however often it is
  /// made, or, where what follows the `&` reads as a field in its place, gives the `CustomField` cut there.
  public func queryTradeInfo(
    merchantTradeNo: String, now: Date
  ) async throws(EcpayError) -> QueryTradeInfoOutput {
    guard !merchantTradeNo.isEmpty else {
      throw .validation("MerchantTradeNo content is required.")
    }
    guard merchantTradeNo.unicodeScalars.count <= 20 else {
      // "langth" is the official SDK's own spelling of this message.
      throw .validation("MerchantTradeNo max langth is 20.")
    }
    var params: [(name: String, value: String)] = [
      (name: "MerchantID", value: merchantID),
      (name: "MerchantTradeNo", value: merchantTradeNo),
      (name: "TimeStamp", value: String(unixSeconds(now))),
    ]
    if !platformID.isEmpty {
      params.append((name: "PlatformID", value: platformID))
    }
    params.append((name: "CheckMacValue", value: try checkMacValue(params)))
    let base = try paymentBaseURL()
    let body = try await postForm(
      endpoint: joinEcpayURL(base, action: "QueryTradeInfo/V5"), params: params)
    return try tradeInfo(
      ofReply: decodeLossyUTF8(body), askedFor: merchantTradeNo, keys: requirePaymentKeys())
  }
}

/// The fields of a QueryTradeInfo reply, in the order their names first appear and of a repeated name with the last
/// value: `text` split at each `&`, and each part at its first `=`. ECPay's document does not say that nothing in the
/// reply is escaped, and its stage shows it: an `ItemName` with a `+`, a `%41` or a `%2B` comes back with it, and the
/// `CheckMacValue` is that of the text as it came. So nothing is decoded here. A callback's body is another thing, a form
/// whose every value is escaped, which the caller's web framework decodes.
func queryTradeInfoReplyFields(_ text: String) -> [(name: String, value: String)] {
  lastValueOfEachName(
    text.utf8.split(separator: UInt8(ascii: "&")).map { part in
      let equals = part.firstIndex(of: UInt8(ascii: "=")) ?? part.endIndex
      return (
        name: String(decoding: part[..<equals], as: UTF8.self),
        value: String(decoding: part[equals...].dropFirst(), as: UTF8.self)
      )
    })
}

/// What `text`, which QueryTradeInfo answered about `merchantTradeNo`, says once `keys`, the payment ones, verify it.
func tradeInfo(
  ofReply text: String, askedFor merchantTradeNo: String, keys: EcpayKeys
) throws(EcpayError) -> QueryTradeInfoOutput {
  let reply = queryTradeInfoReplyFields(text)
  guard let got = lastParamValue("CheckMacValue", in: reply),
    verifyMac(got: got, params: reply, hashKey: keys.key, hashIV: keys.iv)
  else {
    throw .checkMacValueMismatch
  }
  func field(_ name: String) -> String { lastParamValue(name, in: reply) ?? "" }
  let answered = field("MerchantTradeNo")
  guard answered.isEmpty || sameBytes(answered, merchantTradeNo) else {
    throw .replyForAnotherTrade(asked: merchantTradeNo, answered: answered)
  }
  return QueryTradeInfoOutput(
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
