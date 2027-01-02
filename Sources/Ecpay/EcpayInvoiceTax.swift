/// How an invoice is taxed. Each case but `other` is a combination that ECPay's document of `Issue` takes
/// (https://developers.ecpay.com.tw/7896/, read 2026-12-26), and gives the six members in which ECPay reads it: `InvType`,
/// `TaxType`, `SpecialTaxType`, `ClearanceMark`, `ZeroTaxRateReason` and `TaxAmount`.
///
/// A `taxAmount` is the tax in the invoice's `salesAmount`. Nil leaves `TaxAmount` out, and ECPay computes the tax; 0 declares
/// that it is 0, and any other number that it is that: ECPay's document allows a difference of 1 from the tax by the rules
/// (電子發票實施作業要點). A special tax invoice (特種稅額發票), one of `InvType` 08, takes none: the document wants a 0 of each
/// (特種稅額發票請直接帶0), which `freeSpecial` and `special` send.
public enum EcpayInvoiceTax: Equatable, Sendable {
  /// 應稅: `InvType` 07 and `TaxType` 1.
  case dutiable(taxAmount: Int64? = nil)
  /// 零稅率: `InvType` 07 and `TaxType` 2.
  case zeroRate(EcpayZeroRate, taxAmount: Int64? = nil)
  /// 免稅, on an invoice of 一般稅額: `InvType` 07, `TaxType` 3 and `SpecialTaxType` 8. ECPay's document does not say whether its
  /// note that wants a `TaxAmount` of 0 is meant for this one too, as it has the `SpecialTaxType` of a special tax invoice and
  /// not the `InvType`, nor what ECPay computes where the `taxAmount` is nil: either is sent as it is given.
  case freeGeneral(taxAmount: Int64? = nil)
  /// 免稅, on a special tax invoice (特種稅額發票): `InvType` 08, `TaxType` 3 and `SpecialTaxType` 8. `TaxAmount` 0 is always sent.
  case freeSpecial
  /// 應稅(特種稅率), on a special tax invoice (特種稅額發票): `InvType` 08 and `TaxType` 4, with `kind` as the `SpecialTaxType`.
  /// `TaxAmount` 0 is always sent.
  case special(kind: EcpaySpecialTaxKind)
  /// 混合應稅與免稅或零稅率: `InvType` 07 and `TaxType` 9. ECPay then requires an `itemTaxType` of each item: some are dutiable, and
  /// the others are all free or all zero-rated. `zeroRate` is given where they are zero-rated, and nil where they are free.
  case mixed(zeroRate: EcpayZeroRate?, taxAmount: Int64? = nil)
  /// The six members as they are, for ECPay to judge: for a combination that a later document of ECPay's allows.
  case other(EcpayTaxMembers)

  func members() -> EcpayTaxMembers {
    switch self {
    case .dutiable(let taxAmount):
      EcpayTaxMembers(taxType: .dutiable, invType: .general, taxAmount: taxAmount)
    case .zeroRate(let zeroRate, let taxAmount):
      zeroRate.members(taxType: .zeroRate, taxAmount: taxAmount)
    case .freeGeneral(let taxAmount):
      EcpayTaxMembers(taxType: .free, specialTaxType: 8, invType: .general, taxAmount: taxAmount)
    case .freeSpecial:
      EcpayTaxMembers(taxType: .free, specialTaxType: 8, invType: .special, taxAmount: 0)
    case .special(let kind):
      EcpayTaxMembers(
        taxType: .specialDutiable, specialTaxType: kind.rawValue, invType: .special, taxAmount: 0)
    case .mixed(zeroRate: nil, let taxAmount):
      EcpayTaxMembers(taxType: .mixed, invType: .general, taxAmount: taxAmount)
    case .mixed(zeroRate: let zeroRate?, let taxAmount):
      zeroRate.members(taxType: .mixed, taxAmount: taxAmount)
    case .other(let members):
      members
    }
  }
}

/// The kind of business, or of its income, whose special tax rate (特種稅率) an invoice has: the `SpecialTaxType` of an invoice
/// of `TaxType` 4, by the list in ECPay's document of `Issue` (https://developers.ecpay.com.tw/7896/).
public enum EcpaySpecialTaxKind: Int64, Equatable, Sendable {
  /// 酒家及有陪侍服務之茶室、咖啡廳、酒吧: 25%.
  case hostessVenue = 1
  /// 夜總會、有娛樂節目之餐飲店: 15%.
  case nightclub = 2
  /// 銀行業、保險業、信託投資業、證券業、期貨業、票券業及典當業之專屬本業收入, but for 銀行業、保險業經營銀行、保險本業收入: 2%.
  case financialCoreIncome = 3
  /// 保險業之再保費收入: 1%.
  case reinsurancePremium = 4
  /// 銀行業、保險業、信託投資業、證券業、期貨業、票券業及典當業之非專屬本業收入: 5%.
  case financialNonCoreIncome = 5
  /// 銀行業、保險業經營銀行、保險本業收入, of sales from July 2014 (民國 103 年 7 月) on: 5%.
  case bankingAndInsuranceCoreIncome = 6
  /// 銀行業、保險業經營銀行、保險本業收入, of sales until June 2014 (民國 103 年 6 月): 5%.
  case bankingAndInsuranceCoreIncomeUntilJune2014 = 7
  /// 空白為免稅或非銷項特種稅額之資料: free of tax, or no special tax of a sale. It has no rate.
  case freeOrNoSpecialTaxOfASale = 8
}

