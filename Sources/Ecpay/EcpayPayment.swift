public import Foundation

/// A merchant's client for ECPay's All-in-One payment API, whole as it is made. Printing it never shows its keys. The
/// B2C e-invoice API has a client and keys of its own: `EcpayInvoiceClient`.
///
/// Requests to an `https://` URL go through the proxy that `HTTPS_PROXY`, or `ALL_PROXY` where that is not set, names in
/// the environment the client is made with, unless `NO_PROXY` names the host (each also in lowercase): only an
/// `http://host:port` proxy without credentials. A request to a loopback host is never proxied. Where the one of the two that
/// is read covers the client's host and cannot be used, as an `ALL_PROXY` of `socks5://`, no client is made, and the error
/// names the variable: nothing is ever sent directly in its stead.
public struct EcpayPaymentClient: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
  public let merchantID: String
  /// The platform (特約合作平台商) the merchant's requests are made through, nil for a merchant that calls for itself.
  public let platformID: String?
  /// The base URL that the client sends to.
  public var url: String { sender.base.absoluteString }
  let keys: EcpayPaymentKeys
  var sender: EcpaySender

  /// A client whose requests name `platformID`, where it is not nil, as a `PlatformID` field of QueryTradeInfo. A
  /// checkout form's own `PlatformID` is a field the caller signs. `environment` is the process's environment as the
  /// program's entry read it (`ProcessInfo.processInfo.environment`); only its proxy variables are used. `url` is the base
  /// URL of the payment API, as `EcpayURLs.stage.payment`.
  ///
  /// Throws where the client could not send: for an empty merchant or platform, a `url` that nothing signed may be sent to,
  /// and a proxy variable that covers the host of `url` and cannot be used.
  public init(
    merchantID: String, platformID: String? = nil, keys: EcpayPaymentKeys, url: String,
    environment: [String: String]
  ) throws(EcpayInputError) {
    try checkMerchant(merchantID, platformID: platformID)
    self.merchantID = merchantID
    self.platformID = platformID
    self.keys = keys
    self.sender = try EcpaySender(url: url, environment: environment)
  }

  public var description: String {
    "EcpayPaymentClient(merchantID: \(merchantID), platformID: \(platformID ?? "nil"), url: \(url), keys: \(keys))"
  }

  public var debugDescription: String { description }

  /// The URL a browser POSTs the signed All-in-One checkout form to.
  public var checkoutURL: String {
    sender.url(of: "AioCheckOut/V5").absoluteString
  }

  /// The `CheckMacValue` of a payment request's `params`, signed as they are with the payment keys. `EncryptType` among
  /// them chooses the hash: `1`, or none, is SHA-256, `0` MD5, and any other is refused. So is a form whose `MerchantID`
  /// is missing or is not the client's own: it would be sent with a signature ECPay refuses.
  ///
  /// And so is a checkout form with one of these texts, of which ECPay makes no trade, or one that `queryTradeInfo` could
  /// not read the answer about once the buyer had paid: an `&` in one of `CustomField1` to `CustomField4`, as it is or
  /// escaped (`%26`), an escaped `<` (`%3C`) there, and anything but the letters A to Z and a to z, digits and `/` in the
  /// `StoreID`. A `CustomField` with any other text is signed, though ECPay may give it back as another (see
  /// `EcpayQueryTradeInfoOutput.fields`), and makes no trade of a few, as U+0000 and `]]%3E`: the buyer is then shown
  /// ECPay's error and pays nothing.
  public func checkMacValue(
    _ params: [(name: String, value: String)]
  ) throws(EcpayInputError) -> String {
    let merchants = params.filter { sameBytes($0.name, "MerchantID") }.map(\.value)
    guard !merchants.isEmpty else {
      throw EcpayInputError(
        "the form to sign has no MerchantID: add the client's own, \(merchantID), to its fields")
    }
    for other in merchants where !sameBytes(other, merchantID) {
      throw EcpayInputError(
        "the MerchantID of the form to sign is \(bodyExcerpt(other)): make it the client's own, \(merchantID), or sign with a client of that merchant"
      )
    }
    for param in params {
      try checkCheckoutField(name: param.name, value: param.value)
    }
    return keys.checkMacValue(params, encryptType: try parseEncryptType(from: params))
  }

  /// The fields of a callback ECPay POSTed (`ReturnURL`, `OrderResultURL`), once they are verified; `params` are the
  /// decoded fields of its body, and are not to be read themselves. The `CheckMacValue` is the SHA-256 one of the other
  /// fields under the payment keys: an `EncryptType` field is never obeyed, as a callback cannot choose MD5 for itself.
  ///
  /// Throws `.repeatsField` where a name comes twice, and `.notSigned` where the `CheckMacValue` is
  /// missing or another. A right one does not prove that ECPay sent the fields, as `checkMacValue(_:)` signs your own forms
  /// with the same keys, nor that they are about your order: compare the merchant and the trade with your own record, and
  /// mark the order paid only once `queryTradeInfo(merchantTradeNo:now:)` answers that it is, and with what amount.
  ///
  /// ECPay signs the fields joined as `name=value&name=value` with nothing escaped, and in lowercase, so that whoever has
  /// one signed callback can cut the same text into other fields: a trade and an amount out of a `CustomField1`, or no
  /// `SimulatePaid`, as it now stands in `RtnMsg`. Your own checkout forms are signed with the same keys, and the buyer has
  /// each with its `CheckMacValue`: a `RtnCode` of 1 can be cut out of a `Remark`. `.fieldAmbiguous` refuses what
  /// such a cut needs: a name with `&` or `=` in it, a name that is ECPay's but for its letter case, a value with `&`, one
  /// of ECPay's names and `=` in it, and `TotalAmount`, which every checkout form has and no callback, as a name and in a
  /// value. Any other `&` passes in the `CustomField`s, in `RtnMsg` and in a field whose name is not ECPay's, and is
  /// refused in every other: `SimulatePaid` is `1`, and never `1&staed=0`. A form that this version's `checkMacValue(_:)`
  /// signed has no `&` in a `CustomField`; one that an earlier version signed may have. ECPay's names are those of a
  /// payment's callback and of the callbacks of its payment information. One that is not among them, as those that
  /// `NeedExtraPaidInfo` adds, may be missing or made up though the callback verifies.
  ///
  /// A few of the names of those callbacks may be made up too, and none may be missing. ECPay signs the fields sorted by
  /// name, so that the text behind an `&` can pass for a field only where that field's name sorts between the one whose text
  /// it was and the next, and where the callback has no such field already. Behind a `CustomField` that is `ExpireDate`, as
  /// in `CustomField4` = `x&ExpireDate=2099/12/31`, and a later `CustomField` that ECPay sent the callback without: none
  /// says whether, for what or how much was paid. Behind `RtnMsg` it is `SimulatePaid` and `StoreID`, each where ECPay sent
  /// the callback without it. A `SimulatePaid` says whether there was a payment, but `RtnMsg` is ECPay's own message, which
  /// no buyer and no form of the shop writes; and such a callback is not refused, as it cannot be told from one that ECPay
  /// sent with a `SimulatePaid`.
  ///
  /// The letter case of a value is not signed: `Order1` may have been sent as `ORDER1`.
  public func verifiedCallback(
    _ params: [(name: String, value: String)]
  ) throws(EcpayCallbackError) -> EcpayCallback {
    var names: Set<[UInt8]> = []
    for param in params where !names.insert(Array(param.name.utf8)).inserted {
      throw .repeatsField(name: param.name)
    }
    guard let got = lastParamValue("CheckMacValue", in: params) else {
      throw .notSigned(merchantID: merchantID, hasCheckMacValue: false)
    }
    guard verifyMac(got: got, params: params, hashKey: keys.key, hashIV: keys.iv) else {
      throw .notSigned(merchantID: merchantID, hasCheckMacValue: true)
    }
    for param in params {
      if let reason = ambiguity(name: param.name, value: param.value) {
        throw .fieldAmbiguous(name: param.name, reason: reason)
      }
    }
    return EcpayCallback(fields: params.filter { !sameBytes($0.name, "CheckMacValue") })
  }

  /// Asks ECPay for the state of the trade `merchantTradeNo`, sending `now` as the request's `TimeStamp`. The
  /// reply's `CheckMacValue` is verified with SHA-256 over the fields as received, whatever `EncryptType` the
  /// reply names; a reply that fails it throws `.replyNotSigned` and none of it is returned. An answer with no
  /// `CheckMacValue` is no signed reply, though ECPay may have written it, as a page of its maintenance: it throws
  /// `.notATradeInfoReply` with what it says. A verified reply that names another `MerchantTradeNo`, or none, throws
  /// `.replyForAnotherTrade`. A `merchantTradeNo` that is empty, longer than 20 characters or has an `&` or an `=` in it is
  /// refused before anything is sent.
  ///
  /// A trade whose checkout form had an `&` in a `CustomField` cannot be read, and `checkMacValue(_:)` signs no such form:
  /// stage answers with that `&` as it is, which cannot be told from the one between two fields. The call then throws
  /// `.replyNotSigned` however often it is made, or, where what follows the `&` reads as a field in its place, gives the
  /// `CustomField` cut there, and what follows is then in `fields` as if ECPay had sent it.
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
    // The request is signed as a callback is, so its text would be one: with the trade number `A1&RtnCode=1`, of the trade A1.
    guard
      !merchantTradeNo.utf8.contains(where: { $0 == UInt8(ascii: "&") || $0 == UInt8(ascii: "=") })
    else {
      throw .validation(
        call: .queryTradeInfo,
        "the MerchantTradeNo is \(bodyExcerpt(merchantTradeNo)), and ECPay takes no & and no = in one: give the one the trade was made with"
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
    params.append(
      (name: "CheckMacValue", value: keys.checkMacValue(params, encryptType: .sha256)))
    let body = try await sender.send(
      call: .queryTradeInfo, action: "QueryTradeInfo/V5", body: Data(formEncoded(params).utf8),
      contentType: "application/x-www-form-urlencoded")
    return try tradeInfo(
      ofReply: decodeLossyUTF8(body), askedFor: merchantTradeNo, merchantID: merchantID, keys: keys)
  }
}

