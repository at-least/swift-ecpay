import Foundation
import Testing

@testable import Ecpay

/// Characters each encoding on the way treats specially: .NET's and PHP's reserved ones, `~`, `+`, `%`, `&`, `=`,
/// both quotes, a space, and text beyond ASCII.
private let trickyText = "全部!混~合*(字).-_%+&=/:'\"測試ABC123 空格"

private func issueInput(_ relateNumber: String) -> IssueInvoiceInput {
  IssueInvoiceInput(
    relateNumber: relateNumber,
    customerPhone: "0912345678",
    customerEmail: "sandbox@example.com",
    print: .no,
    donation: .no,
    taxType: .dutiable,
    salesAmount: 100,
    items: [
      EcpayInvoiceItem(
        itemSeq: 1, itemName: "stage test item", itemCount: 1, itemWord: "個", itemPrice: 100,
        itemTaxType: .dutiable, itemAmount: 100)
    ],
    invType: .general,
    vat: .taxIncluded)
}

/// About thirty requests a run, one after another.
@Suite(.serialized) struct StageTests {
  @Test func stageIssuesAnInvoiceReturnsItsTextAndNumbersUnchangedAndVoidsItOnce() async throws {
    let client = try stageInvoiceClient.get()
    let relateNumber = uniqueNumber("SE")
    var input = issueInput(relateNumber)
    input.customerName = trickyText
    input.invoiceRemark = trickyText
    input.items = [
      EcpayInvoiceItem(
        itemSeq: 1, itemName: trickyText, itemCount: 2, itemWord: "個", itemPrice: 37.5,
        itemTaxType: .dutiable, itemAmount: 75),
      EcpayInvoiceItem(
        itemSeq: 2, itemName: "whole numbers", itemCount: 1, itemWord: "個", itemPrice: 25,
        itemTaxType: .dutiable, itemAmount: 25),
    ]
    guard case .accepted(let issued) = try await issueOnStage(input) else {
      throw StageRefusedAnIssue()
    }
    let day = String(issued.invoiceDate.prefix(10))
    var failure: (any Error)?
    do {
      #expect(issued.rtnCode == 1)
      #expect(issued.invoiceNo.count == 10)
      #expect(issued.randomNumber.count == 4)

      let read = try await stage { () async throws(EcpayError) in
        try await client.getIssue(.relateNumber(relateNumber), now: Date())
      }
      #expect(read.rtnCode == 1)
      #expect(read.iisNumber == issued.invoiceNo)
      #expect(read.iisRelateNumber == relateNumber)
      #expect(read.iisRandomNumber == issued.randomNumber)
      #expect(read.iisCustomerName == trickyText)
      #expect(read.invoiceRemark == trickyText)
      #expect(read.iisSalesAmount?.text == "100")
      #expect(read.iisMerID?.text == client.merchantID)
      #expect(read.items?.map(\.itemName) == [trickyText, "whole numbers"])
      #expect(read.items?.map(\.itemCount) == [2, 1])
      #expect(read.items?.map(\.itemPrice) == [37.5, 25])
      #expect(read.items?.map(\.itemAmount) == [75, 25])

      let byNumber = try await stage { () async throws(EcpayError) in
        try await client.getIssue(.invoice(no: issued.invoiceNo, date: day), now: Date())
      }
      #expect(byNumber.rtnCode == 1)
      #expect(byNumber.iisRelateNumber == relateNumber)

      switch try await issueOnStage(input) {
      case .accepted(let twice):
        Issue.record("stage issued one RelateNumber twice")
        if twice.invoiceNo != issued.invoiceNo { try await voidStageInvoice(twice) }
      case .refused(let code, let message):
        #expect(code == 5_070_357)
        #expect(message == "B2C開立發票 自訂編號重覆，請重新設定")
      }

      let longReason = try await stageAnswer { () async throws(EcpayError) in
        try await client.invalid(
          InvalidInvoiceInput(
            invoiceNo: issued.invoiceNo, invoiceDate: day, reason: "a reason of 21 chars."),
          now: Date())
      }
      switch longReason {
      case .accepted:
        Issue.record("stage voided an invoice for a reason of 21 characters")
        return
      case .refused(let code, let message):
        #expect(code == 2_009_005)
        #expect(message == "作廢原因長度錯誤")
      }
    } catch {
      failure = error
    }
    try await voidStageInvoice(issued)
    if let failure { throw failure }

    let again = try await stageAnswer { () async throws(EcpayError) in
      try await client.invalid(
        InvalidInvoiceInput(invoiceNo: issued.invoiceNo, invoiceDate: day, reason: "stage test"),
        now: Date())
    }
    switch again {
    case .accepted:
      Issue.record("stage voided one invoice twice")
    case .refused(let code, let message):
      #expect(code == 5_070_453)
      #expect(message == "B2C作廢發票 該發票已被作廢過")
    }
  }

