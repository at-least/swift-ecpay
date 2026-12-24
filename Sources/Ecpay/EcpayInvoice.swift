// The flags of an invoice are each a type of their own, so one cannot be passed where another belongs. Each
// names the values ECPay documents; `init(rawValue:)` writes any other as it is, for ECPay to judge. `unset`, the empty
// text, is there only where ECPay lets the field be empty.

/// `TaxType` (課稅類別) of an invoice, which ECPay requires.
public struct EcpayTaxType: RawRepresentable, Equatable, Sendable {
  public let rawValue: String
  public init(rawValue: String) { self.rawValue = rawValue }
  public static func == (a: Self, b: Self) -> Bool { sameBytes(a.rawValue, b.rawValue) }
  /// 應稅
  public static let dutiable = Self(rawValue: "1")
  /// 零稅率: ECPay then requires `ClearanceMark`.
  public static let zeroRate = Self(rawValue: "2")
  /// 免稅
  public static let free = Self(rawValue: "3")
  /// 應稅(特種稅率)
  public static let specialDutiable = Self(rawValue: "4")
  /// 混合應稅與免稅或零稅率: each item then carries its own `ItemTaxType`.
  public static let mixed = Self(rawValue: "9")
}

/// `ItemTaxType` (商品課稅別) of one item, which ECPay requires where the invoice's `TaxType` is `mixed` and reads nowhere
/// else.
public struct EcpayItemTaxType: RawRepresentable, Equatable, Sendable {
  public let rawValue: String
  public init(rawValue: String) { self.rawValue = rawValue }
  public static func == (a: Self, b: Self) -> Bool { sameBytes(a.rawValue, b.rawValue) }
  public static let unset = Self(rawValue: "")
  /// 應稅
  public static let dutiable = Self(rawValue: "1")
  /// 零稅率
  public static let zeroRate = Self(rawValue: "2")
  /// 免稅
  public static let free = Self(rawValue: "3")
}

/// `Donation` (捐贈註記), which ECPay requires.
public struct EcpayDonation: RawRepresentable, Equatable, Sendable {
  public let rawValue: String
  public init(rawValue: String) { self.rawValue = rawValue }
  public static func == (a: Self, b: Self) -> Bool { sameBytes(a.rawValue, b.rawValue) }
  public static let no = Self(rawValue: "0")
  public static let yes = Self(rawValue: "1")
}

/// `Print` (列印註記), which ECPay requires.
public struct EcpayPrintMark: RawRepresentable, Equatable, Sendable {
  public let rawValue: String
  public init(rawValue: String) { self.rawValue = rawValue }
  public static func == (a: Self, b: Self) -> Bool { sameBytes(a.rawValue, b.rawValue) }
  public static let no = Self(rawValue: "0")
  public static let yes = Self(rawValue: "1")
}

/// `CarrierType` (載具類別); `unset` is an invoice with no carrier.
public struct EcpayCarrierType: RawRepresentable, Equatable, Sendable {
  public let rawValue: String
  public init(rawValue: String) { self.rawValue = rawValue }
  public static func == (a: Self, b: Self) -> Bool { sameBytes(a.rawValue, b.rawValue) }
  public static let unset = Self(rawValue: "")
  /// 綠界電子發票載具
  public static let ecpay = Self(rawValue: "1")
  /// 自然人憑證, its number in `CarrierNum`.
  public static let citizenCertificate = Self(rawValue: "2")
  /// 手機條碼, its code in `CarrierNum`.
  public static let mobileBarcode = Self(rawValue: "3")
}

/// `ClearanceMark` (通關方式), which ECPay requires of a zero-rated invoice.
public struct EcpayClearanceMark: RawRepresentable, Equatable, Sendable {
  public let rawValue: String
  public init(rawValue: String) { self.rawValue = rawValue }
  public static func == (a: Self, b: Self) -> Bool { sameBytes(a.rawValue, b.rawValue) }
  public static let unset = Self(rawValue: "")
  /// 非經海關出口
  public static let notViaCustoms = Self(rawValue: "1")
  /// 經海關出口
  public static let viaCustoms = Self(rawValue: "2")
}