/// The fields of a callback by ECPay's documents: of a payment (https://developers.ecpay.com.tw/2878/), and of its payment
/// information, for ATM, CVS and BARCODE (https://developers.ecpay.com.tw/2881/) and for BNPL
/// (https://developers.ecpay.com.tw/37517/). The fields that `NeedExtraPaidInfo` adds
/// (https://developers.ecpay.com.tw/5675/) are left out: they have names such as `amount` and `stage`, which a link in a
/// shop's own `CustomField` may have too.
private let callbackFieldNames = [
  "MerchantID", "MerchantTradeNo", "StoreID", "RtnCode", "RtnMsg", "TradeNo", "TradeAmt",
  "PaymentDate", "PaymentType", "PaymentTypeChargeFee", "TradeDate", "PlatformID", "SimulatePaid",
  "CustomField1", "CustomField2", "CustomField3", "CustomField4", "CheckMacValue",
  "BankCode", "vAccount", "ExpireDate", "PaymentNo", "Barcode1", "Barcode2", "Barcode3",
  "BNPLTradeNo", "BNPLInstallment",
]

/// The field that tells the text of a checkout form, which the shop signs with the keys that ECPay signs a callback with,
/// from a callback's: ECPay requires it of every form (https://developers.ecpay.com.tw/2862/) and sends it in no callback.
private let checkoutFormsOwnFieldName = "TotalAmount"

