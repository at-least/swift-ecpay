/// How an invoice is taxed. Each case but `other` is a combination that ECPay's document of `Issue` takes
/// (https://developers.ecpay.com.tw/7896/, read 2026-12-26), and gives the five members in which ECPay reads it: `InvType`,
/// `TaxType`, `SpecialTaxType`, `ClearanceMark` and `ZeroTaxRateReason`.
///
/// Refused by `EcpayError.validation` before anything is sent are a `kind` outside 1 to 8, a `reason` outside 71 to 79, a
/// `clearanceMark` that is empty, and an invoice of `InvType` 08 whose `taxAmount` is not 0. The rest is ECPay's to judge: an
/// `EcpayInvType` or an `EcpayClearanceMark` that a program made with `init(rawValue:)` is sent as it is.
public enum EcpayInvoiceTax: Equatable, Sendable {
  /// 應稅: `InvType` 07 and `TaxType` 1.
  case dutiable
  /// 零稅率: `InvType` 07 and `TaxType` 2.
  case zeroRate(EcpayZeroRate)
  /// 免稅: `TaxType` 3 and `SpecialTaxType` 8, on an invoice of either `InvType`, `general` or `special`. One of `special` needs
  /// a `taxAmount` of 0, as every 特種稅額發票 does. For one of `general` ECPay's document does not say whether that note is
  /// meant for it, as it has the `SpecialTaxType` of one and not the `InvType`, nor what ECPay computes where the `taxAmount`
  /// is nil: either is sent as it is given.
  case free(EcpayInvType)
  /// 應稅(特種稅率): `InvType` 08 and `TaxType` 4. `kind` is the `SpecialTaxType`, from 1 to 8: the kind of business whose rate
  /// it is, by the list in ECPay's document. The invoice's `taxAmount` has to be 0.
  case special(kind: Int)
  /// 混合應稅與免稅或零稅率: `InvType` 07 and `TaxType` 9. ECPay then requires an `itemTaxType` of each item: some are dutiable, and
  /// the others are all free or all zero-rated. `zeroRate` is given where they are zero-rated, and nil where they are free.
  case mixed(zeroRate: EcpayZeroRate?)
  /// The five members as they are, for ECPay to judge, with any `taxAmount`: for a combination that a later document of
  /// ECPay's allows.
  case other(EcpayTaxMembers)

  /// The five members as `Issue` takes them. Throws where the case holds what ECPay's document does not have.
  func members() throws(EcpayError) -> EcpayTaxMembers {
    switch self {
    case .dutiable:
      return EcpayTaxMembers(taxType: .dutiable, invType: .general)
    case .zeroRate(let zeroRate):
      return try zeroRate.members(taxType: .zeroRate)
    case .free(let invType):
      return EcpayTaxMembers(taxType: .free, specialTaxType: 8, invType: invType)
    case .special(let kind):
      guard (1...8).contains(kind) else {
        throw .validation(
          call: .issue,
          "the SpecialTaxType of a special tax is \(kind): give the kind of business whose rate it is, from 1 to 8, by the list in ECPay's document of Issue (7896)"
        )
      }
      return EcpayTaxMembers(
        taxType: .specialDutiable, specialTaxType: Int64(kind), invType: .special)
    case .mixed(zeroRate: nil):
      return EcpayTaxMembers(taxType: .mixed, invType: .general)
    case .mixed(zeroRate: let zeroRate?):
      return try zeroRate.members(taxType: .mixed)
    case .other(let members):
      return members
    }
  }

  /// Throws where the invoice is a 特種稅額發票 and `taxAmount` is not 0, nil too: ECPay's document of `Issue` has a note under
  /// `TaxAmount`, 特種稅額發票請直接帶0, and the `InvType` it names 特種稅額 is 08.
  func check(taxAmount: Int64?) throws(EcpayError) {
    let isOfSpecialTax =
      switch self {
      case .special: true
      case .free(let invType): invType == .special
      case .dutiable, .zeroRate, .mixed, .other: false
      }
    guard isOfSpecialTax, taxAmount != 0 else { return }
    throw .validation(
      call: .issue,
      "the TaxAmount of a special tax invoice (特種稅額發票, InvType 08) is \(taxAmount.map { String($0) } ?? "left out"): give taxAmount: 0, which ECPay's document of Issue (7896) wants of each"
    )
  }
}

/// What ECPay requires of an invoice that is zero-rated, or that has zero-rated items.
public struct EcpayZeroRate: Equatable, Sendable {
  /// Whether the goods leave through customs, which ECPay requires.
  public var clearanceMark: EcpayClearanceMark
  /// `ZeroTaxRateReason` (零稅率原因), from 71 to 79 by the list in ECPay's document. Nil leaves it empty, which ECPay takes
  /// where its merchant console (廠商後台) has one set, and refuses where it has none.
  public var reason: Int?

  public init(clearanceMark: EcpayClearanceMark, reason: Int?) {
    self.clearanceMark = clearanceMark
    self.reason = reason
  }

  fileprivate func members(taxType: EcpayTaxType) throws(EcpayError) -> EcpayTaxMembers {
    guard clearanceMark != .unset else {
      throw .validation(
        call: .issue,
        "the ClearanceMark of a zero rate is empty: give .viaCustoms or .notViaCustoms")
    }
    if let reason, !(71...79).contains(reason) {
      throw .validation(
        call: .issue,
        "the ZeroTaxRateReason is \(reason): give one from 71 to 79, by the list in ECPay's document of Issue (7896), or nil where ECPay's merchant console has one set"
      )
    }
    return EcpayTaxMembers(
      taxType: taxType, clearanceMark: clearanceMark,
      zeroTaxRateReason: reason.map { String($0) } ?? "", invType: .general)
  }
}

/// The five members of ECPay's `Issue` that say how an invoice is taxed, each written as it is. An `EcpayInvoiceTax` gives
/// them for each combination that ECPay's document takes; `.other(_:)` takes any.
public struct EcpayTaxMembers: Equatable, Sendable {
  public var taxType: EcpayTaxType
  public var clearanceMark: EcpayClearanceMark
  public var zeroTaxRateReason: String
  public var specialTaxType: Int64
  public var invType: EcpayInvType

  /// ECPay requires `taxType` and `invType` of every invoice.
  public init(
    taxType: EcpayTaxType,
    clearanceMark: EcpayClearanceMark = .unset,
    zeroTaxRateReason: String = "",
    specialTaxType: Int64 = 0,
    invType: EcpayInvType
  ) {
    self.taxType = taxType
    self.clearanceMark = clearanceMark
    self.zeroTaxRateReason = zeroTaxRateReason
    self.specialTaxType = specialTaxType
    self.invType = invType
  }

  public static func == (a: Self, b: Self) -> Bool {
    sameBytes(a.zeroTaxRateReason, b.zeroTaxRateReason) && a.taxType == b.taxType
      && a.clearanceMark == b.clearanceMark && a.specialTaxType == b.specialTaxType
      && a.invType == b.invType
  }
}
