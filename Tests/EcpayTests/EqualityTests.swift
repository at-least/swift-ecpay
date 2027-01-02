import Testing

@testable import Ecpay

// One accent in its two spellings, which Swift compares as equal. Each value here is compared by its bytes.
private let composed = "\u{E9}"
private let decomposed = "e\u{301}"

/// A comparison of `text` with a short text, both held by values of the type named, that gives whether they differ.
struct TextComparison: Sendable, CustomTestStringConvertible {
  let testDescription: String
  let differs: @Sendable (_ text: String) -> Bool

  init(_ type: String, _ differs: @escaping @Sendable (_ text: String) -> Bool) {
    testDescription = type
    self.differs = differs
  }
}

@Suite struct EqualityTests {
  @Test(arguments: [
    TextComparison("EcpayQueryTradeInfoOutput") {
      EcpayQueryTradeInfoOutput(merchantTradeNo: $0, fields: [])
        != EcpayQueryTradeInfoOutput(merchantTradeNo: "1", fields: [])
    },
    TextComparison("EcpayQueryTradeInfoOutput.fields") {
      EcpayQueryTradeInfoOutput(merchantTradeNo: "", fields: [(name: $0, value: "")])
        != EcpayQueryTradeInfoOutput(merchantTradeNo: "", fields: [(name: "1", value: "")])
    },
    TextComparison("EcpayIssueInvoiceOutput") { text in
      blankIssueOutput { $0.rtnMsg = text } != blankIssueOutput { $0.rtnMsg = "1" }
    },
    TextComparison("EcpayVoidInvoiceOutput") { text in
      blankVoidOutput { $0.rtnMsg = text } != blankVoidOutput { $0.rtnMsg = "1" }
    },
    TextComparison("EcpayFoundInvoice") { text in
      blankFoundInvoice { $0.rtnMsg = text } != blankFoundInvoice { $0.rtnMsg = "1" }
    },
    TextComparison("EcpayLookUpInvoiceOutput") {
      EcpayLookUpInvoiceOutput.noInvoice(message: $0) != .noInvoice(message: "1")
    },
    TextComparison("EcpayLooseValue") {
      EcpayLooseValue(value: .string($0)) != EcpayLooseValue(value: .string("1"))
    },
    TextComparison("JSONValue.Member") {
      JSONValue.object([.init($0, .null)]) != JSONValue.object([.init("1", .null)])
    },
    TextComparison("EcpayInvoiceItem") { text in
      blankItem { $0.itemName = text } != blankItem { $0.itemName = "1" }
    },
    TextComparison("EcpayTaxType, by ==") { !(EcpayTaxType(rawValue: $0) == .dutiable) },
    TextComparison("EcpayTaxType, by !=") { EcpayTaxType(rawValue: $0) != .dutiable },
    TextComparison("EcpayError") {
      EcpayError.api(call: .issue, code: 0, message: $0)
        != EcpayError.api(call: .issue, code: 0, message: "1")
    },
    TextComparison("EcpayAnswerBody") { EcpayAnswerBody.text($0) != .text("1") },
    TextComparison("EcpayInputError") { EcpayInputError($0) != EcpayInputError("1") },
    TextComparison("EcpayCallbackError") {
      EcpayCallbackError.repeatsField(name: $0) != EcpayCallbackError.repeatsField(name: "1")
    },
    TextComparison("EcpayInvoiceNamedInReply") {
      EcpayInvoiceNamedInReply.theOneTheCallWasAbout(
        EcpayPartlyReadInvoice(invoiceNo: $0, invoiceDate: $0, standing: nil))
        != .theOneTheCallWasAbout(
          EcpayPartlyReadInvoice(invoiceNo: "1", invoiceDate: "1", standing: nil))
    },
    TextComparison("EcpayInvoiceNamedInReply.invoiceDate") {
      EcpayInvoiceNamedInReply.theOneTheCallWasAbout(
        EcpayPartlyReadInvoice(invoiceNo: "", invoiceDate: $0, standing: nil))
        != .theOneTheCallWasAbout(
          EcpayPartlyReadInvoice(invoiceNo: "", invoiceDate: "1", standing: nil))
    },
    TextComparison("EcpayInvoiceNamedInReply.invoiceDate, with no number") {
      EcpayInvoiceNamedInReply.theOneTheCallWasAboutWithNoNumber(invoiceDate: $0, standing: nil)
        != .theOneTheCallWasAboutWithNoNumber(invoiceDate: "1", standing: nil)
    },
    TextComparison("EcpayIssueInvoiceInput") { text in
      blankIssueInput { $0.customerEmail = text } != blankIssueInput { $0.customerEmail = "1" }
    },
    TextComparison("EcpayInvoiceRecipient") { text in
      EcpayInvoiceRecipient.person(carrier: nil, name: text) != .person(carrier: nil, name: "1")
    },
    TextComparison("EcpayCarrier") { EcpayCarrier.mobileBarcode($0) != .mobileBarcode("1") },
    TextComparison("EcpayRecipientMembers") {
      EcpayRecipientMembers(customerName: $0, print: .no, donation: .no)
        != EcpayRecipientMembers(customerName: "1", print: .no, donation: .no)
    },
    TextComparison("EcpayTaxMembers") {
      EcpayTaxMembers(taxType: .mixed, zeroTaxRateReason: $0, invType: .general)
        != EcpayTaxMembers(taxType: .mixed, zeroTaxRateReason: "1", invType: .general)
    },
    TextComparison("EcpayInvoiceNumberAndDay") { numberAndDay($0, $0) != numberAndDay("1", "1") },
    TextComparison("EcpayLookUpInvoiceQuery") {
      EcpayLookUpInvoiceQuery.relateNumber($0) != EcpayLookUpInvoiceQuery.relateNumber("1")
    },
  ])
  func aTextOf1MiBIsComparedWithoutTakingItAsAString(comparison: TextComparison) async {
    let text = slowestTextAsAString
    let differs = await resultWithin(.seconds(10)) { comparison.differs(text) }
    #expect(
      differs == true,
      """
      nil: comparing two values of \(comparison.testDescription) had not ended after 10 s where one holds 1 MiB of \
      combining marks, which takes it well under a second. Its time grows with the square of the length of the text: \
      its == compares a text as a String, where it is to use sameBytes. false: two different texts were taken as equal.
      """)
  }

  /// What is wrong with the `==` of `Value`, which is to compare each stored property and each text by its bytes: `texts`
  /// names the properties that are a String, and `others` changes each of the rest, one property each.
  private func faultsOfEquality<Value: Equatable>(
    of value: Value, texts: [WritableKeyPath<Value, String>],
    others: [(inout Value) -> Void] = []
  ) -> [String] {
    var faults: [String] = []
    let properties = Mirror(reflecting: value).children.count
    if properties != texts.count + others.count {
      faults.append(
        "\(Value.self) has \(properties) stored properties and this test changes \(texts.count + others.count): name each new one in its == and here, as two values that differ in a property == leaves out are taken as equal"
      )
    }
    var base = value
    for text in texts { base[keyPath: text] = composed }
    let same = base
    if base != same { faults.append("\(Value.self) is not equal to its own copy") }
    for text in texts {
      var changed = base
      changed[keyPath: text] = decomposed
      if changed == base {
        faults.append("== leaves out \(text), or compares it as a String: use sameBytes")
      }
    }
    for (index, change) in others.enumerated() {
      var changed = base
      change(&changed)
      if changed == base {
        faults.append("== of \(Value.self) leaves out what others[\(index)] changes")
      }
    }
    return faults
  }

  /// The pairs of `values` that `==` takes as equal though they stand at two places, and each value that is not equal to
  /// itself.
  private func wronglyCompared<Value: Equatable>(_ values: [Value]) -> [String] {
    var wrong: [String] = []
    for (i, a) in values.enumerated() {
      for (j, b) in values.enumerated() where (a == b) != (i == j) {
        wrong.append("\(i) \(a) and \(j) \(b)")
      }
    }
    return wrong
  }

  @Test func theOutputsAreEqualOnlyWhereEachFieldIsTheSameBytes() {
    // the properties of a trade's output cannot be changed, so each value here differs from the first in one
    let trades = [
      EcpayQueryTradeInfoOutput(
        merchantTradeNo: composed, fields: [(name: composed, value: composed)]),
      EcpayQueryTradeInfoOutput(
        merchantTradeNo: decomposed, fields: [(name: composed, value: composed)]),
      EcpayQueryTradeInfoOutput(
        merchantTradeNo: composed, fields: [(name: decomposed, value: composed)]),
      EcpayQueryTradeInfoOutput(
        merchantTradeNo: composed, fields: [(name: composed, value: decomposed)]),
      EcpayQueryTradeInfoOutput(merchantTradeNo: composed, fields: []),
    ]
    #expect(wronglyCompared(trades) == [])
    #expect(
      Mirror(reflecting: trades[0]).children.count == 2,
      "EcpayQueryTradeInfoOutput has another stored property: name it in its == and here")
    #expect(
      faultsOfEquality(
        of: blankIssueOutput(),
        texts: [\.rtnMsg, \.invoiceNo, \.invoiceDate, \.randomNumber]) == [])
    #expect(
      faultsOfEquality(
        of: blankVoidOutput(), texts: [\.rtnMsg, \.invoiceNo])
        == [])
    let loose = EcpayLooseValue(value: .string(composed))
    #expect(loose != EcpayLooseValue(value: .string(decomposed)))
    #expect(
      faultsOfEquality(
        of: blankFoundInvoice { $0.items = [blankItem { $0.itemName = composed }] },
        texts: [
          \.rtnMsg, \.channelPartner, \.iisNumber, \.iisRelateNumber, \.iisCustomerID,
          \.iisIdentifier, \.iisCustomerName, \.iisCustomerAddr, \.iisCustomerPhone,
          \.iisCustomerEmail, \.iisClearanceMark, \.iisType, \.iisTaxType, \.zeroTaxRateReason,
          \.iisCheckNumber, \.iisCarrierType, \.iisCarrierNum, \.iisLoveCode, \.iisIP,
          \.iisCreateDate, \.iisUploadDate, \.iisTurnkeyStatus, \.iisPrintFlag, \.iisRandomNumber,
          \.invoiceRemark, \.posBarCode, \.qrCodeLeft, \.qrCodeRight,
        ],
        others: [
          { $0.standing = .voided }, { $0.iisMerID = loose },
          { $0.iisCategory = loose },
          { $0.specialTaxType = loose }, { $0.iisTaxRate = loose }, { $0.iisTaxAmount = loose },
          { $0.iisSalesAmount = loose }, { $0.iisIssueStatus = loose },
          { $0.iisInvalidStatus = loose }, { $0.iisUploadStatus = loose },
          { $0.iisRemainAllowanceAmt = loose }, { $0.iisAwardFlag = loose },
          { $0.iisAwardType = loose }, { $0.items = [blankItem { $0.itemName = decomposed }] },
        ]) == [])
  }

  @Test func theInputsAndAnItemAreEqualOnlyWhereEachFieldIsTheSameBytes() {
    #expect(
      faultsOfEquality(
        of: blankItem(), texts: [\.itemName, \.itemWord, \.itemRemark, \.itemTaxTypeText],
        others: [
          { $0.itemSeq = 1 }, { $0.itemCount = 1 }, { $0.itemPrice = 1 }, { $0.itemAmount = 1 },
        ]) == [])
    #expect(
      faultsOfEquality(
        of: blankIssueInput { $0.items = [blankItem { $0.itemName = composed }] },
        texts: [
          \.relateNumber, \.channelPartner, \.customerID, \.productServiceID, \.customerPhone,
          \.customerEmail, \.invoiceRemark,
        ],
        others: [
          { $0.recipient = .person(carrier: nil) }, { $0.tax = .dutiable() },
          { $0.salesAmount = 1 },
          { $0.items = [blankItem { $0.itemName = decomposed }] }, { $0.vat = .taxIncluded },
        ]) == [])
    #expect(
      faultsOfEquality(
        of: blankRecipientMembers(),
        texts: [
          \.customerIdentifier, \.customerName, \.customerAddr, \.loveCode, \.carrierNum,
          \.carrierNum2,
        ],
        others: [{ $0.print = .yes }, { $0.donation = .yes }, { $0.carrierType = .ecpay }]) == [])
    #expect(
      faultsOfEquality(
        of: blankTaxMembers(), texts: [\.zeroTaxRateReason],
        others: [
          { $0.taxType = .free }, { $0.clearanceMark = .viaCustoms }, { $0.specialTaxType = 1 },
          { $0.invType = .general }, { $0.taxAmount = 0 },
        ]) == [])
    #expect(
      wronglyCompared([
        numberAndDay(composed, composed), numberAndDay(decomposed, composed),
        numberAndDay(composed, decomposed),
      ]) == [])
    #expect(
      wronglyCompared([
        EcpayLookUpInvoiceQuery.relateNumber(composed), .relateNumber(decomposed),
        .invoice(numberAndDay(composed, composed)), .invoice(numberAndDay(decomposed, composed)),
        .invoice(numberAndDay(composed, decomposed)),
      ]) == [])
  }

  @Test func aRecipientAndACarrierAreEqualOnlyToTheSameCaseWithTheSameBytes() {
    #expect(
      wronglyCompared([
        EcpayCarrier.ecpay, .citizenCertificate(composed), .citizenCertificate(decomposed),
        .mobileBarcode(composed), .mobileBarcode(decomposed),
        .easyCard(hiddenID: composed, printedID: composed),
        .easyCard(hiddenID: decomposed, printedID: composed),
        .easyCard(hiddenID: composed, printedID: decomposed),
        .iPass(hiddenID: composed, printedID: composed),
        .iPass(hiddenID: decomposed, printedID: composed),
        .iPass(hiddenID: composed, printedID: decomposed),
      ]) == [])
    // each case with one text, or a nil, in the place of each of its own
    let (a, b) = (composed, decomposed)
    #expect(
      wronglyCompared([
        EcpayInvoiceRecipient.donation(loveCode: a, carrier: nil, name: a, address: a),
        .donation(loveCode: b, carrier: nil, name: a, address: a),
        .donation(loveCode: a, carrier: .ecpay, name: a, address: a),
        .donation(loveCode: a, carrier: nil, name: b, address: a),
        .donation(loveCode: a, carrier: nil, name: a, address: b),
        .person(carrier: nil, name: a, address: a), .person(carrier: .ecpay, name: a, address: a),
        .person(carrier: nil, name: b, address: a), .person(carrier: nil, name: a, address: b),
        .person(carrier: nil, name: nil, address: a), .person(carrier: nil, name: "", address: a),
        .printed(name: a, address: a), .printed(name: b, address: a),
        .printed(name: a, address: b),
        .business(taxID: a, name: a, address: a, mobileBarcode: a),
        .business(taxID: b, name: a, address: a, mobileBarcode: a),
        .business(taxID: a, name: b, address: a, mobileBarcode: a),
        .business(taxID: a, name: a, address: b, mobileBarcode: a),
        .business(taxID: a, name: a, address: a, mobileBarcode: b),
        .business(taxID: a, name: a, address: a, mobileBarcode: nil),
        .businessInCarrier(taxID: a, name: a, carrier: .ecpay, address: a),
        .businessInCarrier(taxID: b, name: a, carrier: .ecpay, address: a),
        .businessInCarrier(taxID: a, name: b, carrier: .ecpay, address: a),
        .businessInCarrier(taxID: a, name: a, carrier: .mobileBarcode(a), address: a),
        .businessInCarrier(taxID: a, name: a, carrier: .ecpay, address: b),
        .other(blankRecipientMembers()),
        .other(EcpayRecipientMembers(customerName: a, print: .no, donation: .no)),
      ]) == [])
  }

  @Test func aTaxIsEqualOnlyToTheSameCaseWithTheSameValues() {
    let zeroRate = EcpayZeroRate(clearanceMark: .viaCustoms, reason: .exportedGoods)
    let otherMark = EcpayZeroRate(clearanceMark: .notViaCustoms, reason: .exportedGoods)
    let otherReason = EcpayZeroRate(clearanceMark: .viaCustoms, reason: .exportRelatedServices)
    let noReason = EcpayZeroRate(clearanceMark: .viaCustoms, reason: nil)
    #expect(
      wronglyCompared([
        EcpayInvoiceTax.dutiable(), .dutiable(taxAmount: 0), .dutiable(taxAmount: 5),
        .zeroRate(zeroRate), .zeroRate(zeroRate, taxAmount: 0), .zeroRate(otherMark),
        .zeroRate(otherReason), .zeroRate(noReason),
        .freeGeneral(), .freeGeneral(taxAmount: 0), .freeSpecial,
        .special(kind: .hostessVenue), .special(kind: .nightclub),
        .mixed(zeroRate: nil), .mixed(zeroRate: nil, taxAmount: 0), .mixed(zeroRate: zeroRate),
        .mixed(zeroRate: zeroRate, taxAmount: 0), .mixed(zeroRate: otherMark),
        .mixed(zeroRate: otherReason), .mixed(zeroRate: noReason),
        .other(blankTaxMembers()), .other(blankTaxMembers(taxAmount: 0)),
        // what `.dutiable()` sends, by the other case
        .other(EcpayTaxMembers(taxType: .dutiable, invType: .general)),
      ]) == [])
  }

  @Test func anInvoiceNamedInAReplyIsEqualOnlyToTheSameCaseWithTheSameBytes() {
    #expect(
      wronglyCompared([
        EcpayInvoiceNamedInReply.theOneTheCallWasAbout(
          EcpayPartlyReadInvoice(invoiceNo: composed, invoiceDate: composed, standing: .stands)),
        .theOneTheCallWasAbout(
          EcpayPartlyReadInvoice(invoiceNo: decomposed, invoiceDate: composed, standing: .stands)),
        .theOneTheCallWasAbout(
          EcpayPartlyReadInvoice(invoiceNo: composed, invoiceDate: decomposed, standing: .stands)),
        .theOneTheCallWasAbout(
          EcpayPartlyReadInvoice(invoiceNo: composed, invoiceDate: "", standing: .stands)),
        .theOneTheCallWasAbout(
          EcpayPartlyReadInvoice(invoiceNo: composed, invoiceDate: nil, standing: .stands)),
        .theOneTheCallWasAbout(
          EcpayPartlyReadInvoice(invoiceNo: composed, invoiceDate: composed, standing: .voided)),
        .theOneTheCallWasAbout(
          EcpayPartlyReadInvoice(invoiceNo: composed, invoiceDate: composed, standing: .cancelled)),
        .theOneTheCallWasAbout(
          EcpayPartlyReadInvoice(
            invoiceNo: composed, invoiceDate: composed, standing: .cancelledAndVoided)),
        .theOneTheCallWasAbout(
          EcpayPartlyReadInvoice(invoiceNo: composed, invoiceDate: composed, standing: nil)),
        .notKnownToBeTheOneTheCallWasAbout(invoiceNo: composed),
        .notKnownToBeTheOneTheCallWasAbout(invoiceNo: decomposed),
        .theOneTheCallWasAboutWithNoNumber(invoiceDate: composed, standing: .stands),
        .theOneTheCallWasAboutWithNoNumber(invoiceDate: decomposed, standing: .stands),
        .theOneTheCallWasAboutWithNoNumber(invoiceDate: "", standing: .stands),
        .theOneTheCallWasAboutWithNoNumber(invoiceDate: nil, standing: .stands),
        .theOneTheCallWasAboutWithNoNumber(invoiceDate: composed, standing: .voided),
        .theOneTheCallWasAboutWithNoNumber(invoiceDate: composed, standing: nil),
      ]) == [])
  }

  @Test func whatALookUpReturnsIsEqualOnlyToTheSameCaseWithTheSameBytes() {
    #expect(
      wronglyCompared([
        EcpayLookUpInvoiceOutput.noInvoice(message: composed), .noInvoice(message: decomposed),
        .invoice(blankFoundInvoice { $0.rtnMsg = composed }),
        .invoice(blankFoundInvoice { $0.rtnMsg = decomposed }),
        .invoice(
          blankFoundInvoice {
            $0.rtnMsg = composed
            $0.standing = .cancelled
          }),
      ]) == [])
  }

  // Each `!=` is written at the type itself: the standard library also has one for every RawRepresentable type, which
  // compares the raw values as Strings, and only a call as a program writes it shows which of the two is taken.
  @Test func aFlagIsEqualOnlyToTheSameBytes() {
    #expect(wronglyCompared([EcpayTaxType(rawValue: composed), .init(rawValue: decomposed)]) == [])
    #expect(EcpayTaxType(rawValue: composed) != EcpayTaxType(rawValue: decomposed))
    #expect(
      wronglyCompared([EcpayItemTaxType(rawValue: composed), .init(rawValue: decomposed)]) == [])
    #expect(EcpayItemTaxType(rawValue: composed) != EcpayItemTaxType(rawValue: decomposed))
    #expect(
      wronglyCompared([EcpayDonation(rawValue: composed), .init(rawValue: decomposed)]) == [])
    #expect(EcpayDonation(rawValue: composed) != EcpayDonation(rawValue: decomposed))
    #expect(
      wronglyCompared([EcpayPrintMark(rawValue: composed), .init(rawValue: decomposed)]) == [])
    #expect(EcpayPrintMark(rawValue: composed) != EcpayPrintMark(rawValue: decomposed))
    #expect(
      wronglyCompared([EcpayCarrierType(rawValue: composed), .init(rawValue: decomposed)]) == [])
    #expect(EcpayCarrierType(rawValue: composed) != EcpayCarrierType(rawValue: decomposed))
    #expect(
      wronglyCompared([EcpayClearanceMark(rawValue: composed), .init(rawValue: decomposed)]) == [])
    #expect(EcpayClearanceMark(rawValue: composed) != EcpayClearanceMark(rawValue: decomposed))
    #expect(wronglyCompared([EcpayInvType(rawValue: composed), .init(rawValue: decomposed)]) == [])
    #expect(EcpayInvType(rawValue: composed) != EcpayInvType(rawValue: decomposed))
    #expect(wronglyCompared([EcpayVat(rawValue: composed), .init(rawValue: decomposed)]) == [])
    #expect(EcpayVat(rawValue: composed) != EcpayVat(rawValue: decomposed))
  }

  @Test func anErrorIsEqualOnlyToTheSameCaseWithTheSameBytes() {
    let withText: [(String) -> EcpayError] = [
      { .validation(call: .getIssue, $0) }, { .api(call: .issue, code: 1, message: $0) },
      { .httpStatus(call: .issue, status: 500, body: .text($0)) },
      { .httpStatus(call: .issue, status: 500, body: .unread(reason: $0)) },
      { .transCode(call: .issue, code: 1, message: $0) },
      { .notAnEnvelope(call: .issue, body: $0) },
      { .replyForAnotherTrade(asked: $0, answered: "") },
      { .replyForAnotherTrade(asked: "", answered: $0) },
      { .replyForAnotherInvoice(call: .issue, member: $0, asked: "", answered: "") },
      { .replyForAnotherInvoice(call: .issue, member: "", asked: $0, answered: "") },
      { .replyForAnotherInvoice(call: .issue, member: "", asked: "", answered: $0) },
      { .unexpectedReply(call: .issue, reason: $0, invoice: nil) },
      {
        .unexpectedReply(
          call: .issue, reason: "",
          invoice: .theOneTheCallWasAbout(
            EcpayPartlyReadInvoice(invoiceNo: $0, invoiceDate: nil, standing: nil)))
      },
      {
        .unexpectedReply(
          call: .issue, reason: "",
          invoice: .theOneTheCallWasAbout(
            EcpayPartlyReadInvoice(invoiceNo: "", invoiceDate: $0, standing: nil)))
      },
      {
        .unexpectedReply(
          call: .issue, reason: "", invoice: .notKnownToBeTheOneTheCallWasAbout(invoiceNo: $0))
      },
      {
        .unexpectedReply(
          call: .issue, reason: "",
          invoice: .theOneTheCallWasAboutWithNoNumber(invoiceDate: $0, standing: nil))
      },
      { .cryptoFailure(call: .issue, $0) }, { .bodyReadFailed(call: .issue, $0) },
      { .notSent(call: .issue, $0) }, { .noAnswer(call: .issue, $0) },
      { .replyNotSigned(merchantID: $0) }, { .notATradeInfoReply(body: $0) },
    ]
    #expect(
      wronglyCompared(
        withText.flatMap { [$0(composed), $0(decomposed)] } + [
          .api(call: .invalid, code: 1, message: composed),
          .validation(call: .issue, composed),
          .replyForAnotherTrade(asked: composed, answered: nil),
          .replyForAnotherInvoice(call: .issue, member: composed, asked: "", answered: nil),
          .replyForAnotherInvoice(call: .invalid, member: composed, asked: "", answered: ""),
          .api(call: .issue, code: 2, message: composed),
          .httpStatus(call: .invalid, status: 500, body: .text(composed)),
          .httpStatus(call: .issue, status: 501, body: .text(composed)),
          .httpStatus(call: .invalid, status: 500, body: .unread(reason: composed)),
          .httpStatus(call: .issue, status: 501, body: .unread(reason: composed)),
          .responseTooLarge(call: .issue, declaredLength: nil),
          .responseTooLarge(call: .issue, declaredLength: 1),
          .transCode(call: .invalid, code: 1, message: composed),
          .transCode(call: .issue, code: 2, message: composed),
          .responseTooLarge(call: .invalid, declaredLength: nil),
          .notAnEnvelope(call: .invalid, body: composed),
          .unexpectedReply(call: .invalid, reason: composed, invoice: nil),
          .unexpectedReply(
            call: .issue, reason: composed,
            invoice: .theOneTheCallWasAbout(
              EcpayPartlyReadInvoice(invoiceNo: "", invoiceDate: nil, standing: nil))),
          .unexpectedReply(
            call: .issue, reason: composed,
            invoice: .theOneTheCallWasAbout(
              EcpayPartlyReadInvoice(invoiceNo: "", invoiceDate: nil, standing: .voided))),
          .unexpectedReply(
            call: .issue, reason: composed,
            invoice: .notKnownToBeTheOneTheCallWasAbout(invoiceNo: "")),
          .bodyReadFailed(call: .invalid, composed),
          .notSent(call: .invalid, composed),
          .noAnswer(call: .invalid, composed),
          .cancelled(call: .issue, requestHandedOver: true),
          .cancelled(call: .invalid, requestHandedOver: true),
          .cancelled(call: .issue, requestHandedOver: false),
          .cryptoFailure(call: .invalid, composed),
          .dataUnreadable(call: .getIssue, EcpayUnreadableData(stepForServerLog: .padding)),
          .dataUnreadable(call: .issue, EcpayUnreadableData(stepForServerLog: .padding)),
          .dataUnreadable(call: .getIssue, EcpayUnreadableData(stepForServerLog: .json)),
        ]) == [])
  }

  @Test func theBodyOfAnAnswerIsEqualOnlyToTheSameCaseWithTheSameBytes() {
    #expect(
      wronglyCompared([
        EcpayAnswerBody.text(composed), .text(decomposed), .unread(reason: composed),
        .unread(reason: decomposed),
      ]) == [])
  }

  @Test func anErrorOfNoCallIsEqualOnlyToTheSameCaseWithTheSameBytes() {
    #expect(wronglyCompared([EcpayInputError(composed), EcpayInputError(decomposed)]) == [])
    #expect(
      wronglyCompared([
        EcpayCallbackError.repeatsField(name: composed), .repeatsField(name: decomposed),
        .notSigned(merchantID: composed, hasCheckMacValue: true),
        .notSigned(merchantID: decomposed, hasCheckMacValue: true),
        .notSigned(merchantID: composed, hasCheckMacValue: false),
        .fieldAmbiguous(name: composed, reason: ""), .fieldAmbiguous(name: decomposed, reason: ""),
        .fieldAmbiguous(name: "", reason: composed), .fieldAmbiguous(name: "", reason: decomposed),
      ]) == [])
  }

  @Test func aJSONValueIsEqualOnlyToTheSameKindWithTheSameBytes() {
    #expect(
      wronglyCompared([
        JSONValue.null, .bool(false), .bool(true), .int(1), .number(JSONNumber(unchecked: "1.0")),
        .string(composed), .string(decomposed), .array([]), .array([.string(composed)]),
        .array([.string(decomposed)]), .object([]), .object([.init(composed, .null)]),
        .object([.init(decomposed, .null)]), .object([.init(composed, .int(1))]),
      ]) == [])
  }
}

extension EcpayInvoiceItem {
  fileprivate var itemTaxTypeText: String {
    get { itemTaxType.rawValue }
    set { itemTaxType = EcpayItemTaxType(rawValue: newValue) }
  }
}
