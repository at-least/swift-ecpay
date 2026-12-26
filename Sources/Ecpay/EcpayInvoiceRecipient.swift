/// Who gets an invoice, and in what form: printed, kept in a carrier (載具) or donated. Each case but `other` is a combination
/// that ECPay's document of `Issue` takes (https://developers.ecpay.com.tw/7896/, read 2026-12-26), and gives the nine members
/// in which ECPay reads it: `CustomerIdentifier`, `CustomerName`, `CustomerAddr`, `Print`, `Donation`, `LoveCode`,
/// `CarrierType`, `CarrierNum` and `CarrierNum2`.
///
/// A text that a case needs and that is empty is refused by `EcpayError.validation` before anything is sent, as it would make
/// another combination of the case: a business with no tax ID is a person. A `name` or an `address` that a case can be without
/// is nil where it is not given. The form of a text is ECPay's to judge: a tax ID that is not eight digits is sent as it is.
public enum EcpayInvoiceRecipient: Equatable, Sendable {
  /// Donated (捐贈) to the organisation of `loveCode`, three to seven digits, and not printed. `carrier` is the one that the
  /// invoice was in before the buyer donated it, nil where it was in none.
  case donation(
    loveCode: String, carrier: EcpayCarrier?, name: String? = nil, address: String? = nil)
  /// A buyer with no tax ID, whose invoice is not printed. `carrier` is where it is kept, nil for an invoice in none.
  case person(carrier: EcpayCarrier?, name: String? = nil, address: String? = nil)
  /// A buyer with no tax ID, whose invoice the shop prints: it is in no carrier.
  case printed(name: String, address: String)
  /// A business by its tax ID (統一編號), eight digits, and the name that it is registered with, whose invoice the shop prints.
  /// `mobileBarcode` is the one carrier that a printed invoice may be in too, nil for none.
  case business(taxID: String, name: String, address: String, mobileBarcode: String?)
  /// A business as in `business`, whose invoice is kept in `carrier` and not printed: `Print` 0 is sent.
  ///
  /// Where ECPay's document lists the `Print` that goes with a tax ID, it names no carrier and the carriers 1, 2 and 3, and is
  /// silent on `easyCard` (4) and `iPass` (5). `Print` 0 is what the rest of it leaves for the two: it has a printed invoice
  /// with a tax ID in no carrier but a mobile barcode (3), and one that is not printed in any carrier that is not empty. That
  /// ECPay issues an invoice with a tax ID in either of the two, it nowhere says by name.
  case businessInCarrier(
    taxID: String, name: String, carrier: EcpayCarrier, address: String? = nil)
  /// The nine members as they are, for ECPay to judge: for a combination that a later document of ECPay's allows.
  case other(EcpayRecipientMembers)

  public static func == (a: Self, b: Self) -> Bool {
    switch (a, b) {
    case (
      .donation(let loveCodeA, let carrierA, let nameA, let addressA),
      .donation(let loveCodeB, let carrierB, let nameB, let addressB)
    ):
      sameBytes(loveCodeA, loveCodeB) && carrierA == carrierB && sameBytes(nameA, nameB)
        && sameBytes(addressA, addressB)
    case (
      .person(let carrierA, let nameA, let addressA), .person(let carrierB, let nameB, let addressB)
    ):
      carrierA == carrierB && sameBytes(nameA, nameB) && sameBytes(addressA, addressB)
    case (.printed(let nameA, let addressA), .printed(let nameB, let addressB)):
      sameBytes(nameA, nameB) && sameBytes(addressA, addressB)
    case (
      .business(let taxIDA, let nameA, let addressA, let mobileBarcodeA),
      .business(let taxIDB, let nameB, let addressB, let mobileBarcodeB)
    ):
      sameBytes([taxIDA, nameA, addressA], [taxIDB, nameB, addressB])
        && sameBytes(mobileBarcodeA, mobileBarcodeB)
    case (
      .businessInCarrier(let taxIDA, let nameA, let carrierA, let addressA),
      .businessInCarrier(let taxIDB, let nameB, let carrierB, let addressB)
    ):
      sameBytes([taxIDA, nameA], [taxIDB, nameB]) && carrierA == carrierB
        && sameBytes(addressA, addressB)
    case (.other(let a), .other(let b)): a == b
    case (.donation, _), (.person, _), (.printed, _), (.business, _), (.businessInCarrier, _),
      (.other, _):
      false
    }
  }

