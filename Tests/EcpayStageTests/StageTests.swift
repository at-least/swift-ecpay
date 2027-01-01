import Foundation
import Testing

@testable import Ecpay

/// Characters each encoding on the way treats specially: .NET's and PHP's reserved ones, `~`, `+`, `%`, `&`, `=`,
/// both quotes, a space, text beyond ASCII, and two texts that read as escapes and are none.
private let trickyText = "全部!混~合*(字).-_%+&=/:'\"測試ABC123 空格%41%2B"

private func issueInput(_ relateNumber: String) -> EcpayIssueInvoiceInput {
  EcpayIssueInvoiceInput(
    relateNumber: relateNumber,
    customerPhone: "0912345678",
    customerEmail: "sandbox@example.com",
    recipient: .person(carrier: nil),
    tax: .dutiable,
    salesAmount: 100,
    items: [
      EcpayInvoiceItem(
        itemSeq: 1, itemName: "stage test item", itemCount: 1, itemWord: "個", itemPrice: 100,
        itemTaxType: .dutiable, itemAmount: 100)
    ],
    vat: .taxIncluded)
}

/// The fields of a checkout form of a new trade, its CheckMacValue not among them.
private func checkoutFields(
  merchantID: String, tradeNo: String, itemName: String, encryptType: String
) -> [(name: String, value: String)] {
  [
    (name: "MerchantID", value: merchantID),
    (name: "MerchantTradeNo", value: tradeNo),
    (name: "MerchantTradeDate", value: taipeiNow()),
    (name: "PaymentType", value: "aio"),
    (name: "TotalAmount", value: "1000"),
    (name: "TradeDesc", value: "swift-ecpay stage test (a+b) ~ 50%!"),
    (name: "ItemName", value: itemName),
    (name: "ReturnURL", value: "https://example.com/ecpay/return?a=1&b=2"),
    (name: "ChoosePayment", value: "ALL"),
    (name: "EncryptType", value: encryptType),
  ]
}

private let formContentType = "application/x-www-form-urlencoded"

/// The `RtnCode` of an `Issue` whose RelateNumber an invoice has already.
private let relateNumberUsed: Int64 = 5_070_357

