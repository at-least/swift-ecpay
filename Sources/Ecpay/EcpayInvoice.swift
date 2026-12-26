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
  /// 零稅率: ECPay then requires `ClearanceMark`, and a `ZeroTaxRateReason` unless its merchant console (廠商後台) has one set.
  public static let zeroRate = Self(rawValue: "2")
  /// 免稅: ECPay then requires a `SpecialTaxType` of 8.
  public static let free = Self(rawValue: "3")
  /// 應稅(特種稅率): ECPay then requires a `SpecialTaxType` from 1 to 8, the kind of business whose rate it is.
  public static let specialDutiable = Self(rawValue: "4")
  /// 混合應稅與免稅或零稅率: ECPay then requires an `ItemTaxType` of each item and, where one is zero-rated, what `zeroRate`
  /// requires.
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
  /// 悠遊卡: ECPay requires the hidden id (隱碼) of the card itself in `CarrierNum` and the id printed on it (顯碼) in
  /// `CarrierNum2`, and checks neither.
  public static let easyCard = Self(rawValue: "4")
  /// 一卡通: `CarrierNum` and `CarrierNum2` as for `easyCard`.
  public static let iPass = Self(rawValue: "5")
}

/// `ClearanceMark` (通關方式), which ECPay requires where the invoice's `TaxType` is `zeroRate`, or `mixed` with zero-rated
/// items.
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
  /// Sent rounded to the 7 decimals that ECPay takes, half away from zero: a sum of Doubles may have more, as `1.1 * 3` has.
  public var itemCount: Double
  public var itemWord: String
  /// Sent rounded to 7 decimals, as `itemCount` is.
  public var itemPrice: Double
  public var itemTaxType: EcpayItemTaxType
  /// Sent rounded to 7 decimals, as `itemCount` is.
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

  /// The item as `Issue` takes it; `position` is its place in `Items`, from 1.
  func jsonValue(position: Int) throws(EcpayError) -> JSONValue {
    // the digits before the point are those of ECPay's document of `Issue`, which gives each number its own
    func number(
      _ name: String, _ value: Double, digitsBeforePoint: Int
    ) throws(EcpayError) -> JSONValue {
      try wireFloatValue(
        value, name: name, position: position, digitsBeforePoint: digitsBeforePoint)
    }
    return .object([
      .init("ItemSeq", .int(itemSeq)),
      .init("ItemName", .string(itemName)),
      .init("ItemCount", try number("ItemCount", itemCount, digitsBeforePoint: 8)),
      .init("ItemWord", .string(itemWord)),
      .init("ItemPrice", try number("ItemPrice", itemPrice, digitsBeforePoint: 10)),
      .init("ItemTaxType", .string(itemTaxType.rawValue)),
      .init("ItemAmount", try number("ItemAmount", itemAmount, digitsBeforePoint: 12)),
      .init("ItemRemark", .string(itemRemark)),
    ])
  }
}

/// What `issueInvoice` sends to ECPay's `Issue` (開立發票). What has no default ECPay's document of it
/// (https://developers.ecpay.com.tw/7896/) requires of every invoice. It requires a `CustomerEmail` or a
/// `CustomerPhone` of each too, and refuses one with neither.
public struct EcpayIssueInvoiceInput: Equatable, Sendable {
  public var relateNumber: String
  public var channelPartner: String
  public var customerID: String
  public var productServiceID: String
  public var customerPhone: String
  public var customerEmail: String
  /// Who gets the invoice, and whether it is printed, donated or kept in a carrier.
  public var recipient: EcpayInvoiceRecipient
  /// How the invoice is taxed.
  public var tax: EcpayInvoiceTax
  /// The invoice's total with tax, in whole dollars. By ECPay's document it is the sum of the items' `ItemAmount`, rounded to a
  /// whole number, half up (四捨五入). The amounts that count are those that are sent, each rounded to 7 decimals, and not the
  /// Doubles: three of `2.5 / 3` add up to 2.5 as Doubles, which is 3, and to 2.4999999 as they are sent, which is 2. The two
  /// are not compared here: ECPay judges them.
  public var salesAmount: Int64
  /// The tax in `salesAmount`. Nil leaves `TaxAmount` out, and ECPay computes the tax; 0 declares that it is 0, and any
  /// other number that it is that: ECPay's document allows a difference of 1 from the tax by the rules (電子發票實施作業要點).
  /// It wants a 0 of each special tax invoice (特種稅額發票請直接帶0): one of `InvType` 08, which `EcpayInvoiceTax.special(kind:)`
  /// and `.free(.special)` make, is refused by `EcpayError.validation` before anything is sent where this is not 0, nil too.
  public var taxAmount: Int64?
  public var invoiceRemark: String
  public var items: [EcpayInvoiceItem]
  public var vat: EcpayVat