/// `InvType` (字軌類別), which ECPay requires.
public struct EcpayInvType: RawRepresentable, Equatable, Sendable {
  public let rawValue: String
  public init(rawValue: String) { self.rawValue = rawValue }
  public static func == (a: Self, b: Self) -> Bool { sameBytes(a.rawValue, b.rawValue) }
  /// 一般稅額
  public static let general = Self(rawValue: "07")
  /// 特種稅額
  public static let special = Self(rawValue: "08")
}

/// `vat` (商品單價是否含稅); ECPay takes `unset` as `taxIncluded`.
public struct EcpayVat: RawRepresentable, Equatable, Sendable {
  public let rawValue: String
  public init(rawValue: String) { self.rawValue = rawValue }
  public static func == (a: Self, b: Self) -> Bool { sameBytes(a.rawValue, b.rawValue) }
  public static let unset = Self(rawValue: "")
  public static let taxExcluded = Self(rawValue: "0")
  public static let taxIncluded = Self(rawValue: "1")
}

/// One line of a B2C invoice, in a request or a reply. What has no default ECPay's document of `Issue`
/// (https://developers.ecpay.com.tw/7896/) requires, and `ItemSeq`, which is always sent and has to be from 1 to 999.
public struct EcpayInvoiceItem: Equatable, Sendable {
  /// From 1 to 999.
  public var itemSeq: Int64
  public var itemName: String
  public var itemCount: Double
  public var itemWord: String
  public var itemPrice: Double
  public var itemTaxType: EcpayItemTaxType
  public var itemAmount: Double
  public var itemRemark: String

  public init(
    itemSeq: Int64,
    itemName: String,
    itemCount: Double,
    itemWord: String,
    itemPrice: Double,
    itemTaxType: EcpayItemTaxType = .unset,
    itemAmount: Double,
    itemRemark: String = ""
  ) {
    self.itemSeq = itemSeq
    self.itemName = itemName
    self.itemCount = itemCount
    self.itemWord = itemWord
    self.itemPrice = itemPrice
    self.itemTaxType = itemTaxType
    self.itemAmount = itemAmount
    self.itemRemark = itemRemark
  }

  public static func == (a: Self, b: Self) -> Bool {
    sameBytes(a.texts, b.texts) && a.itemSeq == b.itemSeq && a.itemCount == b.itemCount
      && a.itemPrice == b.itemPrice && a.itemTaxType == b.itemTaxType
      && a.itemAmount == b.itemAmount
  }

  private var texts: [String] {
    [itemName, itemWord, itemRemark]
  }

  func jsonValue() throws(EcpayError) -> JSONValue {
    JSONValue.object([
      .init("ItemSeq", .int(itemSeq)),
      .init("ItemName", .string(itemName)),
      .init("ItemCount", try wireFloatValue(itemCount)),
      .init("ItemWord", .string(itemWord)),
      .init("ItemPrice", try wireFloatValue(itemPrice)),
      .init("ItemTaxType", .string(itemTaxType.rawValue)),
      .init("ItemAmount", try wireFloatValue(itemAmount)),
      .init("ItemRemark", .string(itemRemark)),
    ])
  }
}

/// What `issueInvoice` sends to ECPay's `Issue` (開立發票). What has no default ECPay's document of it
/// (https://developers.ecpay.com.tw/7896/) requires of every invoice. It requires some of the rest of some: a
/// `CustomerEmail` or a `CustomerPhone` of each, and what `print`, `donation`, `carrierType` and `taxType` ask for. ECPay
/// refuses one without them. A nil `taxAmount` leaves `TaxAmount` out so ECPay computes the tax (a 0 would declare it).
public struct EcpayIssueInvoiceInput: Equatable, Sendable {
  public var relateNumber: String
  public var channelPartner: String
  public var customerID: String
  public var productServiceID: String
  public var customerIdentifier: String
  public var customerName: String
  public var customerAddr: String
  public var customerPhone: String
  public var customerEmail: String
  public var clearanceMark: EcpayClearanceMark
  public var print: EcpayPrintMark
  public var donation: EcpayDonation
  public var loveCode: String
  public var carrierType: EcpayCarrierType
  public var carrierNum: String
  public var carrierNum2: String
  public var taxType: EcpayTaxType
  public var zeroTaxRateReason: String
  public var specialTaxType: Int64
  public var salesAmount: Int64
  public var taxAmount: Int64?
  public var invoiceRemark: String
  public var items: [EcpayInvoiceItem]
  public var invType: EcpayInvType
  public var vat: EcpayVat