/// 57 requests a run in which each test passes, one after another, with the two of `StageCertificateTests`, and 69 at most.
/// The 12 more are those of clean-ups, where an `Issue` that ECPay is to refuse does not end so:
/// - 10 are of the five runs of the two tests that each send one such `Issue` alone. Where it gets no answer, a look-up and
///   a void follow it (`issuedOrVoided`), 2 more of each; where ECPay issues the invoice, a void alone does.
/// - 2 are of the first test, which sends such an `Issue` twice: a void follows each that ECPay issues. One that gets no
///   answer adds no more than that: a look-up and a void follow it too, and the test then ends, but for the void of the
///   invoice that it had issued before.
/// An `Issue` that ECPay is to accept adds none: where it gets no answer, the look-up and the void are in the place of the
/// test's own, and the test ends.
///
/// The most that one test sends is 11, the first one's: 9 where it passes, and the 2 more above. OneGate hears of a test only
/// as it, or a case of it, begins or ends. Every other test sends 9 at most, its clean-ups and all its cases together.
///
/// At `stageRequestBound` each, the 69 take 69 × 15 s = 1035 s, and `stops-after` of the step `stage` in one-gate.json, 1200 s,
/// is to be more than that by what starting the tests takes. The 11 take 11 × 15 s = 165 s, and its `stops-when-silent`, 180 s,
/// is to be more than that. A test that sends more or fewer corrects the numbers here and at `stageRequestBound`, and looks
/// at both bounds.
@Suite(.serialized) struct StageTests {
  @Test func stageIssuesAnInvoiceReturnsItsTextAndNumbersUnchangedAndVoidsItOnce() async throws {
    let client = try stageInvoiceClient.get()
    let relateNumber = uniqueNumber("SE")
    var input = issueInput(relateNumber)
    input.recipient = .person(carrier: nil, name: trickyText)
    input.invoiceRemark = trickyText
    input.items = [
      EcpayInvoiceItem(
        itemSeq: 1, itemName: trickyText, itemCount: 2, itemWord: "個", itemPrice: 37.5,
        itemTaxType: .dutiable, itemAmount: 75),
      EcpayInvoiceItem(
        itemSeq: 2, itemName: "whole numbers", itemCount: 1, itemWord: "個", itemPrice: 25,
        itemTaxType: .dutiable, itemAmount: 25),
    ]
    let issued = try await withStageInvoice(input) { issued in
      let numberAndDay = try #require(issued.numberAndDay)
      #expect(issued.invoiceNo.count == 10)
      #expect(issued.randomNumber.count == 4)

      let read = try await foundOnStage(.relateNumber(relateNumber))
      #expect(read.iisNumber == issued.invoiceNo)
      #expect(read.iisRelateNumber == relateNumber)
      #expect(read.iisRandomNumber == issued.randomNumber)
      #expect(read.iisCustomerName == trickyText)
      #expect(read.invoiceRemark == trickyText)
      #expect(read.iisSalesAmount?.text == "100")
      #expect(read.iisIssueStatus?.text == "1")
      #expect(read.iisInvalidStatus?.text == "0")
      #expect(read.standing == .stands)
      #expect(read.iisMerID?.text == client.merchantID)
      #expect(read.items?.map(\.itemName) == [trickyText, "whole numbers"])
      #expect(read.items?.map(\.itemCount) == [2, 1])
      #expect(read.items?.map(\.itemPrice) == [37.5, 25])
      #expect(read.items?.map(\.itemAmount) == [75, 25])

      let byNumber = try await foundOnStage(.invoice(numberAndDay))
      #expect(byNumber.iisRelateNumber == relateNumber)

      switch try await issueOnStage(
        input, besides: StageInvoice(no: issued.invoiceNo, issuedAt: issued.invoiceDate))
      {
      case .accepted(let twice):
        Issue.record(
          "stage issued RelateNumber \(relateNumber) twice: invoice \(issued.invoiceNo), then invoice \(twice.invoiceNo), where it was to refuse the second with RtnCode \(relateNumberUsed)"
        )
        if twice.invoiceNo != issued.invoiceNo {
          try await voidWhatStageShouldHaveRefused(twice, input: input)
        }
      case .refused(_, let code, let message):
        #expect(code == relateNumberUsed)
        #expect(message == "B2C開立發票 自訂編號重覆，請重新設定")
      }

      let longReason = try await stageAnswer { () async throws(EcpayError) in
        try await client.voidInvoice(
          numberAndDay, reason: "a reason of 21 chars.", now: Date())
      }
      switch longReason {
      case .accepted:
        Issue.record(
          "stage voided invoice \(issued.invoiceNo), RelateNumber \(relateNumber), for a reason of 21 characters, where it was to refuse it with RtnCode 2009005"
        )
      case .refused(_, let code, let message):
        #expect(code == 2_009_005)
        #expect(message == "作廢原因長度錯誤")
      }
    }

    // ECPay's document of GetIssue has IIS_Invalid_Status tell a voided invoice, 1 for one that is, beside the RtnCode 1
    // of every invoice that is found. README's example relies on it.
    let voided = try await foundOnStage(.relateNumber(relateNumber))
    #expect(voided.iisNumber == issued.invoiceNo)
    #expect(voided.iisInvalidStatus?.text == "1")
    #expect(voided.iisIssueStatus?.text == "1")
    #expect(voided.standing == .voided)

    // ECPay's document of Issue has a RelateNumber used once: a voided invoice's is not free again.
    switch try await issueOnStage(
      input, besides: StageInvoice(no: issued.invoiceNo, issuedAt: issued.invoiceDate))
    {
    case .accepted(let anew):
      Issue.record(
        "stage issued invoice \(anew.invoiceNo) for RelateNumber \(relateNumber), whose invoice \(issued.invoiceNo) is voided, where it was to refuse it with RtnCode \(relateNumberUsed)"
      )
      try await voidWhatStageShouldHaveRefused(anew, input: input)
    case .refused(_, let code, let message):
      #expect(code == relateNumberUsed)
      #expect(message == "B2C開立發票 自訂編號重覆，請重新設定")
    }

    let numberAndDay = try #require(issued.numberAndDay)
    let again = try await stageAnswer { () async throws(EcpayError) in
      try await client.voidInvoice(numberAndDay, reason: "stage test", now: Date())
    }
    switch again {
    case .accepted:
      Issue.record(
        "stage voided invoice \(issued.invoiceNo), RelateNumber \(relateNumber), twice, where it was to refuse the second with RtnCode \(voidedAlready)"
      )
    case .refused(_, let code, let message):
      #expect(code == voidedAlready)
      #expect(message == "B2C作廢發票 該發票已被作廢過")
    }
  }