/// The names that no value may hide, by their lowercase.
private let signedFieldNameOfLowercase = Dictionary(
  uniqueKeysWithValues: (callbackFieldNames + [checkoutFormsOwnFieldName]).map {
    (asciiLowercased($0.utf8), $0)
  })

/// The fields of a checkout form that its callback has too, with the text that the shop gave them.
private let customFieldNames = ["CustomField1", "CustomField2", "CustomField3", "CustomField4"]

/// Refuses the `value` of a checkout form's field `name` that somebody may write by chance, and that ECPay's stage, on
/// 2026-12-24, made no trade of, or one that its answer to QueryTradeInfo could not be read about.
///
/// Stage decodes a `CustomField` once more than the form's body was, as .NET's `HttpUtility.UrlDecode` does, and answers
/// with nothing in it escaped. Of an `&` that was escaped it makes no trade (10300027), or, where it starts an entity as in
/// `%26amp;`, answers with an `&` again; of an escaped `<` it makes none. `%26lt;` comes back readable, as `<`, and is
/// refused all the same, as every escaped `&` is, so that no list of entities is kept here. A `<` as it is, an `=`, a `+`
/// and a `%` before anything else are read. Stage makes no trade either of U+0000, U+0001, U+FFFE, `%uFFFE`, `%uFFFF` and
/// `]]%3E`, which are signed all the same: the buyer is shown ECPay's error and pays nothing.
///
/// Of a `StoreID`, which ECPay's document gives letters and digits, stage takes a `/` too, and makes no trade with any other
/// character (10100401).
///
/// A name in other letter case needs no refusal: stage read neither `customField1` nor `storeid`, and made no trade of a
/// form with either, whatever its value (10100050), as it made none of a form with the made-up field `Remarks2`.
private func checkCheckoutField(name: String, value: String) throws(EcpayInputError) {
  if sameBytes(name, "StoreID") {
    guard value.utf8.allSatisfy({ isAlphaNum($0) || $0 == UInt8(ascii: "/") }) else {
      throw EcpayInputError(
        "the StoreID of the form to sign is \(bodyExcerpt(value)), and ECPay makes no trade of a form whose StoreID has any other character than A to Z, a to z, 0 to 9 and /: write it with letters and digits"
      )
    }
  }
  guard customFieldNames.contains(where: { sameBytes($0, name) }) else { return }
  if value.utf8.contains(UInt8(ascii: "&")) {
    throw EcpayInputError(
      "the \(name) of the form to sign has an & in it, so that ECPay's answer about the trade could not be read afterwards: ECPay writes the & there as it is, where it cannot be told from the one between two fields. Take the & out of the \(name)"
    )
  }
  if let (escape, character) = firstDotNetEscape(in: value, of: ["&", "<"]) {
    throw EcpayInputError(
      "the \(name) of the form to sign has \(escape) in it, which ECPay decodes to \(character): ECPay may make no trade of such a form, or its answer about the trade could not be read afterwards. Take the \(escape) out of the \(name)"
    )
  }
}