  public init(
    relateNumber: String,
    channelPartner: String = "",
    customerID: String = "",
    productServiceID: String = "",
    customerIdentifier: String = "",
    customerName: String = "",
    customerAddr: String = "",
    customerPhone: String = "",
    customerEmail: String = "",
    clearanceMark: EcpayClearanceMark = .unset,
    print: EcpayPrintMark,
    donation: EcpayDonation,
    loveCode: String = "",
    carrierType: EcpayCarrierType = .unset,
    carrierNum: String = "",
    carrierNum2: String = "",
    taxType: EcpayTaxType,
    zeroTaxRateReason: String = "",
    specialTaxType: Int64 = 0,
    salesAmount: Int64,
    taxAmount: Int64? = nil,
    invoiceRemark: String = "",
    items: [EcpayInvoiceItem],
    invType: EcpayInvType,
    vat: EcpayVat = .unset
  ) {
    self.relateNumber = relateNumber
    self.channelPartner = channelPartner
    self.customerID = customerID
    self.productServiceID = productServiceID
    self.customerIdentifier = customerIdentifier
    self.customerName = customerName
    self.customerAddr = customerAddr
    self.customerPhone = customerPhone
    self.customerEmail = customerEmail
    self.clearanceMark = clearanceMark
    self.print = print
    self.donation = donation
    self.loveCode = loveCode
    self.carrierType = carrierType
    self.carrierNum = carrierNum
    self.carrierNum2 = carrierNum2
    self.taxType = taxType
    self.zeroTaxRateReason = zeroTaxRateReason
    self.specialTaxType = specialTaxType
    self.salesAmount = salesAmount
    self.taxAmount = taxAmount
    self.invoiceRemark = invoiceRemark
    self.items = items
    self.invType = invType
    self.vat = vat
  }

  public static func == (a: Self, b: Self) -> Bool {
    sameBytes(a.texts, b.texts) && a.clearanceMark == b.clearanceMark && a.print == b.print
      && a.donation == b.donation && a.carrierType == b.carrierType && a.taxType == b.taxType
      && a.specialTaxType == b.specialTaxType && a.salesAmount == b.salesAmount
      && a.taxAmount == b.taxAmount && a.items == b.items && a.invType == b.invType
      && a.vat == b.vat
  }

  private var texts: [String] {
    [
      relateNumber, channelPartner, customerID, productServiceID, customerIdentifier, customerName,
      customerAddr, customerPhone, customerEmail, loveCode, carrierNum, carrierNum2,
      zeroTaxRateReason, invoiceRemark,
    ]
  }

  // The member order is the one ECPay's published ciphertexts are over.
  func wireJSON(merchantID: String) throws(EcpayError) -> JSONValue {
    var members: [JSONValue.Member] = [
      .init("MerchantID", .string(merchantID)),
      .init("RelateNumber", .string(relateNumber)),
      .init("ChannelPartner", .string(channelPartner)),
      .init("CustomerID", .string(customerID)),
      .init("ProductServiceID", .string(productServiceID)),
      .init("CustomerIdentifier", .string(customerIdentifier)),
      .init("CustomerName", .string(customerName)),
      .init("CustomerAddr", .string(customerAddr)),
      .init("CustomerPhone", .string(customerPhone)),
      .init("CustomerEmail", .string(customerEmail)),
      .init("ClearanceMark", .string(clearanceMark.rawValue)),
      .init("Print", .string(print.rawValue)),
      .init("Donation", .string(donation.rawValue)),
      .init("LoveCode", .string(loveCode)),
      .init("CarrierType", .string(carrierType.rawValue)),
      .init("CarrierNum", .string(carrierNum)),
      .init("CarrierNum2", .string(carrierNum2)),
      .init("TaxType", .string(taxType.rawValue)),
      .init("ZeroTaxRateReason", .string(zeroTaxRateReason)),
      .init("SpecialTaxType", .int(specialTaxType)),
      .init("SalesAmount", .int(salesAmount)),
    ]
    if let taxAmount {
      members.append(.init("TaxAmount", .int(taxAmount)))
    }
    members.append(.init("InvoiceRemark", .string(invoiceRemark)))
    var encodedItems: [JSONValue] = []
    encodedItems.reserveCapacity(items.count)
    for item in items {
      encodedItems.append(try item.jsonValue())
    }
    members.append(.init("Items", .array(encodedItems)))
    members.append(.init("InvType", .string(invType.rawValue)))
    // ECPay's spec spells this one field in lowercase.
    members.append(.init("vat", .string(vat.rawValue)))
    return .object(members)
  }
}