  @Test func stageIssuesAnItemWhoseAmountHasMoreDecimalsThanECPayTakesAndReturnsItRounded()
    async throws
  {
    let relateNumber = uniqueNumber("SN")
    var input = issueInput(relateNumber)
    input.salesAmount = 3
    input.items = [
      EcpayInvoiceItem(
        itemSeq: 1, itemName: "three at 1.1", itemCount: 3, itemWord: "個", itemPrice: 1.1,
        itemTaxType: .dutiable, itemAmount: 1.1 * 3)  // 3.3000000000000003
    ]
    try await withStageInvoice(input) { issued in
      let read = try await foundOnStage(.relateNumber(relateNumber))
      #expect(read.iisNumber == issued.invoiceNo)
      #expect(read.iisSalesAmount?.text == "3")
      #expect(read.items?.map(\.itemCount) == [3])
      #expect(read.items?.map(\.itemPrice) == [1.1])
      #expect(read.items?.map(\.itemAmount) == [3.3])
    }
  }

  @Test(arguments: ["ecpayCarrier", "printed", "donated"])
  func stageAcceptsTheFlagsOfAnInvoiceAndReturnsThem(_ kind: String) async throws {
    let relateNumber = uniqueNumber("SF")
    var input = issueInput(relateNumber)
    switch kind {
    case "ecpayCarrier":
      input.recipient = .person(carrier: .ecpay)
    case "printed":
      input.recipient = .printed(name: "Stage Buyer", address: "台北市南港區三重路19-2號")
    default:
      input.recipient = .donation(loveCode: "168001", carrier: nil)
    }
    try await withStageInvoice(input) { issued in
      let read = try await foundOnStage(.relateNumber(relateNumber))
      #expect(read.iisNumber == issued.invoiceNo)
      switch kind {
      case "ecpayCarrier":
        #expect(read.iisCarrierType == "1")
        #expect(read.iisPrintFlag == "0")
      case "printed":
        #expect(read.iisPrintFlag == "1")
        #expect(read.iisCarrierType.isEmpty)
      default:
        #expect(read.iisLoveCode == "168001")
      }
    }
  }

  @Test(arguments: ["CarrierType", "TaxType"])
  func stageRefusesAFlagValueItDoesNotKnowWithItsOwnCodeAndMessage(_ field: String) async throws {
    var input = issueInput(uniqueNumber("SR"))
    let expected: (code: Int64, message: String)
    if field == "CarrierType" {
      input.recipient = .other(
        EcpayRecipientMembers(
          print: .no, donation: .no, carrierType: EcpayCarrierType(rawValue: "9")))
      expected = (2_001_096, "載具類別格式錯誤")
    } else {
      input.tax = .other(
        EcpayTaxMembers(taxType: EcpayTaxType(rawValue: "7"), invType: .general))
      expected = (2_001_019, "課稅別格式錯誤")
    }
    switch try await issueOnStage(input, besides: nil) {
    case .accepted(let issued):
      Issue.record(
        "stage issued invoice \(issued.invoiceNo), RelateNumber \(input.relateNumber), with a \(field) it does not know, where it was to refuse it with RtnCode \(expected.code)"
      )
      try await voidWhatStageShouldHaveRefused(issued, input: input)
    case .refused(_, let code, let message):
      #expect(code == expected.code)
      #expect(message == expected.message)
    }
  }

