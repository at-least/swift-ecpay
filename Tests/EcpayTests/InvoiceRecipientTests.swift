import Testing

@testable import Ecpay

/// Texts that are nobody's: only what ECPay's document says of their form.
private let certificate = EcpayCarrier.citizenCertificate("AB12345678901234")
private let barcode = EcpayCarrier.mobileBarcode("/ABC+.-1")
private let easyCard = EcpayCarrier.easyCard(hiddenID: "hidden1", printedID: "printed1")
private let iPass = EcpayCarrier.iPass(hiddenID: "hidden2", printedID: "printed2")

@Suite struct InvoiceRecipientTests {
  /// The nine members of `Issue` that say who gets an invoice, in the order of the payload.
  private static let names = [
    "CustomerIdentifier", "CustomerName", "CustomerAddr", "Print", "Donation", "LoveCode",
    "CarrierType", "CarrierNum", "CarrierNum2",
  ]

  // By ECPay's document of Issue (https://developers.ecpay.com.tw/7896/, read 2026-12-26):
  // - Donation 1: LoveCode, Print 0 and no CustomerIdentifier; a CarrierType is the one the invoice was in before.
  // - a CustomerIdentifier: Donation 0; Print 1 with no CarrierType, 0 with 1 or 2, 0 or 1 with 3. With Print 1 the CarrierType
  //   is 3 or empty, and with Print 0 it is not empty. Of the CarrierType 4 and 5 the list of Print says nothing.
  // - Print 1: CustomerName and CustomerAddr.
  // - CarrierNum is empty for CarrierType 1, and CarrierNum2 is given for 4 and 5 alone.
  @Test func eachRecipientWritesTheNineMembersThatECPaysDocumentTakesOfIt() throws {
    let recipients: [(recipient: EcpayInvoiceRecipient, members: [String])] = [
      (
        .donation(loveCode: "168001", carrier: nil),
        ["", "", "", "0", "1", "168001", "", "", ""]
      ),
      (
        .donation(loveCode: "168001", carrier: .ecpay, name: "n", address: "a"),
        ["", "n", "a", "0", "1", "168001", "1", "", ""]
      ),
      (
        .donation(loveCode: "168001", carrier: barcode),
        ["", "", "", "0", "1", "168001", "3", "/ABC+.-1", ""]
      ),
      (.person(carrier: nil), ["", "", "", "0", "0", "", "", "", ""]),
      (.person(carrier: .ecpay), ["", "", "", "0", "0", "", "1", "", ""]),
      (
        .person(carrier: certificate, name: "n", address: "a"),
        ["", "n", "a", "0", "0", "", "2", "AB12345678901234", ""]
      ),
      (.person(carrier: barcode), ["", "", "", "0", "0", "", "3", "/ABC+.-1", ""]),
      (.person(carrier: easyCard), ["", "", "", "0", "0", "", "4", "hidden1", "printed1"]),
      (.person(carrier: iPass), ["", "", "", "0", "0", "", "5", "hidden2", "printed2"]),
      (.printed(name: "n", address: "a"), ["", "n", "a", "1", "0", "", "", "", ""]),
      (
        .business(taxID: "12345678", name: "n", address: "a", mobileBarcode: nil),
        ["12345678", "n", "a", "1", "0", "", "", "", ""]
      ),
      (
        .business(taxID: "12345678", name: "n", address: "a", mobileBarcode: "/ABC+.-1"),
        ["12345678", "n", "a", "1", "0", "", "3", "/ABC+.-1", ""]
      ),
      (
        .businessInCarrier(taxID: "12345678", name: "n", carrier: .ecpay),
        ["12345678", "n", "", "0", "0", "", "1", "", ""]
      ),
      (
        .businessInCarrier(taxID: "12345678", name: "n", carrier: certificate, address: "a"),
        ["12345678", "n", "a", "0", "0", "", "2", "AB12345678901234", ""]
      ),
      (
        .businessInCarrier(taxID: "12345678", name: "n", carrier: barcode),
        ["12345678", "n", "", "0", "0", "", "3", "/ABC+.-1", ""]
      ),
      // The document's list of the Print that goes with a tax ID is silent on the CarrierType 4 and 5. Print 0 is what is left
      // by its other rule, that a printed invoice with a tax ID is in no carrier but 3.
      (
        .businessInCarrier(taxID: "12345678", name: "n", carrier: easyCard),
        ["12345678", "n", "", "0", "0", "", "4", "hidden1", "printed1"]
      ),
      (
        .businessInCarrier(taxID: "12345678", name: "n", carrier: iPass),
        ["12345678", "n", "", "0", "0", "", "5", "hidden2", "printed2"]
      ),
      // no tax ID by the document, which has eight digits: its form is ECPay's to judge
      (
        .business(taxID: "1234567X", name: "n", address: "a", mobileBarcode: nil),
        ["1234567X", "n", "a", "1", "0", "", "", "", ""]
      ),
      // the document takes none of these: they are written as they are given
      (
        .other(
          EcpayRecipientMembers(
            customerIdentifier: "1", customerName: "2", customerAddr: "3",
            print: EcpayPrintMark(rawValue: "4"), donation: EcpayDonation(rawValue: "5"),
            loveCode: "6", carrierType: EcpayCarrierType(rawValue: "7"), carrierNum: "8",
            carrierNum2: "9")),
        ["1", "2", "3", "4", "5", "6", "7", "8", "9"]
      ),
      (.other(blankRecipientMembers()), ["", "", "", "", "", "", "", "", ""]),
    ]
    for (recipient, want) in recipients {
      let payload = try blankIssueInput { $0.recipient = recipient }.wireJSON(merchantID: "")
      #expect(Self.names.map { payload.member($0) } == want.map { .string($0) }, "\(recipient)")
    }
  }