/// What ECPay requires of an invoice that is zero-rated, or that has zero-rated items.
public struct EcpayZeroRate: Equatable, Sendable {
  /// Whether the goods leave through customs, which ECPay requires.
  public var clearanceMark: EcpayCustomsClearance
  /// Nil leaves `ZeroTaxRateReason` empty, which ECPay takes where its merchant console (廠商後台) has one set, and refuses where
  /// it has none.
  public var reason: EcpayZeroTaxRateReason?

  public init(clearanceMark: EcpayCustomsClearance, reason: EcpayZeroTaxRateReason?) {
    self.clearanceMark = clearanceMark
    self.reason = reason
  }

  fileprivate func members(taxType: EcpayTaxType, taxAmount: Int64?) -> EcpayTaxMembers {
    EcpayTaxMembers(
      taxType: taxType, clearanceMark: EcpayClearanceMark(rawValue: clearanceMark.rawValue),
      zeroTaxRateReason: reason?.rawValue ?? "", invType: .general, taxAmount: taxAmount)
  }
}

/// The `ClearanceMark` (通關方式) of a zero rate. `EcpayTaxMembers` has an `EcpayClearanceMark`, which can be empty or any other.
public enum EcpayCustomsClearance: String, Equatable, Sendable {
  /// 非經海關出口
  case notViaCustoms = "1"
  /// 經海關出口
  case viaCustoms = "2"
}

/// The `ZeroTaxRateReason` (零稅率原因) of a zero rate, by the list in ECPay's document of `Issue`
/// (https://developers.ecpay.com.tw/7896/): 71 to 79 are the nine subparagraphs of article 7 of the VAT act
/// (加值型及非加值型營業稅法第 7 條).
public enum EcpayZeroTaxRateReason: String, Equatable, Sendable {
  /// 第一款: 外銷貨物.
  case exportedGoods = "71"
  /// 第二款: 與外銷有關之勞務，或在國內提供而在國外使用之勞務.
  case exportRelatedServices = "72"
  /// 第三款: 依法設立之免稅商店銷售與過境或出境旅客之貨物.
  case dutyFreeShopGoods = "73"
  /// 第四款: 銷售與保稅區營業人供營運之貨物或勞務.
  case suppliesToBondedAreaBusinesses = "74"
  /// 第五款: 國際間之運輸. The act has a condition for a foreign carrier.
  case internationalTransport = "75"
  /// 第六款: 國際運輸用之船舶、航空器及遠洋漁船.
  case internationalTransportCraft = "76"
  /// 第七款: 銷售與國際運輸用之船舶、航空器及遠洋漁船所使用之貨物或修繕勞務.
  case suppliesToInternationalTransportCraft = "77"
  /// 第八款: 保稅區營業人銷售與課稅區營業人未輸往課稅區而直接出口之貨物.
  case bondedAreaGoodsExportedDirectly = "78"
  /// 第九款: 保稅區營業人銷售與課稅區營業人存入自由港區事業或海關管理之保稅倉庫、物流中心以供外銷之貨物.
  case bondedAreaGoodsStoredForExport = "79"
}

/// The six members of ECPay's `Issue` that say how an invoice is taxed, each written as it is. An `EcpayInvoiceTax` gives
/// them for each combination that ECPay's document takes; `.other(_:)` takes any.
public struct EcpayTaxMembers: Equatable, Sendable {
  public var taxType: EcpayTaxType
  public var clearanceMark: EcpayClearanceMark
  public var zeroTaxRateReason: String
  public var specialTaxType: Int64
  public var invType: EcpayInvType
  /// Nil leaves `TaxAmount` out.
  public var taxAmount: Int64?

  /// ECPay requires `taxType` and `invType` of every invoice.
  public init(
    taxType: EcpayTaxType,
    clearanceMark: EcpayClearanceMark = .unset,
    zeroTaxRateReason: String = "",
    specialTaxType: Int64 = 0,
    invType: EcpayInvType,
    taxAmount: Int64? = nil
  ) {
    self.taxType = taxType
    self.clearanceMark = clearanceMark
    self.zeroTaxRateReason = zeroTaxRateReason
    self.specialTaxType = specialTaxType
    self.invType = invType
    self.taxAmount = taxAmount
  }

  public static func == (a: Self, b: Self) -> Bool {
    sameBytes(a.zeroTaxRateReason, b.zeroTaxRateReason) && a.taxType == b.taxType
      && a.clearanceMark == b.clearanceMark && a.specialTaxType == b.specialTaxType
      && a.invType == b.invType && a.taxAmount == b.taxAmount
  }
}