/// What ECPay's `Issue` answers `issueInvoice` with.
public struct EcpayIssueInvoiceOutput: Equatable, Sendable {
  public var rtnCode: Int64
  public var rtnMsg: String
  public var invoiceNo: String
  /// `yyyy-MM-dd HH:mm:ss`
  public var invoiceDate: String
  public var randomNumber: String

  // Internal, and with no default: a member the decoder leaves out does not compile.
  init(
    rtnCode: Int64,
    rtnMsg: String,
    invoiceNo: String,
    invoiceDate: String,
    randomNumber: String
  ) {
    self.rtnCode = rtnCode
    self.rtnMsg = rtnMsg
    self.invoiceNo = invoiceNo
    self.invoiceDate = invoiceDate
    self.randomNumber = randomNumber
  }

  public static func == (a: Self, b: Self) -> Bool {
    sameBytes(a.texts, b.texts) && a.rtnCode == b.rtnCode
  }

  private var texts: [String] {
    [rtnMsg, invoiceNo, invoiceDate, randomNumber]
  }
}

/// What `voidInvoice` sends to ECPay's `Invalid` (作廢發票), whose document (https://developers.ecpay.com.tw/7906/) requires
/// each member.
public struct EcpayVoidInvoiceInput: Equatable, Sendable {
  public var invoiceNo: String
  /// `yyyy-MM-dd`
  public var invoiceDate: String
  /// At most 20 characters: ECPay refuses a longer one with RtnCode 2009005.
  public var reason: String

  public init(invoiceNo: String, invoiceDate: String, reason: String) {
    self.invoiceNo = invoiceNo
    self.invoiceDate = invoiceDate
    self.reason = reason
  }

  public static func == (a: Self, b: Self) -> Bool {
    sameBytes(a.texts, b.texts)
  }

  private var texts: [String] {
    [invoiceNo, invoiceDate, reason]
  }

  func wireJSON(merchantID: String) -> JSONValue {
    .object([
      .init("MerchantID", .string(merchantID)),
      .init("InvoiceNo", .string(invoiceNo)),
      .init("InvoiceDate", .string(invoiceDate)),
      .init("Reason", .string(reason)),
    ])
  }
}

/// What ECPay's `Invalid` answers `voidInvoice` with.
public struct EcpayVoidInvoiceOutput: Equatable, Sendable {
  public var rtnCode: Int64
  public var rtnMsg: String
  public var invoiceNo: String

  // Internal, and with no default: a member the decoder leaves out does not compile.
  init(rtnCode: Int64, rtnMsg: String, invoiceNo: String) {
    self.rtnCode = rtnCode
    self.rtnMsg = rtnMsg
    self.invoiceNo = invoiceNo
  }

  public static func == (a: Self, b: Self) -> Bool {
    sameBytes(a.texts, b.texts) && a.rtnCode == b.rtnCode
  }

  private var texts: [String] {
    [rtnMsg, invoiceNo]
  }
}

/// A field of a reply that ECPay sends as a number in one reply and as a string in another.
public struct EcpayLooseValue: Equatable, Sendable {
  let value: JSONValue

  /// The value as compact JSON text: a string with its quotes (`"500"`), a number as its literal (`500`).
  /// - Complexity: O(n), n the bytes of the value.
  public var json: String { String(decoding: value.bytes(), as: UTF8.self) }

  /// A string's content or a number's literal, so `"500"` and `500` both read `500`; nil for any other JSON.
  public var text: String? {
    switch value {
    case .string(let content): content
    case .number(let number): number.raw
    case .null, .bool, .array, .object: nil
    }
  }
}