  /// The nine members as `Issue` takes them. Throws where a text that the case needs is empty.
  func members() throws(EcpayError) -> EcpayRecipientMembers {
    switch self {
    case .donation(let loveCode, let carrier, let name, let address):
      var members = EcpayRecipientMembers(
        customerName: name ?? "", customerAddr: address ?? "", print: .no, donation: .yes,
        loveCode: try needed(
          loveCode, "LoveCode of a donation",
          "the code of the organisation that gets it, three to seven digits"))
      try members.keep(in: carrier)
      return members
    case .person(let carrier, let name, let address):
      var members = EcpayRecipientMembers(
        customerName: name ?? "", customerAddr: address ?? "", print: .no, donation: .no)
      try members.keep(in: carrier)
      return members
    case .printed(let name, let address):
      return EcpayRecipientMembers(
        customerName: try nameToPrint(name), customerAddr: try addressToPrint(address),
        print: .yes, donation: .no)
    case .business(let taxID, let name, let address, let mobileBarcode):
      var members = EcpayRecipientMembers(
        customerIdentifier: try taxIDOfABusiness(taxID), customerName: try nameToPrint(name),
        customerAddr: try addressToPrint(address), print: .yes, donation: .no)
      try members.keep(in: mobileBarcode.map { .mobileBarcode($0) })
      return members
    case .businessInCarrier(let taxID, let name, let carrier, let address):
      var members = EcpayRecipientMembers(
        customerIdentifier: try taxIDOfABusiness(taxID),
        customerName: try needed(
          name, "CustomerName of a business", "the name that its tax ID is registered with"),
        customerAddr: address ?? "", print: .no, donation: .no)
      try members.keep(in: carrier)
      return members
    case .other(let members):
      return members
    }
  }
}

/// A carrier (載具) that an invoice is kept in, with what `CarrierNum` and `CarrierNum2` say of it. A text that is empty is
/// refused by `EcpayError.validation` before anything is sent.
public enum EcpayCarrier: Equatable, Sendable {
  /// 綠界電子發票載具 (`CarrierType` 1), which ECPay numbers itself by the buyer's email or phone number.
  case ecpay
  /// 自然人憑證 (2) by its number: two capital letters and 14 digits.
  case citizenCertificate(String)
  /// 手機條碼 (3) by its code: a `/` and seven characters.
  case mobileBarcode(String)
  /// 悠遊卡 (4) by the hidden id (隱碼) of the card itself, which a reader reads, and the id printed on it (顯碼). ECPay checks
  /// neither.
  case easyCard(hiddenID: String, printedID: String)
  /// 一卡通 (5), by its two ids as for `easyCard`.
  case iPass(hiddenID: String, printedID: String)

  public static func == (a: Self, b: Self) -> Bool {
    switch (a, b) {
    case (.ecpay, .ecpay): true
    case (.citizenCertificate(let a), .citizenCertificate(let b)),
      (.mobileBarcode(let a), .mobileBarcode(let b)):
      sameBytes(a, b)
    case (.easyCard(let hiddenA, let printedA), .easyCard(let hiddenB, let printedB)),
      (.iPass(let hiddenA, let printedA), .iPass(let hiddenB, let printedB)):
      sameBytes(hiddenA, hiddenB) && sameBytes(printedA, printedB)
    case (.ecpay, _), (.citizenCertificate, _), (.mobileBarcode, _), (.easyCard, _), (.iPass, _):
      false
    }
  }
}