  @Test(arguments: ["CustomerEmail", "CustomerPhone", "CustomerIdentifier"])
  func stageRefusesWhatABuyerGaveWrongWithoutRepeatingIt(_ field: String) async throws {
    var input = issueInput(uniqueNumber("SB"))
    // each made up, and nobody's
    let wrong: String
    let expected: Int64
    switch field {
    case "CustomerEmail":
      wrong = "made-up-buyer@@example.com"
      input.customerEmail = wrong
      expected = 2_001_011
    case "CustomerPhone":
      wrong = "0900-made-up"
      input.customerPhone = wrong
      expected = 2_001_009
    default:
      wrong = "1234567X"
      input.recipient = .business(
        taxID: wrong, name: "Stage Buyer", address: "台北市南港區三重路19-2號", mobileBarcode: nil)
      expected = 2_001_005
    }
    switch try await issueOnStage(input, besides: nil) {
    case .accepted(let issued):
      Issue.record(
        "stage issued invoice \(issued.invoiceNo), RelateNumber \(input.relateNumber), with the \(field) \(wrong), where it was to refuse it with RtnCode \(expected)"
      )
      try await voidWhatStageShouldHaveRefused(issued, input: input)
    case .refused(_, let code, let message):
      // `EcpayError.api` holds this message, and a program logs it
      #expect(!message.contains(wrong), "stage repeats what a buyer gave: \(message)")
      #expect(code == expected, "\(message)")
    }
  }

  @Test func stageAnswersAnUnknownRelateNumberWithRtnCode2InAnEnvelopeWhoseHeaderIsRpHeader()
    async throws
  {
    let client = try stageInvoiceClient.get()
    let relateNumber = uniqueNumber("SU")
    let unknown = try await stage { () async throws(EcpayError) in
      try await client.lookUpInvoice(.relateNumber(relateNumber), now: Date())
    }
    #expect(unknown == .noInvoice(message: "查無發票資料，請重新確認"))

    let raw = try await stageEnvelope(
      action: "GetIssue",
      payload: #"{"MerchantID":"\#(client.merchantID)","RelateNumber":"\#(relateNumber)"}"#,
      timestamp: Date())
    let envelope = try parseJSON(raw.utf8)
    #expect(envelope.member("RqHeader") == nil, "\(raw)")
    guard case .number(let timestamp)? = envelope.member("RpHeader")?.member("Timestamp"),
      case .string(let data)? = envelope.member("Data")
    else {
      Issue.record(
        "stage answered GetIssue about RelateNumber \(relateNumber) with \(raw), where an envelope with a number as RpHeader.Timestamp and a string as Data was wanted"
      )
      return
    }
    #expect(timestamp.int64 != nil)
    #expect(envelope.member("TransCode") == .int(1))
    #expect(
      try stageInvoiceKeys.get().decryptData(data)
        == #"{"RtnCode":2,"RtnMsg":"查無發票資料，請重新確認"}"#)
  }

  @Test func stageRefusesAnInvoiceDateWithNoSeparatorsWithTransCode110AndNamesTheMember()
    async throws
  {
    let client = try stageInvoiceClient.get()
    do {
      let answer = try await client.lookUpInvoice(
        .invoice(EcpayInvoiceNumberAndDay(uncheckedNumber: "ZZ00000000", day: "20261225")),
        now: Date())
      Issue.record(
        "stage answered GetIssue with the InvoiceDate 20261225 by \(answer), where it was to refuse it with TransCode 110"
      )
    } catch {
      switch error {
      case .notSent(_, let reason), .noAnswer(_, let reason):
        throw StageUnreachable(reason: reason)
      case .transCode(.getIssue, let code, let message):
        #expect(code == 110)
        // the text of `.transCode` says that ECPay names the member it does not take
        #expect(message.contains("InvoiceDate"), "\(message)")
      default:
        throw error
      }
    }
  }

  @Test func stageRefusesDataEncryptedWithOtherKeysWithTransCode110AndNamesNoMember() async throws {
    let client = try stageInvoiceClientWithOtherKeys.get()
    do {
      let answer = try await client.lookUpInvoice(.relateNumber(uniqueNumber("SK")), now: Date())
      Issue.record(
        "stage answered GetIssue with Data encrypted with other keys by \(answer), where it was to refuse it with TransCode 110"
      )
    } catch {
      switch error {
      case .notSent(_, let reason), .noAnswer(_, let reason):
        throw StageUnreachable(reason: reason)
      case .transCode(.getIssue, let code, let message):
        #expect(code == 110)
        #expect(message.contains("decrypt"), "\(message)")
        #expect(!message.contains("RelateNumber"), "\(message)")
      default:
        throw error
      }
    }
  }