/// The fields of a callback whose value is free text: the shop's own, and ECPay's message. No other of
/// `callbackFieldNames` has a value with an & in it.
private let freeTextFieldNames = customFieldNames + ["RtnMsg"]

private let longestSignedFieldName = signedFieldNameOfLowercase.values.map(\.utf8.count).max() ?? 0

/// Why a callback's field may be cut out of others, or have others in it, under one `CheckMacValue`; nil where it may not.
private func ambiguity(name: String, value: String) -> String? {
  if name.utf8.contains(where: { $0 == UInt8(ascii: "&") || $0 == UInt8(ascii: "=") }) {
    return "its name has an & or an = in it, which no name of ECPay's has"
  }
  var isFreeText = true
  if name.utf8.count <= longestSignedFieldName,
    let ecpays = signedFieldNameOfLowercase[asciiLowercased(name.utf8)]
  {
    if sameBytes(ecpays, checkoutFormsOwnFieldName) {
      return "a checkout form has a field of that name, and no callback of ECPay's has"
    }
    if !sameBytes(name, ecpays) { return "ECPay writes that name \(ecpays)" }
    isFreeText = freeTextFieldNames.contains(ecpays)
  }
  let bytes = Array(value.utf8)
  for ampersand in bytes.indices where bytes[ampersand] == UInt8(ascii: "&") {
    let after = bytes[(ampersand + 1)...].prefix(longestSignedFieldName + 1)
    if let equals = after.firstIndex(of: UInt8(ascii: "=")),
      let ecpays = signedFieldNameOfLowercase[asciiLowercased(after[..<equals])]
    {
      return "its value has &\(ecpays)= in it, as the start of another field"
    }
  }
  if !isFreeText, bytes.contains(UInt8(ascii: "&")) {
    return "its value has an & in it, which no \(name) of ECPay's has"
  }
  return nil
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

/// What `text`, which QueryTradeInfo answered about `merchantTradeNo`, says once `keys`, those of `merchantID`, verify it.
func tradeInfo(
  ofReply text: String, askedFor merchantTradeNo: String, merchantID: String, keys: EcpayPaymentKeys
) throws(EcpayError) -> EcpayQueryTradeInfoOutput {
  let reply = queryTradeInfoReplyFields(text)
  guard let got = lastParamValue("CheckMacValue", in: reply) else {
    throw .notATradeInfoReply(body: text)
  }
  guard verifyMac(got: got, params: reply, hashKey: keys.key, hashIV: keys.iv) else {
    throw .replyNotSigned(merchantID: merchantID)
  }
  let answered = lastParamValue("MerchantTradeNo", in: reply)
  guard let answered, sameBytes(answered, merchantTradeNo) else {
    throw .replyForAnotherTrade(asked: merchantTradeNo, answered: answered)
  }
  return EcpayQueryTradeInfoOutput(
    merchantTradeNo: answered, fields: reply.filter { !sameBytes($0.name, "CheckMacValue") })
}

/// A callback whose fields `EcpayPaymentClient.verifiedCallback(_:)` verified.
public struct EcpayCallback: Sendable {
  /// Every field of the callback but its `CheckMacValue`, one for each name, in the order they were given.
  public let fields: [(name: String, value: String)]

  /// The value of the field `name`, nil when the callback has none. Names are compared by their bytes.
  ///
  /// - Complexity: O(*n*), where *n* is the number of `fields`, which each call looks through.
  public func field(_ name: String) -> String? {
    lastParamValue(name, in: fields)
  }
}

/// A QueryTradeInfo reply whose `CheckMacValue` verified.
///
/// Each property but `merchantTradeNo` and `fields` is the field of its name as `field(_:)` gives it, nil when the reply has
/// none. It is looked up each time the property is read, at the complexity of `field(_:)`.
public struct EcpayQueryTradeInfoOutput: Equatable, Sendable {
  /// The trade that was asked about, which the reply names.
  public let merchantTradeNo: String
  /// Every field of the reply but its `CheckMacValue`, each as ECPay sent it, in the order it sent them: those that have
  /// a property here and whatever else the reply has (`ItemName`, a card's or a store code's own fields). Of a repeated
  /// name only its last value is here, the one that was verified.
  ///
  /// A text is not always the one of the checkout form: stage answers an `ItemName` with a space for each `&` and `=` it
  /// had, which its document of QueryTradeInfo does not say, and a `CustomField` decoded once more than the form's body
  /// was, so that its `+` is a space and its `%41` an `A`.
  public let fields: [(name: String, value: String)]

  public var merchantID: String? { field("MerchantID") }
  public var storeID: String? { field("StoreID") }
  /// ECPay's own number of the trade.
  public var tradeNo: String? { field("TradeNo") }
  public var tradeAmt: String? { field("TradeAmt") }
  /// `yyyy/MM/dd HH:mm:ss` in Taipei.
  public var paymentDate: String? { field("PaymentDate") }
  /// How the trade was paid, as in ECPay's list (https://developers.ecpay.com.tw/5686/): `Credit_CreditCard`, and for BNPL
  /// (無卡分期) `BNPL_URICH` and `BNPL_ZINGALA`. Stage's answer about an unpaid trade has it empty.
  public var paymentType: String? { field("PaymentType") }
  public var handlingCharge: String? { field("HandlingCharge") }
  public var paymentTypeChargeFee: String? { field("PaymentTypeChargeFee") }
  /// `yyyy/MM/dd HH:mm:ss` in Taipei.
  public var tradeDate: String? { field("TradeDate") }
  /// ECPay's document of QueryTradeInfo (https://developers.ecpay.com.tw/2890/, read 2026-12-25) says of every trade: `"0"`
  /// not paid (交易訂單成立未付款), which it answers too while the bank has not answered ECPay yet; `"1"` paid (交易訂單成立已付款);
  /// `"10200095"` the payment failed.
  ///
  /// Of a BNPL trade (無卡分期) `"1"` does not say by itself that it is paid. ECPay's documents, read 2026-12-25, say:
  /// - https://developers.ecpay.com.tw/2890/, in its note for BNPL: `"0"` is an application received (消費者申請已受理), `"1"`
  ///   one that succeeded (消費者申請成功), `"10200163"` one that failed (消費者申請失敗), and the result of the payment comes by the
  ///   `ReturnURL` alone (BNPL只能透過 ReturnURL 來接收付款結果通知).
  /// - https://developers.ecpay.com.tw/36659/, the BNPL order: that result is sent 1 to 3 working days after the approval, and
  ///   where it does not come in that time the shop is to ask QueryTradeInfo for the state of the payment. No document says
  ///   how that answer then tells a paid trade from one that is approved.
  /// - https://developers.ecpay.com.tw/37517/, the callback to the `PaymentInfoURL`: `RtnCode` 2 is an application under way
  ///   (交易狀態為申請中), any other a failure (其餘為失敗), and neither says that the application succeeded or that anything was
  ///   paid (不代表已申請成功或付款成功). The `PaymentType` of its own example is `CVS_CVS`.
  /// - https://developers.ecpay.com.tw/5686/: the `PaymentType` of a BNPL trade is `BNPL_URICH` or `BNPL_ZINGALA`.
  ///
  /// Nobody has seen what ECPay answers about a BNPL trade, its `paymentType` neither, and that of an unpaid trade is empty in
  /// stage's answer. So take a trade whose `paymentType` starts with `BNPL`, is empty or is nil for paid only once a callback
  /// to the `ReturnURL` that `verifiedCallback(_:)` verified has said so with `RtnCode` 1, and this is `"1"` too. Where that
  /// callback is late, look the trade up in ECPay's merchant console: this alone cannot tell.
  ///
  /// For a `MerchantTradeNo` ECPay does not know, stage answers `"10200047"` with the request's own `MerchantID` and
  /// `MerchantTradeNo`, amounts of `0`, every date and `TradeNo` empty, and no `StoreID` or `CustomField` at all.
  public var tradeStatus: String? { field("TradeStatus") }
  public var customField1: String? { field("CustomField1") }
  public var customField2: String? { field("CustomField2") }
  public var customField3: String? { field("CustomField3") }
  public var customField4: String? { field("CustomField4") }

  /// The last value of the field `name`, nil when the reply has none.
  ///
  /// - Complexity: O(*n*), where *n* is the number of `fields`, which each call looks through.
  public func field(_ name: String) -> String? {
    lastParamValue(name, in: fields)
  }

  public static func == (a: Self, b: Self) -> Bool {
    sameBytes(a.merchantTradeNo, b.merchantTradeNo)
      && a.fields.elementsEqual(b.fields) {
        sameBytes($0.name, $1.name) && sameBytes($0.value, $1.value)
      }
  }
}