/// What ECPay's `GetIssue` answers `lookUpInvoice` with. `rtnCode` is ECPay's own: 1 when the invoice was found.
public struct EcpayLookUpInvoiceOutput: Equatable, Sendable {
  public var rtnCode: Int64
  public var rtnMsg: String
  public var iisMerID: EcpayLooseValue?
  public var channelPartner: String
  public var iisNumber: String
  public var iisRelateNumber: String
  public var iisCustomerID: String
  public var iisIdentifier: String
  public var iisCustomerName: String
  public var iisCustomerAddr: String
  public var iisCustomerPhone: String
  public var iisCustomerEmail: String
  public var iisClearanceMark: String
  public var iisType: String
  public var iisCategory: EcpayLooseValue?
  public var iisTaxType: String
  public var zeroTaxRateReason: String
  public var specialTaxType: EcpayLooseValue?
  public var iisTaxRate: EcpayLooseValue?
  public var iisTaxAmount: EcpayLooseValue?
  public var iisSalesAmount: EcpayLooseValue?
  public var iisCheckNumber: String
  public var iisCarrierType: String
  public var iisCarrierNum: String
  public var iisLoveCode: String
  public var iisIP: String
  /// `yyyy-MM-dd HH:mm:ss`
  public var iisCreateDate: String
  public var iisIssueStatus: EcpayLooseValue?
  public var iisInvalidStatus: EcpayLooseValue?
  public var iisUploadStatus: EcpayLooseValue?
  public var iisUploadDate: String
  public var iisTurnkeyStatus: String
  public var iisRemainAllowanceAmt: EcpayLooseValue?
  public var iisPrintFlag: String
  public var iisAwardFlag: EcpayLooseValue?
  public var iisAwardType: EcpayLooseValue?
  public var items: [EcpayInvoiceItem]?
  public var iisRandomNumber: String
  public var invoiceRemark: String
  public var posBarCode: String
  public var qrCodeLeft: String
  public var qrCodeRight: String

  // Internal, and with no default: a member the decoder leaves out does not compile.
  init(
    rtnCode: Int64,
    rtnMsg: String,
    iisMerID: EcpayLooseValue?,
    channelPartner: String,
    iisNumber: String,
    iisRelateNumber: String,
    iisCustomerID: String,
    iisIdentifier: String,
    iisCustomerName: String,
    iisCustomerAddr: String,
    iisCustomerPhone: String,
    iisCustomerEmail: String,
    iisClearanceMark: String,
    iisType: String,
    iisCategory: EcpayLooseValue?,
    iisTaxType: String,
    zeroTaxRateReason: String,
    specialTaxType: EcpayLooseValue?,
    iisTaxRate: EcpayLooseValue?,
    iisTaxAmount: EcpayLooseValue?,
    iisSalesAmount: EcpayLooseValue?,
    iisCheckNumber: String,
    iisCarrierType: String,
    iisCarrierNum: String,
    iisLoveCode: String,
    iisIP: String,
    iisCreateDate: String,
    iisIssueStatus: EcpayLooseValue?,
    iisInvalidStatus: EcpayLooseValue?,
    iisUploadStatus: EcpayLooseValue?,
    iisUploadDate: String,
    iisTurnkeyStatus: String,
    iisRemainAllowanceAmt: EcpayLooseValue?,
    iisPrintFlag: String,
    iisAwardFlag: EcpayLooseValue?,
    iisAwardType: EcpayLooseValue?,
    items: [EcpayInvoiceItem]?,
    iisRandomNumber: String,
    invoiceRemark: String,
    posBarCode: String,
    qrCodeLeft: String,
    qrCodeRight: String
  ) {
    self.rtnCode = rtnCode
    self.rtnMsg = rtnMsg
    self.iisMerID = iisMerID
    self.channelPartner = channelPartner
    self.iisNumber = iisNumber
    self.iisRelateNumber = iisRelateNumber
    self.iisCustomerID = iisCustomerID
    self.iisIdentifier = iisIdentifier
    self.iisCustomerName = iisCustomerName
    self.iisCustomerAddr = iisCustomerAddr
    self.iisCustomerPhone = iisCustomerPhone
    self.iisCustomerEmail = iisCustomerEmail
    self.iisClearanceMark = iisClearanceMark
    self.iisType = iisType
    self.iisCategory = iisCategory
    self.iisTaxType = iisTaxType
    self.zeroTaxRateReason = zeroTaxRateReason
    self.specialTaxType = specialTaxType
    self.iisTaxRate = iisTaxRate
    self.iisTaxAmount = iisTaxAmount
    self.iisSalesAmount = iisSalesAmount
    self.iisCheckNumber = iisCheckNumber
    self.iisCarrierType = iisCarrierType
    self.iisCarrierNum = iisCarrierNum
    self.iisLoveCode = iisLoveCode
    self.iisIP = iisIP
    self.iisCreateDate = iisCreateDate
    self.iisIssueStatus = iisIssueStatus
    self.iisInvalidStatus = iisInvalidStatus
    self.iisUploadStatus = iisUploadStatus
    self.iisUploadDate = iisUploadDate
    self.iisTurnkeyStatus = iisTurnkeyStatus
    self.iisRemainAllowanceAmt = iisRemainAllowanceAmt
    self.iisPrintFlag = iisPrintFlag
    self.iisAwardFlag = iisAwardFlag
    self.iisAwardType = iisAwardType
    self.items = items
    self.iisRandomNumber = iisRandomNumber
    self.invoiceRemark = invoiceRemark
    self.posBarCode = posBarCode
    self.qrCodeLeft = qrCodeLeft
    self.qrCodeRight = qrCodeRight
  }