  @Test func stageRefusesATimestampOf2020WithTransCode104() async throws {
    let client = try stageInvoiceClient.get()
    let longPast = Date(timeIntervalSince1970: 1_600_000_000)
    do {
      let answer = try await client.lookUpInvoice(.relateNumber(uniqueNumber("ST")), now: longPast)
      Issue.record(
        "stage answered GetIssue with a Timestamp of 2020 by \(answer), where it was to refuse it with TransCode 104"
      )
    } catch {
      switch error {
      case .notSent(_, let reason), .noAnswer(_, let reason):
        throw StageUnreachable(reason: reason)
      case .transCode(.getIssue, let code, let message):
        #expect(code == 104)
        #expect(message.contains("Timestamp"), "\(message)")
      default:
        throw error
      }
    }
  }

  @Test(arguments: [0, 1], ["1", "0"])
  func stageShowsItsPaymentPageForACheckoutThisPackageSignedAndRefusesItWithOneCharacterChanged(
    _ merchant: Int, _ encryptType: String
  ) async throws {
    let client = try stagePaymentClients.get()[merchant]
    let tradeNo = uniqueNumber("SC")
    let fields = checkoutFields(
      merchantID: client.merchantID, tradeNo: tradeNo,
      itemName: "測試商品 A*1 (紅)~_-.!#第二項 B&C=2 'd'", encryptType: encryptType)
    let mac = try client.checkMacValue(fields)
    #expect(mac.count == (encryptType == "0" ? 32 : 64))
    let label = "\(client.merchantID) EncryptType \(encryptType)"

    let changed = (mac.hasPrefix("A") ? "B" : "A") + mac.dropFirst()
    let refused = try await stagePost(
      formEncoded(fields + [(name: "CheckMacValue", value: changed)]), contentType: formContentType,
      to: client.checkoutURL)
    let failure = String(decoding: refused.body, as: UTF8.self)
    #expect(refused.status == 200)
    #expect(failure.contains("10200073"), "\(label): \(visibleText(failure))")
    #expect(failure.contains("CheckMacValue Error"))
    #expect(!failure.contains(tradeNo))

    let accepted = try await stagePost(
      formEncoded(fields + [(name: "CheckMacValue", value: mac)]), contentType: formContentType,
      to: client.checkoutURL)
    let page = String(decoding: accepted.body, as: UTF8.self)
    #expect(accepted.status == 200)
    #expect(!page.contains("10200073"), "\(label): \(visibleText(page))")
    // the payment page shows the order back: its number, and the item's text escaped for HTML, `#` dividing lines
    #expect(page.contains("選擇支付方式"))
    #expect(page.contains(tradeNo))
    #expect(page.contains("測試商品 A*1 (紅)~_-.!"))
    #expect(page.contains("第二項 B&amp;C=2 &#39;d&#39;"))
  }

  @Test(arguments: [
    ("A%41 B+C 50% x1 B&C=2#玫瑰", "A%41 B+C 50% x1 B C 2#玫瑰"), ("A%2BB 玫瑰", "A%2BB 玫瑰"),
    ("Phone case", "Phone case"),
  ])
  func stageAnswersAboutANewTradeWithNothingInItsItemNameDecodedAndTheReplyVerifies(
    _ sent: String, _ answered: String
  ) async throws {
    let client = try stagePaymentClients.get()[0]
    let tradeNo = uniqueNumber("SQ")
    var fields = checkoutFields(
      merchantID: client.merchantID, tradeNo: tradeNo, itemName: sent, encryptType: "1")
    fields.append((name: "CustomField1", value: "a+b%41 %2B"))
    fields.append((name: "CheckMacValue", value: try client.checkMacValue(fields)))
    let made = try await stagePost(
      formEncoded(fields), contentType: formContentType, to: client.checkoutURL)
    let page = String(decoding: made.body, as: UTF8.self)
    #expect(made.status == 200)
    try #require(page.contains(tradeNo), "stage made no trade: \(visibleText(page))")

    let trade = try await stage { () async throws(EcpayError) in
      try await client.queryTradeInfo(merchantTradeNo: tradeNo, now: Date())
    }
    #expect(trade.field("ItemName") == answered)
    #expect(trade.customField1 == "a bA +")
    #expect(trade.merchantTradeNo == tradeNo)
    #expect(trade.tradeAmt == "1000")
    #expect(trade.tradeStatus == "0")
  }