/// The nine members of ECPay's `Issue` that say who gets an invoice, and in what form, each written as it is. An
/// `EcpayInvoiceRecipient` gives them for each combination that ECPay's document takes; `.other(_:)` takes any.
public struct EcpayRecipientMembers: Equatable, Sendable {
  public var customerIdentifier: String
  public var customerName: String
  public var customerAddr: String
  public var print: EcpayPrintMark
  public var donation: EcpayDonation
  public var loveCode: String
  public var carrierType: EcpayCarrierType
  public var carrierNum: String
  public var carrierNum2: String

  /// ECPay requires `print` and `donation` of every invoice.
  public init(
    customerIdentifier: String = "",
    customerName: String = "",
    customerAddr: String = "",
    print: EcpayPrintMark,
    donation: EcpayDonation,
    loveCode: String = "",
    carrierType: EcpayCarrierType = .unset,
    carrierNum: String = "",
    carrierNum2: String = ""
  ) {
    self.customerIdentifier = customerIdentifier
    self.customerName = customerName
    self.customerAddr = customerAddr
    self.print = print
    self.donation = donation
    self.loveCode = loveCode
    self.carrierType = carrierType
    self.carrierNum = carrierNum
    self.carrierNum2 = carrierNum2
  }

  public static func == (a: Self, b: Self) -> Bool {
    sameBytes(a.texts, b.texts) && a.print == b.print && a.donation == b.donation
      && a.carrierType == b.carrierType
  }

  private var texts: [String] {
    [customerIdentifier, customerName, customerAddr, loveCode, carrierNum, carrierNum2]
  }

  /// Writes the three members of `carrier`, which nil leaves empty.
  fileprivate mutating func keep(in carrier: EcpayCarrier?) throws(EcpayError) {
    switch carrier {
    case nil: return
    case .ecpay: carrierType = .ecpay
    case .citizenCertificate(let number):
      carrierType = .citizenCertificate
      carrierNum = try needed(
        number, "CarrierNum of a citizen certificate",
        "its number, two capital letters and 14 digits"
      )
    case .mobileBarcode(let code):
      carrierType = .mobileBarcode
      carrierNum = try needed(
        code, "CarrierNum of a mobile barcode", "its code, a / and seven characters")
    case .easyCard(let hiddenID, let printedID):
      carrierType = .easyCard
      carrierNum = try needed(hiddenID, "CarrierNum of an EasyCard", "the hidden id of the card")
      carrierNum2 = try needed(
        printedID, "CarrierNum2 of an EasyCard", "the id printed on the card")
    case .iPass(let hiddenID, let printedID):
      carrierType = .iPass
      carrierNum = try needed(hiddenID, "CarrierNum of an iPASS", "the hidden id of the card")
      carrierNum2 = try needed(printedID, "CarrierNum2 of an iPASS", "the id printed on the card")
    }
  }
}

/// `text`, which is refused where it is empty. The error says that `member` is, and to give `wanted`.
private func needed(
  _ text: String, _ member: String, _ wanted: String
) throws(EcpayError) -> String {
  guard !text.isEmpty else {
    throw .validation(call: .issue, "the \(member) is empty: give \(wanted)")
  }
  return text
}

private func taxIDOfABusiness(_ taxID: String) throws(EcpayError) -> String {
  try needed(
    taxID, "CustomerIdentifier of a business",
    "its tax ID, eight digits, or make the recipient a .person or .printed where it has none")
}

private func nameToPrint(_ name: String) throws(EcpayError) -> String {
  try needed(
    name, "CustomerName of a printed invoice", "the buyer's name, which ECPay requires of one")
}

private func addressToPrint(_ address: String) throws(EcpayError) -> String {
  try needed(
    address, "CustomerAddr of a printed invoice",
    "the buyer's address, which ECPay requires of one")
}