  public static func == (a: Self, b: Self) -> Bool {
    sameBytes(a.texts, b.texts) && a.rtnCode == b.rtnCode && a.iisMerID == b.iisMerID
      && a.iisCategory == b.iisCategory && a.specialTaxType == b.specialTaxType
      && a.iisTaxRate == b.iisTaxRate && a.iisTaxAmount == b.iisTaxAmount
      && a.iisSalesAmount == b.iisSalesAmount && a.iisIssueStatus == b.iisIssueStatus
      && a.iisInvalidStatus == b.iisInvalidStatus && a.iisUploadStatus == b.iisUploadStatus
      && a.iisRemainAllowanceAmt == b.iisRemainAllowanceAmt && a.iisAwardFlag == b.iisAwardFlag
      && a.iisAwardType == b.iisAwardType && a.items == b.items
  }

  private var texts: [String] {
    [
      rtnMsg, channelPartner, iisNumber, iisRelateNumber, iisCustomerID, iisIdentifier,
      iisCustomerName, iisCustomerAddr, iisCustomerPhone, iisCustomerEmail, iisClearanceMark,
      iisType, iisTaxType, zeroTaxRateReason, iisCheckNumber, iisCarrierType, iisCarrierNum,
      iisLoveCode, iisIP, iisCreateDate, iisUploadDate, iisTurnkeyStatus, iisPrintFlag,
      iisRandomNumber, invoiceRemark, posBarCode, qrCodeLeft, qrCodeRight,
    ]
  }
}

/// How `lookUpInvoice`, ECPay's `GetIssue`, finds its invoice. ECPay chooses the mode by which members the payload has, and answers
/// "no such invoice" when a member of the other mode rides along, even empty: each case sends only its own.
public enum EcpayLookUpInvoiceQuery: Equatable, Sendable {
  /// By the `RelateNumber` it was issued with.
  case relateNumber(String)
  /// By its number and the day it was issued, `yyyy-MM-dd`: the first ten characters of `Issue`'s `InvoiceDate`.
  case invoice(no: String, date: String)

  public static func == (a: Self, b: Self) -> Bool {
    switch (a, b) {
    case (.relateNumber(let a), .relateNumber(let b)): sameBytes(a, b)
    case (.invoice(let noA, let dateA), .invoice(let noB, let dateB)):
      sameBytes(noA, noB) && sameBytes(dateA, dateB)
    case (.relateNumber, _), (.invoice, _): false
    }
  }
}