  /// Texts that `checkMacValue(_:)` signs, each with what stage answers of it.
  private static let signed: [(name: String, sent: String, answered: String)] = [
    ("CustomField1", "x=y+z%", "x=y z%"), ("CustomField2", "x%2526y", "x%26y"),
    ("CustomField3", "x<y", "x<y"), ("CustomField4", "x%2By%41", "x+yA"),
    ("StoreID", "Ab/01", "Ab/01"),
  ]

  /// A checkout form with the texts of `signed`, but `changed` in the place of its own, and no CheckMacValue.
  private func formOfSignedTexts(
    client: EcpayPaymentClient, tradeNo: String, changed: (name: String, value: String)?
  ) -> [(name: String, value: String)] {
    checkoutFields(
      merchantID: client.merchantID, tradeNo: tradeNo, itemName: "Phone case", encryptType: "1")
      + Self.signed.map { own in
        if let changed, changed.name == own.name {
          changed
        } else {
          (name: own.name, value: own.sent)
        }
      }
  }

  /// The page that stage answers `form` with, signed by the keys, which refuse no form as `checkMacValue(_:)` does.
  private func checkoutPage(
    client: EcpayPaymentClient, form: [(name: String, value: String)]
  ) async throws -> String {
    let mac = client.keys.checkMacValue(form, encryptType: .sha256)
    let answer = try await stagePost(
      formEncoded(form + [(name: "CheckMacValue", value: mac)]), contentType: formContentType,
      to: client.checkoutURL)
    let page = String(decoding: answer.body, as: UTF8.self)
    try #require(answer.status == 200, "\(visibleText(page))")
    return page
  }

  @Test func stageAnswersReadablyAboutATradeWithEachKindOfTextThatIsSigned() async throws {
    let client = try stagePaymentClients.get()[0]
    let tradeNo = uniqueNumber("SF")
    let form = formOfSignedTexts(client: client, tradeNo: tradeNo, changed: nil)
    _ = try client.checkMacValue(form)
    let page = try await checkoutPage(client: client, form: form)
    try #require(page.contains(tradeNo), "stage made no trade: \(visibleText(page))")
    let trade = try await stage { () async throws(EcpayError) in
      try await client.queryTradeInfo(merchantTradeNo: tradeNo, now: Date())
    }
    for (name, _, answered) in Self.signed {
      #expect(trade.field(name) == answered, "\(name)")
    }
  }

  // Each form differs in one field from the one of the test above. `code` is that of the page that says that no trade was
  // made, nil where one is made and the answer about it is not read.
  @Test(arguments: [
    ("CustomField1", "x&y", nil), ("CustomField2", "x%26y", "10300027"),
    ("CustomField3", "x%3Cy", "10300027"), ("CustomField4", "x%26amp;y", nil),
    ("StoreID", "Ab&01", "10100401"), ("StoreID", "Ab-01", "10100401"),
  ])
  func stageMakesNoTradeOfAFormThatIsNotSignedOrOneItsAnswerCannotBeReadAbout(
    _ name: String, _ value: String, _ code: String?
  ) async throws {
    let client = try stagePaymentClients.get()[0]
    let tradeNo = uniqueNumber("SF")
    let form = formOfSignedTexts(
      client: client, tradeNo: tradeNo, changed: (name: name, value: value))
    #expect(throws: EcpayInputError.self) { try client.checkMacValue(form) }
    let page = try await checkoutPage(client: client, form: form)
    #expect(page.contains(tradeNo) == (code == nil), "\(visibleText(page))")
    if let code {
      #expect(page.contains(code), "\(visibleText(page))")
      return
    }
    do {
      let trade = try await stage { () async throws(EcpayError) in
        try await client.queryTradeInfo(merchantTradeNo: tradeNo, now: Date())
      }
      Issue.record(
        "queryTradeInfo about trade \(tradeNo), whose form had the \(name) \(value), gave an answer with the \(name) \(trade.field(name) ?? "none"), where .replyNotSigned was wanted"
      )
    } catch let error as EcpayError {
      #expect(error == .replyNotSigned(merchantID: client.merchantID))
    }
  }
}

/// A page's text without its tags, scripts and runs of white space.
private func visibleText(_ html: String) -> String {
  var text = html
  for pattern in ["<script[\\s\\S]*?</script>", "<style[\\s\\S]*?</style>", "<[^>]*>", "\\s+"] {
    text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
  }
  return String(text.prefix(400))
}