  @Test func anEmptyTextThatARecipientNeedsIsRefusedBeforeAnythingIsSent() async throws {
    let taxID =
      "the CustomerIdentifier of a business is empty: give its tax ID, eight digits, or make the recipient a .person or .printed where it has none"
    let name =
      "the CustomerName of a printed invoice is empty: give the buyer's name, which ECPay requires of one"
    let address =
      "the CustomerAddr of a printed invoice is empty: give the buyer's address, which ECPay requires of one"
    let barcode =
      "the CarrierNum of a mobile barcode is empty: give its code, a / and seven characters"
    let refused: [(recipient: EcpayInvoiceRecipient, fault: String)] = [
      (
        .donation(loveCode: "", carrier: nil),
        "the LoveCode of a donation is empty: give the code of the organisation that gets it, three to seven digits"
      ),
      (.donation(loveCode: "168001", carrier: .mobileBarcode("")), barcode),
      (
        .person(carrier: .citizenCertificate("")),
        "the CarrierNum of a citizen certificate is empty: give its number, two capital letters and 14 digits"
      ),
      (
        .person(carrier: .easyCard(hiddenID: "", printedID: "p")),
        "the CarrierNum of an EasyCard is empty: give the hidden id of the card"
      ),
      (
        .person(carrier: .easyCard(hiddenID: "h", printedID: "")),
        "the CarrierNum2 of an EasyCard is empty: give the id printed on the card"
      ),
      (
        .person(carrier: .iPass(hiddenID: "", printedID: "p")),
        "the CarrierNum of an iPASS is empty: give the hidden id of the card"
      ),
      (
        .person(carrier: .iPass(hiddenID: "h", printedID: "")),
        "the CarrierNum2 of an iPASS is empty: give the id printed on the card"
      ),
      (.printed(name: "", address: "a"), name), (.printed(name: "n", address: ""), address),
      (.business(taxID: "", name: "n", address: "a", mobileBarcode: nil), taxID),
      (.business(taxID: "12345678", name: "", address: "a", mobileBarcode: nil), name),
      (.business(taxID: "12345678", name: "n", address: "", mobileBarcode: nil), address),
      (.business(taxID: "12345678", name: "n", address: "a", mobileBarcode: ""), barcode),
      (.businessInCarrier(taxID: "", name: "n", carrier: .ecpay), taxID),
      (
        .businessInCarrier(taxID: "12345678", name: "", carrier: .ecpay),
        "the CustomerName of a business is empty: give the name that its tax ID is registered with"
      ),
      (.businessInCarrier(taxID: "12345678", name: "n", carrier: .mobileBarcode("")), barcode),
    ]
    try await withFakeECPay(answering: FakeAnswer(status: 500)) { fake in
      let client = try invoiceClient(fake.origin)
      for (recipient, fault) in refused {
        await #expect(throws: EcpayError.validation(call: .issue, fault), "\(recipient)") {
          try await client.issueInvoice(
            blankIssueInput { $0.recipient = recipient }, now: fixedNow)
        }
      }
      #expect(fake.received.isEmpty)
    }
  }
}