  public init(
    relateNumber: String,
    channelPartner: String = "",
    customerID: String = "",
    productServiceID: String = "",
    customerPhone: String = "",
    customerEmail: String = "",
    recipient: EcpayInvoiceRecipient,
    tax: EcpayInvoiceTax,
    salesAmount: Int64,
    taxAmount: Int64? = nil,
    invoiceRemark: String = "",
    items: [EcpayInvoiceItem],
    vat: EcpayVat = .unset
  ) {
    self.relateNumber = relateNumber
    self.channelPartner = channelPartner
    self.customerID = customerID
    self.productServiceID = productServiceID
    self.customerPhone = customerPhone
    self.customerEmail = customerEmail
    self.recipient = recipient
    self.tax = tax
    self.salesAmount = salesAmount
    self.taxAmount = taxAmount
    self.invoiceRemark = invoiceRemark
    self.items = items
    self.vat = vat
  }

  public static func == (a: Self, b: Self) -> Bool {
    sameBytes(a.texts, b.texts) && a.recipient == b.recipient && a.tax == b.tax
      && a.salesAmount == b.salesAmount && a.taxAmount == b.taxAmount && a.items == b.items
      && a.vat == b.vat
  }

  private var texts: [String] {
    [
      relateNumber, channelPartner, customerID, productServiceID, customerPhone, customerEmail,
      invoiceRemark,
    ]
  }

  // The member order is the one ECPay's published ciphertexts are over.
  func wireJSON(merchantID: String) throws(EcpayError) -> JSONValue {
    let recipient = try recipient.members()
    let tax = try tax.members()
    try self.tax.check(taxAmount: taxAmount)
    var members: [JSONValue.Member] = [
      .init("MerchantID", .string(merchantID)),
      .init("RelateNumber", .string(relateNumber)),
      .init("ChannelPartner", .string(channelPartner)),
      .init("CustomerID", .string(customerID)),
      .init("ProductServiceID", .string(productServiceID)),
      .init("CustomerIdentifier", .string(recipient.customerIdentifier)),
      .init("CustomerName", .string(recipient.customerName)),
      .init("CustomerAddr", .string(recipient.customerAddr)),
      .init("CustomerPhone", .string(customerPhone)),
      .init("CustomerEmail", .string(customerEmail)),
      .init("ClearanceMark", .string(tax.clearanceMark.rawValue)),
      .init("Print", .string(recipient.print.rawValue)),
      .init("Donation", .string(recipient.donation.rawValue)),
      .init("LoveCode", .string(recipient.loveCode)),
      .init("CarrierType", .string(recipient.carrierType.rawValue)),
      .init("CarrierNum", .string(recipient.carrierNum)),
      .init("CarrierNum2", .string(recipient.carrierNum2)),
      .init("TaxType", .string(tax.taxType.rawValue)),
      .init("ZeroTaxRateReason", .string(tax.zeroTaxRateReason)),
      .init("SpecialTaxType", .int(tax.specialTaxType)),
      .init("SalesAmount", .int(salesAmount)),
    ]
    if let taxAmount {
      members.append(.init("TaxAmount", .int(taxAmount)))
    }
    members.append(.init("InvoiceRemark", .string(invoiceRemark)))
    var encodedItems: [JSONValue] = []
    encodedItems.reserveCapacity(items.count)
    for (index, item) in items.enumerated() {
      encodedItems.append(try item.jsonValue(position: index + 1))
    }
    members.append(.init("Items", .array(encodedItems)))
    members.append(.init("InvType", .string(tax.invType.rawValue)))
    // ECPay's spec spells this one field in lowercase.
    members.append(.init("vat", .string(vat.rawValue)))
    return .object(members)
  }
}

/// What ECPay's `Issue` answers `issueInvoice` with, by its `RtnCode` 1: any other is thrown.
public struct EcpayIssueInvoiceOutput: Equatable, Sendable {
  public internal(set) var rtnMsg: String
  public internal(set) var invoiceNo: String
  /// When the invoice was issued, `yyyy-MM-dd HH:mm:ss` or `yyyy/MM/dd HH:mm:ss` by ECPay's document. It is empty where
  /// ECPay's answer has none.
  public internal(set) var invoiceDate: String
  public internal(set) var randomNumber: String

  /// The invoice as `voidInvoice` and a look-up by number take it. Nil where `invoiceDate` does not begin with a day: look
  /// the invoice up by its `RelateNumber` then, which gives its day.
  public var numberAndDay: EcpayInvoiceNumberAndDay? {
    EcpayInvoiceNumberAndDay(number: invoiceNo, issuedAt: invoiceDate)
  }

  // Internal, and with no default: a member the decoder leaves out does not compile.
  init(
    rtnMsg: String,
    invoiceNo: String,
    invoiceDate: String,
    randomNumber: String
  ) {
    self.rtnMsg = rtnMsg
    self.invoiceNo = invoiceNo
    self.invoiceDate = invoiceDate
    self.randomNumber = randomNumber
  }

