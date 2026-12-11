import Foundation

/// What ECPay's `QueryTradeInfo/V5` answers about one trade.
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
  /// `"0"` unpaid, `"1"` paid, `"10200047"` unknown MerchantTradeNo.
  public var tradeStatus: String
  public var customField1: String
  public var customField2: String
  public var customField3: String
  public var customField4: String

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
    customField4: String = ""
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
  }
}

extension EcpayClient {
  /// Asks ECPay for the state of the trade `merchantTradeNo`, sending `now` as the request's `TimeStamp`. The
  /// reply's `CheckMacValue` is verified over the fields as received; a reply that fails it throws
  /// `.checkMacValueMismatch` and none of it is returned.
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
    let params: [(name: String, value: String)] = [
      (name: "MerchantID", value: merchantID),
      (name: "MerchantTradeNo", value: merchantTradeNo),
      (name: "TimeStamp", value: String(unixSeconds(now))),
    ]
    let base = try paymentBaseURL()
    let reply = try await postSigned(
      endpoint: joinEcpayURL(base, action: "QueryTradeInfo/V5"), params: params)
    func field(_ name: String) -> String { lastParamValue(name, in: reply) ?? "" }
    return QueryTradeInfoOutput(
      merchantID: field("MerchantID"),
      merchantTradeNo: field("MerchantTradeNo"),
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
      customField4: field("CustomField4"))
  }

  private func postSigned(
    endpoint: String, params: [(name: String, value: String)]
  ) async throws(EcpayError) -> [(name: String, value: String)] {
    let encryptType = try parseEncryptType(from: params)
    let mac = try checkMacValue(params)
    var signed = params
    signed.append((name: "CheckMacValue", value: mac))
    let body = try await postForm(service: .payment, endpoint: endpoint, params: signed)
    let reply = parseEcpayForm(decodeLossyUTF8(body))
    guard let got = lastParamValue("CheckMacValue", in: reply), !got.isEmpty else {
      throw .checkMacValueMismatch
    }
    let keys = try requirePaymentKeys()
    guard
      verifyMac(
        got: got, params: reply, hashKey: keys.key, hashIV: keys.iv, encryptType: encryptType)
    else {
      throw .checkMacValueMismatch
    }
    return reply
  }
}