func lookUpInvoiceWireJSON(merchantID: String, query: EcpayLookUpInvoiceQuery) -> JSONValue {
  var members: [JSONValue.Member] = [.init("MerchantID", .string(merchantID))]
  switch query {
  case .relateNumber(let relateNumber):
    if !relateNumber.isEmpty {
      members.append(.init("RelateNumber", .string(relateNumber)))
    }
  case .invoice(let no, let date):
    members.append(.init("InvoiceNo", .string(no)))
    members.append(.init("InvoiceDate", .string(date)))
  }
  return .object(members)
}

private func wireFloatValue(_ value: Double) throws(EcpayError) -> JSONValue {
  do {
    return .number(JSONNumber(unchecked: try ecpayWireFloat(value)))
  } catch {
    switch error {
    case .nonFinite:
      throw .invalidWireFloat("non-finite float \(value) cannot be serialized to JSON")
    case .outOfFixedRange(let exponent):
      throw .invalidWireFloat(
        "float money value \(value) renders in exponent notation (e\(exponent)), which this package refuses to put on the wire unverified; use a value within the field's documented range"
      )
    }
  }
}

func decodeIssueInvoiceOutput(_ value: JSONValue) throws(EcpayError) -> EcpayIssueInvoiceOutput {
  guard case .object = value else {
    throw .invalidJSON("expected JSON object for IssueOutput")
  }
  return EcpayIssueInvoiceOutput(
    rtnCode: try decodeInt64Field("RtnCode", in: value),
    rtnMsg: try decodeStringField("RtnMsg", in: value),
    invoiceNo: try decodeStringField("InvoiceNo", in: value),
    invoiceDate: try decodeStringField("InvoiceDate", in: value),
    randomNumber: try decodeStringField("RandomNumber", in: value))
}

func decodeVoidInvoiceOutput(_ value: JSONValue) throws(EcpayError) -> EcpayVoidInvoiceOutput {
  guard case .object = value else {
    throw .invalidJSON("expected JSON object for InvalidOutput")
  }
  return EcpayVoidInvoiceOutput(
    rtnCode: try decodeInt64Field("RtnCode", in: value),
    rtnMsg: try decodeStringField("RtnMsg", in: value),
    invoiceNo: try decodeStringField("InvoiceNo", in: value))
}