  public static func == (a: Self, b: Self) -> Bool {
    sameBytes(a.texts, b.texts)
  }

  private var texts: [String] {
    [rtnMsg, invoiceNo, invoiceDate, randomNumber]
  }
}

/// An invoice by its number and the day it was issued, as `voidInvoice` and a look-up by number name it to ECPay. What
/// ECPay answers about an invoice gives it as `numberAndDay`; a program that has stored the two texts makes it of them.
public struct EcpayInvoiceNumberAndDay: Equatable, Sendable {
  /// Never empty.
  public let number: String
  /// The day as ECPay wrote it, `yyyy-MM-dd` or `yyyy/MM/dd`. ECPay's documents take either
  /// (https://developers.ecpay.com.tw/7906/ and https://developers.ecpay.com.tw/7923/, read 2026-12-26).
  public let day: String

  /// `issuedAt` is a day, or a day and a time behind a space, as ECPay writes them: `2026-12-24`, `2026/12/24 07:30:00`.
  /// Nil where `number` is empty, or where `issuedAt` does not begin with such a day that stands alone. Whether the calendar
  /// has the day is not looked at.
  public init?(number: String, issuedAt: String) {
    guard !number.isEmpty, let day = dayAtTheStart(of: issuedAt) else { return nil }
    self.init(uncheckedNumber: number, day: day)
  }

  /// Looks at neither text: the public initializer has, and a test gives one here that no program can, to say what ECPay or
  /// this package does with it.
  init(uncheckedNumber number: String, day: String) {
    self.number = number
    self.day = day
  }

  public static func == (a: Self, b: Self) -> Bool {
    sameBytes(a.number, b.number) && sameBytes(a.day, b.day)
  }
}

/// The first ten characters of `text` where they are four digits, two and two with a `-` or a `/` twice between them, and
/// nothing or a space follows; nil for any other text.
private func dayAtTheStart(of text: String) -> String? {
  let start = Array(text.utf8.prefix(11))
  guard start.count == 10 || (start.count == 11 && start[10] == UInt8(ascii: " ")) else {
    return nil
  }
  let separator = start[4]
  guard separator == UInt8(ascii: "-") || separator == UInt8(ascii: "/"), start[7] == separator
  else { return nil }
  for (index, byte) in start.prefix(10).enumerated() where index != 4 && index != 7 {
    guard (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) else { return nil }
  }
  return String(decoding: start.prefix(10), as: UTF8.self)
}

/// The payload of ECPay's `Invalid` (作廢發票), whose document (https://developers.ecpay.com.tw/7906/) requires each member.
func voidInvoiceWireJSON(
  merchantID: String, invoice: EcpayInvoiceNumberAndDay, reason: String
) throws(EcpayError) -> JSONValue {
  guard !reason.isEmpty else {
    throw .validation(
      call: .invalid,
      "the Reason is empty: give why the invoice is voided, in 20 characters at most")
  }
  return .object([
    .init("MerchantID", .string(merchantID)),
    .init("InvoiceNo", .string(invoice.number)),
    .init("InvoiceDate", .string(invoice.day)),
    .init("Reason", .string(reason)),
  ])
}

/// What ECPay's `Invalid` answers `voidInvoice` with, by its `RtnCode` 1, which says that the invoice asked about is voided:
/// any other is thrown.
public struct EcpayVoidInvoiceOutput: Equatable, Sendable {
  public internal(set) var rtnMsg: String
  /// Empty where ECPay's answer names none.
  public internal(set) var invoiceNo: String

  // Internal, and with no default: a member the decoder leaves out does not compile.
  init(rtnMsg: String, invoiceNo: String) {
    self.rtnMsg = rtnMsg
    self.invoiceNo = invoiceNo
  }