  @Test(arguments: ["ecpayCarrier", "printed", "donated"])
  func stageAcceptsTheFlagsOfAnInvoiceAndReturnsThem(_ kind: String) async throws {
    let client = try stageInvoiceClient.get()
    let relateNumber = uniqueNumber("SF")
    var input = issueInput(relateNumber)
    switch kind {
    case "ecpayCarrier":
      input.carrierType = .ecpay
    case "printed":
      input.print = .yes
      input.customerName = "Stage Buyer"
      input.customerAddr = "台北市南港區三重路19-2號"
    default:
      input.donation = .yes
      input.loveCode = "168001"
    }
    try await withStageInvoice(input) { issued in
      let read = try await stage { () async throws(EcpayError) in
        try await client.getIssue(.relateNumber(relateNumber), now: Date())
      }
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
      input.carrierType = EcpayCarrierType(rawValue: "9")
      expected = (2_001_096, "載具類別格式錯誤")
    } else {
      input.taxType = EcpayTaxType(rawValue: "7")
      expected = (2_001_019, "課稅別格式錯誤")
    }
    switch try await issueOnStage(input) {
    case .accepted(let issued):
      Issue.record("stage issued an invoice with \(field) it does not know")
      try await voidStageInvoice(issued)
    case .refused(let code, let message):
      #expect(code == expected.code)
      #expect(message == expected.message)
    }
  }

  @Test func stageAnswersAnUnknownRelateNumberWithRtnCode2InAnEnvelopeWhoseHeaderIsRpHeader()
    async throws
  {
    let client = try stageInvoiceClient.get()
    let relateNumber = uniqueNumber("SU")
    let unknown = try await stage { () async throws(EcpayError) in
      try await client.getIssue(.relateNumber(relateNumber), now: Date())
    }
    #expect(unknown.rtnCode == 2)
    #expect(unknown.rtnMsg == "查無發票資料，請重新確認")
    #expect(unknown.iisNumber.isEmpty)

    let raw = try await stageEnvelope(
      action: "GetIssue",
      payload: #"{"MerchantID":"\#(client.merchantID)","RelateNumber":"\#(relateNumber)"}"#,
      timestamp: Date())
    let envelope = try parseJSON(raw.utf8)
    #expect(envelope.member("RqHeader") == nil, "\(raw)")
    guard case .number(let timestamp)? = envelope.member("RpHeader")?.member("Timestamp"),
      case .string(let data)? = envelope.member("Data")
    else {
      Issue.record("stage's envelope has no RpHeader.Timestamp or no Data: \(raw)")
      return
    }
    #expect(timestamp.int64 != nil)
    #expect(envelope.member("TransCode") == .int(1))
    #expect(
      try stageInvoiceKeys.get().decryptData(data)
        == #"{"RtnCode":2,"RtnMsg":"查無發票資料，請重新確認"}"#)
  }

  @Test func stageRefusesDataEncryptedWithOtherKeysBeforeItReadsIt() async throws {
    let client = try stageInvoiceClientWithOtherKeys.get()
    do {
      let answer = try await client.getIssue(.relateNumber(uniqueNumber("SK")), now: Date())
      Issue.record("stage read Data it could not decrypt: \(answer.rtnCode) \(answer.rtnMsg)")
    } catch {
      switch error {
      case .transportUnreachable(let reason):
        throw StageUnreachable(reason: reason)
      case .httpStatus(.invoice, let status, let body):
        #expect(status == 500)
        #expect(body.contains(#""TransCode":110"#))
        #expect(body.contains("decrypt"))
      default:
        throw error
      }
    }
  }