func decodeLookUpInvoiceOutput(_ value: JSONValue) throws(EcpayError) -> EcpayLookUpInvoiceOutput {
  guard case .object = value else {
    throw .invalidJSON("expected JSON object for GetIssueOutput")
  }
  let items: [EcpayInvoiceItem]?
  switch value.member("Items") {
  case nil, .null:
    items = nil
  case .array(let elements):
    var decoded: [EcpayInvoiceItem] = []
    decoded.reserveCapacity(elements.count)
    for element in elements {
      decoded.append(try decodeInvoiceItem(element))
    }
    items = decoded
  default:
    throw .invalidJSON("Items must be an array or null")
  }
  return EcpayLookUpInvoiceOutput(
    rtnCode: try decodeInt64Field("RtnCode", in: value),
    rtnMsg: try decodeStringField("RtnMsg", in: value),
    iisMerID: decodeAnyField("IIS_Mer_ID", in: value),
    channelPartner: try decodeStringField("ChannelPartner", in: value),
    iisNumber: try decodeStringField("IIS_Number", in: value),
    iisRelateNumber: try decodeStringField("IIS_Relate_Number", in: value),
    iisCustomerID: try decodeStringField("IIS_Customer_ID", in: value),
    iisIdentifier: try decodeStringField("IIS_Identifier", in: value),
    iisCustomerName: try decodeStringField("IIS_Customer_Name", in: value),
    iisCustomerAddr: try decodeStringField("IIS_Customer_Addr", in: value),
    iisCustomerPhone: try decodeStringField("IIS_Customer_Phone", in: value),
    iisCustomerEmail: try decodeStringField("IIS_Customer_Email", in: value),
    iisClearanceMark: try decodeStringField("IIS_Clearance_Mark", in: value),
    iisType: try decodeStringField("IIS_Type", in: value),
    iisCategory: decodeAnyField("IIS_Category", in: value),
    iisTaxType: try decodeStringField("IIS_Tax_Type", in: value),
    zeroTaxRateReason: try decodeStringField("ZeroTaxRateReason", in: value),
    specialTaxType: decodeAnyField("SpecialTaxType", in: value),
    iisTaxRate: decodeAnyField("IIS_Tax_Rate", in: value),
    iisTaxAmount: decodeAnyField("IIS_Tax_Amount", in: value),
    iisSalesAmount: decodeAnyField("IIS_Sales_Amount", in: value),
    iisCheckNumber: try decodeStringField("IIS_Check_Number", in: value),
    iisCarrierType: try decodeStringField("IIS_Carrier_Type", in: value),
    iisCarrierNum: try decodeStringField("IIS_Carrier_Num", in: value),
    iisLoveCode: try decodeStringField("IIS_Love_Code", in: value),
    iisIP: try decodeStringField("IIS_IP", in: value),
    iisCreateDate: try decodeStringField("IIS_Create_Date", in: value),
    iisIssueStatus: decodeAnyField("IIS_Issue_Status", in: value),
    iisInvalidStatus: decodeAnyField("IIS_Invalid_Status", in: value),
    iisUploadStatus: decodeAnyField("IIS_Upload_Status", in: value),
    iisUploadDate: try decodeStringField("IIS_Upload_Date", in: value),
    iisTurnkeyStatus: try decodeStringField("IIS_Turnkey_Status", in: value),
    iisRemainAllowanceAmt: decodeAnyField("IIS_Remain_Allowance_Amt", in: value),
    iisPrintFlag: try decodeStringField("IIS_Print_Flag", in: value),
    iisAwardFlag: decodeAnyField("IIS_Award_Flag", in: value),
    iisAwardType: decodeAnyField("IIS_Award_Type", in: value),
    items: items,
    iisRandomNumber: try decodeStringField("IIS_Random_Number", in: value),
    invoiceRemark: try decodeStringField("InvoiceRemark", in: value),
    posBarCode: try decodeStringField("PosBarCode", in: value),
    qrCodeLeft: try decodeStringField("QRCode_Left", in: value),
    qrCodeRight: try decodeStringField("QRCode_Right", in: value))
}

private func decodeInvoiceItem(_ value: JSONValue) throws(EcpayError) -> EcpayInvoiceItem {
  guard case .object = value else {
    throw .invalidJSON("expected JSON object for InvoiceItem")
  }
  return EcpayInvoiceItem(
    itemSeq: try decodeInt64Field("ItemSeq", in: value),
    itemName: try decodeStringField("ItemName", in: value),
    itemCount: try decodeDoubleField("ItemCount", in: value),
    itemWord: try decodeStringField("ItemWord", in: value),
    itemPrice: try decodeDoubleField("ItemPrice", in: value),
    itemTaxType: EcpayItemTaxType(rawValue: try decodeStringField("ItemTaxType", in: value)),
    itemAmount: try decodeDoubleField("ItemAmount", in: value),
    itemRemark: try decodeStringField("ItemRemark", in: value))
}

private func decodeStringField(_ name: String, in object: JSONValue) throws(EcpayError) -> String {
  switch object.member(name) {
  case nil, .null: ""
  case .string(let s): s
  default: throw .invalidJSON("\(name) must be a string or null")
  }
}

private func decodeInt64Field(_ name: String, in object: JSONValue) throws(EcpayError) -> Int64 {
  switch object.member(name) {
  case nil, .null:
    return 0
  case .number(let n):
    guard let value = n.int64 else {
      throw .invalidJSON("\(name) must be an integer")
    }
    return value
  default:
    throw .invalidJSON("\(name) must be an integer or null")
  }
}

private func decodeDoubleField(_ name: String, in object: JSONValue) throws(EcpayError) -> Double {
  switch object.member(name) {
  case nil, .null:
    return 0
  case .number(let n):
    guard let value = n.double else {
      throw .invalidJSON("\(name) must be a finite number")
    }
    return value
  default:
    throw .invalidJSON("\(name) must be a number or null")
  }
}

private func decodeAnyField(_ name: String, in object: JSONValue) -> EcpayLooseValue? {
  guard let member = object.member(name) else { return nil }
  if case .null = member { return nil }
  return EcpayLooseValue(value: member)
}