  public static func == (a: Self, b: Self) -> Bool {
    sameBytes(a.texts, b.texts)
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

/// Whether an invoice that `lookUpInvoice` found stands, by the two members in which ECPay says it. ECPay's document of
/// `GetIssue` (查詢發票明細, https://developers.ecpay.com.tw/7923/, read 2026-12-25) has `IIS_Issue_Status` (發票開立狀態) as
/// `1：發票開立` and `0：發票註銷`, and `IIS_Invalid_Status` (發票作廢狀態) as `1：已作廢時` and `0：未作廢`, and so has the older
/// 電子發票介接技術文件 (gw_i100, V 2.2.1, 2018-09-10). Neither names a third value, says how 註銷 and 作廢 differ, or says what
/// the one status is beside the other, nor which counts where both say that the invoice does not stand: so each pair of
/// them is a case of its own.
public enum EcpayInvoiceStanding: Equatable, Sendable {
  /// Issued, and neither voided nor cancelled: `IIS_Issue_Status` 1 and `IIS_Invalid_Status` 0.
  case stands
  /// Voided (作廢), as `voidInvoice` does it, and not cancelled: `IIS_Issue_Status` 1 and `IIS_Invalid_Status` 1.
  case voided
  /// Cancelled (註銷), and not voided: `IIS_Issue_Status` 0 and `IIS_Invalid_Status` 0.
  case cancelled
  /// ECPay says both, that it was cancelled (註銷) and that it was voided (作廢): `IIS_Issue_Status` 0 and
  /// `IIS_Invalid_Status` 1.
  case cancelledAndVoided

  /// `isIssued` is whether `IIS_Issue_Status` is 1, and not 0, and `isVoided` the same of `IIS_Invalid_Status`.
  init(isIssued: Bool, isVoided: Bool) {
    self =
      switch (isIssued, isVoided) {
      case (true, false): .stands
      case (true, true): .voided
      case (false, false): .cancelled
      case (false, true): .cancelledAndVoided
      }
  }
}

/// What ECPay's `GetIssue` answers `lookUpInvoice` with: that there is no invoice, or the invoice. Any other answer is
/// thrown, so that neither case is ever an error's.
public enum EcpayLookUpInvoiceOutput: Equatable, Sendable {
  /// ECPay says that there is no invoice, by its `RtnCode` 2; `message` is its `RtnMsg`.
  case noInvoice(message: String)
  /// The invoice that ECPay found, by its `RtnCode` 1. That it was found does not say that it stands: its `standing` does.
  case invoice(EcpayFoundInvoice)

  public static func == (a: Self, b: Self) -> Bool {
    switch (a, b) {
    case (.noInvoice(let a), .noInvoice(let b)): sameBytes(a, b)
    case (.invoice(let a), .invoice(let b)): a == b
    case (.noInvoice, _), (.invoice, _): false
    }
  }
}

/// An invoice that `lookUpInvoice` found, with what ECPay says of it. A text that ECPay's answer lacks is empty.
public struct EcpayFoundInvoice: Equatable, Sendable {
  /// Whether the invoice stands, by `iisIssueStatus` and `iisInvalidStatus` as the answer said them. An answer that does not
  /// say it is never returned: it is thrown as `EcpayError.unexpectedReply`.
  public internal(set) var standing: EcpayInvoiceStanding
  /// ECPay's message beside the invoice.
  public internal(set) var rtnMsg: String
  public internal(set) var iisMerID: EcpayLooseValue?
  public internal(set) var channelPartner: String
  /// The invoice's number, never empty: an answer with an invoice and no number is thrown as `EcpayError.unexpectedReply`,
  /// whichever way the look-up named the invoice.
  public internal(set) var iisNumber: String
  public internal(set) var iisRelateNumber: String
  public internal(set) var iisCustomerID: String
  public internal(set) var iisIdentifier: String
  public internal(set) var iisCustomerName: String
  public internal(set) var iisCustomerAddr: String
  public internal(set) var iisCustomerPhone: String
  public internal(set) var iisCustomerEmail: String
  public internal(set) var iisClearanceMark: String
  public internal(set) var iisType: String
  public internal(set) var iisCategory: EcpayLooseValue?
  public internal(set) var iisTaxType: String
  public internal(set) var zeroTaxRateReason: String
  public internal(set) var specialTaxType: EcpayLooseValue?
  public internal(set) var iisTaxRate: EcpayLooseValue?
  public internal(set) var iisTaxAmount: EcpayLooseValue?
  public internal(set) var iisSalesAmount: EcpayLooseValue?
  public internal(set) var iisCheckNumber: String
  public internal(set) var iisCarrierType: String
  public internal(set) var iisCarrierNum: String
  public internal(set) var iisLoveCode: String
  public internal(set) var iisIP: String
  /// When the invoice was issued, `yyyy-MM-dd HH:mm:ss` by ECPay's document.
  public internal(set) var iisCreateDate: String
  /// 1 for an invoice that was issued, and 0 for one that was cancelled (註銷). `standing` says it.
  public internal(set) var iisIssueStatus: EcpayLooseValue?
  /// 1 for an invoice that was voided (作廢), and 0 for one that was not. `standing` says it.
  public internal(set) var iisInvalidStatus: EcpayLooseValue?
  public internal(set) var iisUploadStatus: EcpayLooseValue?
  public internal(set) var iisUploadDate: String
  public internal(set) var iisTurnkeyStatus: String
  public internal(set) var iisRemainAllowanceAmt: EcpayLooseValue?
  public internal(set) var iisPrintFlag: String
  public internal(set) var iisAwardFlag: EcpayLooseValue?
  public internal(set) var iisAwardType: EcpayLooseValue?
  public internal(set) var items: [EcpayInvoiceItem]?
  public internal(set) var iisRandomNumber: String
  public internal(set) var invoiceRemark: String
  public internal(set) var posBarCode: String
  public internal(set) var qrCodeLeft: String
  public internal(set) var qrCodeRight: String

  /// The invoice as `voidInvoice` and a look-up by number take it. Nil where `iisCreateDate` does not begin with a day.
  public var numberAndDay: EcpayInvoiceNumberAndDay? {
    EcpayInvoiceNumberAndDay(number: iisNumber, issuedAt: iisCreateDate)
  }

  // Internal, and with no default: a member the decoder leaves out does not compile.
  init(
    standing: EcpayInvoiceStanding,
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
    self.standing = standing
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
    sameBytes(a.texts, b.texts) && a.standing == b.standing && a.iisMerID == b.iisMerID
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

/// How `lookUpInvoice`, ECPay's `GetIssue`, finds its invoice. ECPay chooses the mode by which members the payload
/// has, and answers "no such invoice" when a member of the other mode rides along, even empty: each case sends only
/// its own.
public enum EcpayLookUpInvoiceQuery: Equatable, Sendable {
  /// By the `RelateNumber` it was issued with, whose letters ECPay takes as the same in either case.
  case relateNumber(String)
  /// By its number and the day it was issued, as `issueInvoice` and `lookUpInvoice` give them in `numberAndDay`.
  case invoice(EcpayInvoiceNumberAndDay)

  public static func == (a: Self, b: Self) -> Bool {
    switch (a, b) {
    case (.relateNumber(let a), .relateNumber(let b)): sameBytes(a, b)
    case (.invoice(let a), .invoice(let b)): a == b
    case (.relateNumber, _), (.invoice, _): false
    }
  }
}

func lookUpInvoiceWireJSON(
  merchantID: String, query: EcpayLookUpInvoiceQuery
) throws(EcpayError) -> JSONValue {
  var members: [JSONValue.Member] = [.init("MerchantID", .string(merchantID))]
  switch query {
  case .relateNumber(let relateNumber):
    guard !relateNumber.isEmpty else {
      throw .validation(
        call: .getIssue, "the RelateNumber is empty: give the one the invoice was issued with")
    }
    members.append(.init("RelateNumber", .string(relateNumber)))
  case .invoice(let invoice):
    members.append(.init("InvoiceNo", .string(invoice.number)))
    members.append(.init("InvoiceDate", .string(invoice.day)))
  }
  return .object(members)
}

/// `value`, the number `name` of the item at `position`, as `Issue` takes it. An error names `digitsBeforePoint`, the most
/// that ECPay takes of `name`; a number with more is ECPay's to refuse where it can be written at all.
private func wireFloatValue(
  _ value: Double, name: String, position: Int, digitsBeforePoint: Int
) throws(EcpayError) -> JSONValue {
  do {
    return .number(JSONNumber(unchecked: try ecpayWireFloat(value)))
  } catch {
    let wanted =
      switch error {
      case .nonFinite: "a finite number"
      case .outOfFixedRange:
        "0, or a number from 0.00001 up to under 1\(String(repeating: "0", count: digitsBeforePoint)) (ECPay takes \(digitsBeforePoint) digits before the point and 7 after it at most)"
      }
    throw .validation(
      call: .issue, "the \(name) of item \(position) is \(value): give \(wanted)")
  }
}

/// The text of the member `name` of `value`, nil where it is missing, empty or no string.
private func textThatIsThere(_ name: String, in value: JSONValue) -> String? {
  guard case .string(let text)? = value.member(name), !text.isEmpty else { return nil }
  return text
}

/// The members of one object in the decrypted `Data` that ECPay answered `call` with, each read as the kind ECPay's
/// document says. An error names the member and the kind it has, and not the value, which may be a buyer's: the two statuses
/// of an invoice alone are named with theirs, up to a bound that `isOneAndNotZero` says.
private struct ReplyMembers {
  let call: EcpayCall
  let object: JSONValue
  /// The invoice that the answer tells of, as every error of a member carries it, by what has been read when the error is
  /// thrown: so an answer that cannot be read whole does not lose an invoice that stands. It is nil where no number can be
  /// read, until `takeTheInvoiceForTheOneOfTheCall` has it say that there is an invoice all the same.
  private(set) var namedInvoice: EcpayInvoiceNamedInReply?
  /// What stands before a member's name in an error: nothing, or the item it is a member of.
  let owner: String

  init(_ value: JSONValue, of call: EcpayCall) throws(EcpayError) {
    let invoiceNo = textThatIsThere(Self.nameOfInvoiceNumber(in: call), in: value)
    try self.init(
      value, of: call,
      namedInvoice: invoiceNo.map { .notKnownToBeTheOneTheCallWasAbout(invoiceNo: $0) }, owner: "")
  }

  private static func nameOfInvoiceNumber(in call: EcpayCall) -> String {
    call == .getIssue ? "IIS_Number" : "InvoiceNo"
  }

  private init(
    _ value: JSONValue, of call: EcpayCall, namedInvoice: EcpayInvoiceNamedInReply?, owner: String
  ) throws(EcpayError) {
    self.call = call
    self.namedInvoice = namedInvoice
    self.owner = owner
    object = value
    guard case .object = value else {
      throw unexpected("\(owner.isEmpty ? "it" : owner)", is: value, wanted: "an object")
    }
  }

  /// Has each error from here on say that the invoice is the one the call was about, with the date and the standing that the
  /// answer gives of it, and also where it gives no number. The decoder of `Issue` calls it once it has read the `RtnCode` as
  /// 1, and that of `GetIssue` once it has also read that what the call named the invoice by is the same: before each member
  /// that may be of another kind, so that the error has the two wherever they stand in the answer.
  mutating func takeTheInvoiceForTheOneOfTheCall() {
    let invoiceDate = textThatIsThere(
      call == .getIssue ? "IIS_Create_Date" : "InvoiceDate", in: object)
    let standing = call == .getIssue ? try? standing() : nil
    if case .notKnownToBeTheOneTheCallWasAbout(let invoiceNo)? = namedInvoice {
      namedInvoice = .theOneTheCallWasAbout(
        EcpayPartlyReadInvoice(
          invoiceNo: invoiceNo, invoiceDate: invoiceDate, standing: standing))
    } else {
      namedInvoice = .theOneTheCallWasAboutWithNoNumber(
        invoiceDate: invoiceDate, standing: standing)
    }
  }

  /// ECPay's `RtnCode`, which every answer has: 1 for done, and any other for refused.
  func rtnCode() throws(EcpayError) -> Int64 {
    guard let member = object.member("RtnCode") else {
      throw unexpected("RtnCode", isFound: "missing", wanted: "a whole number")
    }
    return try wholeNumber(member, name: "RtnCode", wanted: "a whole number")
  }

  /// ECPay's `RtnMsg`, whatever its kind: `textOfMessage` says why.
  func rtnMsg() -> String { object.member("RtnMsg").map(textOfMessage) ?? "" }

  func string(_ name: String) throws(EcpayError) -> String {
    switch object.member(name) {
    case nil, .null: ""
    case .string(let content): content
    case .some(let other): throw unexpected(name, is: other, wanted: "a string or null")
    }
  }

  func int64(_ name: String) throws(EcpayError) -> Int64 {
    switch object.member(name) {
    case nil, .null: 0
    case .some(let member): try wholeNumber(member, name: name, wanted: "a whole number or null")
    }
  }

  /// `value`, that of the member `name`, as a whole number.
  private func wholeNumber(
    _ value: JSONValue, name: String, wanted: String
  ) throws(EcpayError) -> Int64 {
    guard case .number(let number) = value else {
      throw unexpected(name, is: value, wanted: wanted)
    }
    guard let whole = number.int64 else {
      throw unexpected(
        name,
        isFound: number.hasFractionOrExponent
          ? "a number written with a fraction or an exponent"
          : "a whole number outside the range of Int64",
        wanted: wanted)
    }
    return whole
  }

  func double(_ name: String) throws(EcpayError) -> Double {
    let wanted = "a finite number or null"
    switch object.member(name) {
    case nil, .null: return 0
    case .number(let number):
      guard let value = number.double else {
        throw unexpected(name, isFound: "a number outside the range of Double", wanted: wanted)
      }
      return value
    case .some(let other): throw unexpected(name, is: other, wanted: wanted)
    }
  }

  func loose(_ name: String) -> EcpayLooseValue? {
    guard let member = object.member(name), member != .null else { return nil }
    return EcpayLooseValue(value: member)
  }

  /// The number of the invoice that `Issue` issued or `GetIssue` found. One that is missing or empty is refused: an invoice
  /// without its number can neither be given to a buyer nor be voided.
  func numberOfInvoice() throws(EcpayError) -> String {
    let name = Self.nameOfInvoiceNumber(in: call)
    let wanted = "a string with the invoice's number"
    switch object.member(name) {
    case nil: throw unexpected(name, isFound: "missing", wanted: wanted)
    case .string(let number):
      guard !number.isEmpty else {
        throw unexpected(name, isFound: "an empty string", wanted: wanted)
      }
      return number
    case .some(let other): throw unexpected(name, is: other, wanted: wanted)
    }
  }

  /// Whether the invoice stands, by both statuses that `GetIssue` gives of it.
  func standing() throws(EcpayError) -> EcpayInvoiceStanding {
    EcpayInvoiceStanding(
      isIssued: try isOneAndNotZero("IIS_Issue_Status"),
      isVoided: try isOneAndNotZero("IIS_Invalid_Status"))
  }

  /// Whether the status `name` is 1, and not 0, each as a number or as a string. One that is missing or is anything else is
  /// refused: without it the answer does not say whether the invoice stands.
  ///
  /// The error says the value, as whoever reads it has to know a status that ECPay adds: a string in quotes, and a number as
  /// ECPay wrote it. ECPay's document has a status as one character. A text of more than three, or with one that is not
  /// printable ASCII, is none, and may be a buyer's: the error says its kind alone.
  private func isOneAndNotZero(_ name: String) throws(EcpayError) -> Bool {
    let wanted = "1 or 0"
    guard let member = object.member(name) else {
      throw unexpected(name, isFound: "missing", wanted: wanted)
    }
    guard let text = EcpayLooseValue(value: member).text else {
      throw unexpected(name, is: member, wanted: wanted)
    }
    if sameBytes(text, "1") { return true }
    if sameBytes(text, "0") { return false }
    let isShort = text.utf8.count <= 3 && text.utf8.allSatisfy { (0x20...0x7E).contains($0) }
    let found =
      switch member {
      case .string: isShort ? bodyExcerpt(text) : "a string not written as 1 or 0"
      default: isShort ? text : "a number not written as 1 or 0"
      }
    throw unexpected(name, isFound: found, wanted: wanted)
  }

  func items() throws(EcpayError) -> [EcpayInvoiceItem]? {
    switch object.member("Items") {
    case nil, .null: return nil
    case .array(let elements):
      var items: [EcpayInvoiceItem] = []
      items.reserveCapacity(elements.count)
      for (index, element) in elements.enumerated() {
        items.append(try item(element, position: index + 1))
      }
      return items
    case .some(let other): throw unexpected("Items", is: other, wanted: "an array or null")
    }
  }

  private func item(_ value: JSONValue, position: Int) throws(EcpayError) -> EcpayInvoiceItem {
    let members = try ReplyMembers(
      value, of: call, namedInvoice: namedInvoice, owner: "item \(position) of Items")
    return EcpayInvoiceItem(
      itemSeq: try members.int64("ItemSeq"),
      itemName: try members.string("ItemName"),
      itemCount: try members.double("ItemCount"),
      itemWord: try members.string("ItemWord"),
      itemPrice: try members.double("ItemPrice"),
      itemTaxType: EcpayItemTaxType(rawValue: try members.string("ItemTaxType")),
      itemAmount: try members.double("ItemAmount"),
      itemRemark: try members.string("ItemRemark"))
  }

  /// The error of the member `name`, by the kind of its `value` and never by the value. A number that was wanted and cannot
  /// be read is none of these: `wholeNumber` and `double` say what is wrong with it.
  private func unexpected(_ name: String, is value: JSONValue, wanted: String) -> EcpayError {
    let kind =
      switch value {
      case .null: "null"
      case .bool: "true or false"
      case .number: "a number"
      case .string: "a string"
      case .array: "an array"
      case .object: "an object"
      }
    return unexpected(name, isFound: kind, wanted: wanted)
  }

  /// The error of the member `name`, where `found` is what an error may say of its value.
  private func unexpected(_ name: String, isFound found: String, wanted: String) -> EcpayError {
    let place = owner.isEmpty || name == owner ? name : "\(name) of \(owner)"
    return .unexpectedReply(
      call: call,
      reason:
        "\(place) is \(found), where \(wanted) was wanted",
      invoice: namedInvoice)
  }
}

/// `value`, the `Data` that `Issue` answered. The `RtnCode` is read first and the number next, before any member that may be
/// of a kind ECPay's document does not say.
func decodeIssueInvoiceOutput(_ value: JSONValue) throws(EcpayError) -> EcpayIssueInvoiceOutput {
  var members = try ReplyMembers(value, of: .issue)
  let rtnCode = try members.rtnCode()
  guard rtnCode == 1 else {
    throw .api(call: .issue, code: rtnCode, message: members.rtnMsg())
  }
  members.takeTheInvoiceForTheOneOfTheCall()
  let invoiceNo = try members.numberOfInvoice()
  return EcpayIssueInvoiceOutput(
    rtnMsg: members.rtnMsg(),
    invoiceNo: invoiceNo,
    invoiceDate: try members.string("InvoiceDate"),
    randomNumber: try members.string("RandomNumber"))
}

/// Refuses a reply to `call` whose `answered` is not `asked`, the `member` that the call named its invoice by. ECPay's
/// document of `Issue` takes 123abc456 and 123ABC456 as one RelateNumber.
private func checkReply(
  to call: EcpayCall, isAbout asked: String, member: String, answered: String
) throws(EcpayError) {
  guard asciiLowercased(asked.utf8) == asciiLowercased(answered.utf8) else {
    throw .replyForAnotherInvoice(
      call: call, member: member, asked: asked, answered: answered.isEmpty ? nil : answered)
  }
}

/// `value`, the `Data` that `Invalid` answered about the invoice `asked`. One that names another invoice is refused; one
/// that names none is about the invoice asked for, as its `RtnCode` of 1 says that this is voided. Nothing that may be of
/// another kind is read after its number, so no error is thrown that could say that the number is the invoice's asked for.
func decodeVoidInvoiceOutput(
  _ value: JSONValue, askedFor asked: String
) throws(EcpayError) -> EcpayVoidInvoiceOutput {
  let members = try ReplyMembers(value, of: .invalid)
  let rtnCode = try members.rtnCode()
  guard rtnCode == 1 else {
    throw .api(call: .invalid, code: rtnCode, message: members.rtnMsg())
  }
  let invoiceNo = try members.string("InvoiceNo")
  if !invoiceNo.isEmpty {
    try checkReply(to: .invalid, isAbout: asked, member: "InvoiceNo", answered: invoiceNo)
  }
  return EcpayVoidInvoiceOutput(rtnMsg: members.rtnMsg(), invoiceNo: invoiceNo)
}

/// `value`, the `Data` that `GetIssue` answered `query` with: an invoice (`RtnCode` 1), or that there is none (2), beside
/// which nothing but ECPay's message is read. One with an invoice is about the invoice of the query, or it is refused before
/// the rest of it is read; and it gives the invoice's number and says whether that stands, or it is refused too.
func decodeLookUpInvoiceOutput(
  _ value: JSONValue, askedFor query: EcpayLookUpInvoiceQuery
) throws(EcpayError) -> EcpayLookUpInvoiceOutput {
  var members = try ReplyMembers(value, of: .getIssue)
  let rtnCode = try members.rtnCode()
  if rtnCode == 2 { return .noInvoice(message: members.rtnMsg()) }
  guard rtnCode == 1 else {
    throw .api(call: .getIssue, code: rtnCode, message: members.rtnMsg())
  }
  switch query {
  case .relateNumber(let asked):
    try checkReply(
      to: .getIssue, isAbout: asked, member: "RelateNumber",
      answered: try members.string("IIS_Relate_Number"))
  case .invoice(let asked):
    // One with no number is no other invoice's: `foundInvoice` refuses it, by an error with what the answer does say.
    if let answered = textThatIsThere("IIS_Number", in: value) {
      try checkReply(to: .getIssue, isAbout: asked.number, member: "InvoiceNo", answered: answered)
    }
  }
  members.takeTheInvoiceForTheOneOfTheCall()
  return .invoice(try foundInvoice(members))
}

/// The invoice of `members`, an answer of `GetIssue` that is known to be about the invoice of the query.
private func foundInvoice(_ members: ReplyMembers) throws(EcpayError) -> EcpayFoundInvoice {
  let number = try members.numberOfInvoice()
  return EcpayFoundInvoice(
    standing: try members.standing(),
    rtnMsg: members.rtnMsg(),
    iisMerID: members.loose("IIS_Mer_ID"),
    channelPartner: try members.string("ChannelPartner"),
    iisNumber: number,
    iisRelateNumber: try members.string("IIS_Relate_Number"),
    iisCustomerID: try members.string("IIS_Customer_ID"),
    iisIdentifier: try members.string("IIS_Identifier"),
    iisCustomerName: try members.string("IIS_Customer_Name"),
    iisCustomerAddr: try members.string("IIS_Customer_Addr"),
    iisCustomerPhone: try members.string("IIS_Customer_Phone"),
    iisCustomerEmail: try members.string("IIS_Customer_Email"),
    iisClearanceMark: try members.string("IIS_Clearance_Mark"),
    iisType: try members.string("IIS_Type"),
    iisCategory: members.loose("IIS_Category"),
    iisTaxType: try members.string("IIS_Tax_Type"),
    zeroTaxRateReason: try members.string("ZeroTaxRateReason"),
    specialTaxType: members.loose("SpecialTaxType"),
    iisTaxRate: members.loose("IIS_Tax_Rate"),
    iisTaxAmount: members.loose("IIS_Tax_Amount"),
    iisSalesAmount: members.loose("IIS_Sales_Amount"),
    iisCheckNumber: try members.string("IIS_Check_Number"),
    iisCarrierType: try members.string("IIS_Carrier_Type"),
    iisCarrierNum: try members.string("IIS_Carrier_Num"),
    iisLoveCode: try members.string("IIS_Love_Code"),
    iisIP: try members.string("IIS_IP"),
    iisCreateDate: try members.string("IIS_Create_Date"),
    iisIssueStatus: members.loose("IIS_Issue_Status"),
    iisInvalidStatus: members.loose("IIS_Invalid_Status"),
    iisUploadStatus: members.loose("IIS_Upload_Status"),
    iisUploadDate: try members.string("IIS_Upload_Date"),
    iisTurnkeyStatus: try members.string("IIS_Turnkey_Status"),
    iisRemainAllowanceAmt: members.loose("IIS_Remain_Allowance_Amt"),
    iisPrintFlag: try members.string("IIS_Print_Flag"),
    iisAwardFlag: members.loose("IIS_Award_Flag"),
    iisAwardType: members.loose("IIS_Award_Type"),
    items: try members.items(),
    iisRandomNumber: try members.string("IIS_Random_Number"),
    invoiceRemark: try members.string("InvoiceRemark"),
    posBarCode: try members.string("PosBarCode"),
    qrCodeLeft: try members.string("QRCode_Left"),
    qrCodeRight: try members.string("QRCode_Right"))
}