  // Stage refuses these before it reads Data, with status 500 and the envelope as the body: the caller sees
  // `.httpStatus`, not `.transCode`.
  @Test func stageRefusesATimestampOf2020WithStatus500AndTransCode104InItsBody() async throws {
    let client = try stageInvoiceClient.get()
    let longPast = Date(timeIntervalSince1970: 1_600_000_000)
    do {
      let answer = try await client.getIssue(.relateNumber(uniqueNumber("ST")), now: longPast)
      Issue.record("stage answered a Timestamp of 2020: \(answer.rtnCode) \(answer.rtnMsg)")
    } catch {
      switch error {
      case .transportUnreachable(let reason):
        throw StageUnreachable(reason: reason)
      case .httpStatus(.invoice, let status, let body):
        #expect(status == 500)
        #expect(body.contains(#""TransCode":104"#))
        #expect(body.contains("Timestamp"))
      default:
        throw error
      }
    }
  }

  @Test(arguments: [0, 1])
  func stageSignsItsQueryTradeInfoReplyAsThisPackageDoesAndAnUnknownTradeIs10200047(
    _ merchant: Int
  ) async throws {
    let client = try stagePaymentClients.get()[merchant]
    let tradeNo = uniqueNumber("SQ")
    let reply = try await stage { () async throws(EcpayError) in
      try await client.queryTradeInfo(merchantTradeNo: tradeNo, now: Date())
    }
    #expect(reply.tradeStatus == "10200047")
    #expect(reply.merchantTradeNo == tradeNo)
    #expect(reply.merchantID == client.merchantID)
    #expect(reply.tradeNo.isEmpty)
  }

  @Test(arguments: [0, 1], ["1", "0"])
  func stageShowsItsPaymentPageForACheckoutThisPackageSignedAndRefusesItWithOneCharacterChanged(
    _ merchant: Int, _ encryptType: String
  ) async throws {
    let client = try stagePaymentClients.get()[merchant]
    let tradeNo = uniqueNumber("SC")
    let fields: [(name: String, value: String)] = [
      (name: "MerchantID", value: client.merchantID),
      (name: "MerchantTradeNo", value: tradeNo),
      (name: "MerchantTradeDate", value: taipeiNow()),
      (name: "PaymentType", value: "aio"),
      (name: "TotalAmount", value: "1000"),
      (name: "TradeDesc", value: "swift-ecpay stage test (a+b) ~ 50%!"),
      (name: "ItemName", value: "測試商品 A*1 (紅)~_-.!#第二項 B&C=2 'd'"),
      (name: "ReturnURL", value: "https://example.com/ecpay/return?a=1&b=2"),
      (name: "ChoosePayment", value: "ALL"),
      (name: "EncryptType", value: encryptType),
    ]
    let mac = try client.checkMacValue(fields)
    #expect(mac.count == (encryptType == "0" ? 32 : 64))
    let form = "application/x-www-form-urlencoded"
    let label = "\(client.merchantID) EncryptType \(encryptType)"

    let changed = (mac.hasPrefix("A") ? "B" : "A") + mac.dropFirst()
    let refused = try await stagePost(
      formEncoded(fields + [(name: "CheckMacValue", value: changed)]), contentType: form,
      to: try client.checkoutURL())
    let failure = String(decoding: refused.body, as: UTF8.self)
    #expect(refused.status == 200)
    #expect(failure.contains("10200073"), "\(label): \(visibleText(failure))")
    #expect(failure.contains("CheckMacValue Error"))
    #expect(!failure.contains(tradeNo))

    let accepted = try await stagePost(
      formEncoded(fields + [(name: "CheckMacValue", value: mac)]), contentType: form,
      to: try client.checkoutURL())
    let page = String(decoding: accepted.body, as: UTF8.self)
    #expect(accepted.status == 200)
    #expect(!page.contains("10200073"), "\(label): \(visibleText(page))")
    // the payment page shows the order back: its number, and the item's text escaped for HTML, `#` dividing lines
    #expect(page.contains("選擇支付方式"))
    #expect(page.contains(tradeNo))
    #expect(page.contains("測試商品 A*1 (紅)~_-.!"))
    #expect(page.contains("第二項 B&amp;C=2 &#39;d&#39;"))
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
