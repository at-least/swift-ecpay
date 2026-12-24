import Ecpay
import Foundation
import Synchronization
import Testing

// The code between the two markers is README.md's usage example, compiled against the public API alone and run
// against the local fake with the dead proxy; `theReadmeShowsTheExampleThatIsTested` holds the two texts equal.

// README example begin
/// The two clients of a shop: ECPay's payment API and its B2C e-invoice API each have keys of their own.
struct EcpayClients {
  var payment: EcpayPaymentClient
  var invoice: EcpayInvoiceClient
}

/// The server cannot start: `names` are the variables that its environment lacks or has empty.
struct MissingSettings: Error, Equatable {
  var names: [String]
}

/// Called once, as the server starts, so that a key that is missing or cut short stops it there and not at the first
/// buyer. `urls` is `.stage` or `.production`; `environment` is `ProcessInfo.processInfo.environment`, read in the
/// program's `main`. ECPay publishes the stage merchant 2000132 with the payment keys 5294y06JbISpM5x9 and
/// v77hoKGq4kWxNNIS and the invoice keys ejCk326UnaZWKisg and q9jcZX8Ib9LM8wYk.
func makeClients(urls: EcpayURLs, environment: [String: String]) throws -> EcpayClients {
  var missing: [String] = []
  func setting(_ name: String) -> String {
    let value = environment[name] ?? ""
    if value.isEmpty { missing.append(name) }
    return value
  }
  let merchantID = setting("ECPAY_MERCHANT_ID")
  let payment = (key: setting("ECPAY_PAYMENT_HASH_KEY"), iv: setting("ECPAY_PAYMENT_HASH_IV"))
  let invoice = (key: setting("ECPAY_INVOICE_HASH_KEY"), iv: setting("ECPAY_INVOICE_HASH_IV"))
  guard missing.isEmpty else { throw MissingSettings(names: missing) }
  return EcpayClients(
    payment: try EcpayPaymentClient(
      merchantID: merchantID, keys: EcpayPaymentKeys(key: payment.key, iv: payment.iv), urls: urls,
      environment: environment),
    invoice: try EcpayInvoiceClient(
      merchantID: merchantID, keys: EcpayInvoiceKeys(key: invoice.key, iv: invoice.iv), urls: urls,
      environment: environment))
}

/// The form a browser POSTs to start an All-in-One checkout: its action URL and its hidden fields.
///
/// Give each trade a number that differs from every other by more than letter case: the CheckMacValue does not cover the
/// case, so a callback about abc1 verifies as one about ABC1 too.
func checkoutForm(
  client: EcpayPaymentClient, tradeNo: String, amount: Int, tradeDate: String
) throws -> (action: String, fields: [(name: String, value: String)]) {
  var fields: [(name: String, value: String)] = [
    (name: "MerchantID", value: client.merchantID),
    (name: "MerchantTradeNo", value: tradeNo),
    (name: "MerchantTradeDate", value: tradeDate),
    (name: "PaymentType", value: "aio"),
    (name: "TotalAmount", value: String(amount)),
    (name: "TradeDesc", value: "Order \(tradeNo)"),
    (name: "ItemName", value: "Phone case"),
    (name: "ReturnURL", value: "https://shop.example.com/ecpay/return"),
    (name: "ChoosePayment", value: "ALL"),
    (name: "EncryptType", value: "1"),
  ]
  fields.append((name: "CheckMacValue", value: try client.checkMacValue(fields)))
  return (action: client.checkoutURL, fields: fields)
}

/// What the shop wrote down when it made a checkout form.
struct Order {
  var tradeNo: String
  var amount: Int
  var paid: Bool
}

/// What a ReturnURL handler answers ECPay. `body` is the decoded fields of the POST body, `order` finds the shop's own
/// record of a MerchantTradeNo, `markPaid` records the payment, and `log` writes a line for the shop's own eyes.
func answerToCallback(
  client: EcpayPaymentClient, body: [(name: String, value: String)],
  order: (String) -> Order?, markPaid: (String) -> Void, log: (String) -> Void
) -> String {
  // Every refusal is the same answer, so a forger learns nothing from it.
  let refusal = "0|Error"
  let callback: EcpayCallback
  do {
    callback = try client.verifiedCallback(body)
  } catch {
    log("\(error)")
    return refusal
  }
  // A signature proves ECPay sent the fields, not that they are about this order: the merchant and the amount
  // are compared with the shop's own record.
  guard callback.field("MerchantID") == client.merchantID,
    let tradeNo = callback.field("MerchantTradeNo"), let recorded = order(tradeNo),
    callback.field("TradeAmt") == String(recorded.amount)
  else {
    log("a callback ECPay signed is about no order of this shop, or about another amount")
    return refusal
  }
  // ECPay repeats a callback until it reads "1|OK": one that comes again changes nothing. `SimulatePaid` is 1
  // for the test callback ECPay's merchant console sends, which is no payment.
  if callback.field("RtnCode") == "1", callback.field("SimulatePaid") != "1", !recorded.paid {
    markPaid(tradeNo)
  }
  return "1|OK"
}

/// Why there is no invoice number to give.
enum InvoicingError: Error, Equatable {
  /// The trade's status is neither 0 nor 1, nil where ECPay names none. By ECPay's document of QueryTradeInfo the
  /// payment failed (10200095) or the BNPL application was refused (10200163); ECPay's stage answers 10200047 for a
  /// trade it does not know.
  case tradeHasAnotherStatus(tradeNo: String, status: String?)
  /// ECPay says that the trade is paid, and its amount is no whole number, nil where ECPay names none.
  case amountIsNoNumber(tradeNo: String, amount: String?)
  /// The trade's invoice was voided (作廢) or cancelled (註銷), or ECPay does not say that it stands. ECPay takes a
  /// RelateNumber once, so where the trade is to have another invoice, that one needs a RelateNumber of its own.
  case invoiceDoesNotStand(tradeNo: String, invoiceNo: String)
  /// ECPay says that the trade has an invoice, and names no number.
  case invoiceHasNoNumber(tradeNo: String)
}

/// Asks ECPay whether the trade is paid and, if so, issues its invoice, unless it has one: the invoice's number, or nil
/// for a trade whose status is 0. That is one nobody has paid yet, and also one whose bank has not answered ECPay yet, or
/// whose BNPL application is not decided. By ECPay's document of QueryTradeInfo, ask again ten minutes later for a card
/// or TWQR; for ATM, CVS, BARCODE and BNPL, wait for the callback.
///
/// The trade's number is the invoice's RelateNumber too, and ECPay takes 123abc456 and 123ABC456 as one RelateNumber: of two
/// trades whose numbers differ by letter case alone, the second is given the number of the first's invoice and has none of
/// its own.
func invoicePaidTrade(clients: EcpayClients, tradeNo: String) async throws -> String? {
  let trade = try await clients.payment.queryTradeInfo(merchantTradeNo: tradeNo, now: Date())
  switch trade.tradeStatus {
  case "1": break
  case "0": return nil
  default:
    throw InvoicingError.tradeHasAnotherStatus(tradeNo: tradeNo, status: trade.tradeStatus)
  }
  guard let amount = trade.tradeAmt.flatMap({ Int64($0) }) else {
    throw InvoicingError.amountIsNoNumber(tradeNo: tradeNo, amount: trade.tradeAmt)
  }
  // The look-up returns two answers, 1 for the invoice and 2 for none, and throws any other: an invoice is issued only
  // where ECPay says that there is none.
  let existing = try await clients.invoice.lookUpInvoice(.relateNumber(tradeNo), now: Date())
  if existing.rtnCode != 2 {
    // That an invoice was found does not say that it stands: a voided one has `iisInvalidStatus` 1.
    guard existing.iisIssueStatus?.text == "1", existing.iisInvalidStatus?.text == "0" else {
      throw InvoicingError.invoiceDoesNotStand(tradeNo: tradeNo, invoiceNo: existing.iisNumber)
    }
    guard !existing.iisNumber.isEmpty else {
      throw InvoicingError.invoiceHasNoNumber(tradeNo: tradeNo)
    }
    return existing.iisNumber
  }
  let issued = try await clients.invoice.issueInvoice(
    EcpayIssueInvoiceInput(
      relateNumber: tradeNo,
      customerEmail: "buyer@example.com",
      print: .no,
      donation: .no,
      carrierType: .ecpay,
      taxType: .dutiable,
      salesAmount: amount,
      items: [
        EcpayInvoiceItem(
          itemSeq: 1, itemName: "Phone case", itemCount: 1, itemWord: "pc",
          itemPrice: Double(amount), itemTaxType: .dutiable, itemAmount: Double(amount))
      ],
      invType: .general,
      vat: .taxIncluded),
    now: Date())
  return issued.invoiceNo
}
// README example end

/// What the example's server reads as it starts: ECPay's published stage merchant and keys, and the dead proxy.
private let serverEnvironment = deadProxyEnvironment.merging([
  "ECPAY_MERCHANT_ID": stageMerchantID, "ECPAY_PAYMENT_HASH_KEY": stagePaymentKey,
  "ECPAY_PAYMENT_HASH_IV": stagePaymentIV, "ECPAY_INVOICE_HASH_KEY": stageInvoiceKey,
  "ECPAY_INVOICE_HASH_IV": stageInvoiceIV,
]) { $1 }

@Suite struct ReadmeExampleTests {
  @Test func theExamplesServerNamesEverySettingItLacksOfBothSetsOfKeys() {
    func missing(without names: [String]) -> [String] {
      do {
        _ = try makeClients(
          urls: .custom(origin: "http://127.0.0.1:1"),
          environment: serverEnvironment.filter { !names.contains($0.key) })
        return []
      } catch {
        return (error as? MissingSettings)?.names ?? ["\(error)"]
      }
    }
    #expect(missing(without: []) == [])
    #expect(missing(without: ["ECPAY_INVOICE_HASH_IV"]) == ["ECPAY_INVOICE_HASH_IV"])
    let keys = [
      "ECPAY_PAYMENT_HASH_KEY", "ECPAY_PAYMENT_HASH_IV", "ECPAY_INVOICE_HASH_KEY",
      "ECPAY_INVOICE_HASH_IV",
    ]
    #expect(missing(without: keys) == keys)
    #expect(missing(without: ["ECPAY_MERCHANT_ID"] + keys) == ["ECPAY_MERCHANT_ID"] + keys)
  }

  @Test func theReadmeShowsTheExampleThatIsTested() throws {
    let testFile = URL(filePath: #filePath)
    let source = try String(contentsOf: testFile, encoding: .utf8)
    let begin = try #require(source.range(of: "// README example " + "begin\n"))
    let end = try #require(source.range(of: "// README example " + "end\n"))
    let example = String(source[begin.upperBound..<end.lowerBound])
    let readme = try String(
      contentsOf: testFile.deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "README.md"), encoding: .utf8)
    #expect(readme.contains("```swift\nimport Ecpay\nimport Foundation\n\n\(example)```\n"))
  }

  @Test func theExampleSignsACheckoutAnswersACallbackAndInvoicesAPaidTrade() async throws {
    let responder: @Sendable (Received) -> FakeAnswer = { request in
      do {
        switch request.path {
        case "/Cashier/QueryTradeInfo/V5":
          return FakeAnswer(
            body: signedFormReply([
              (name: "MerchantID", value: stageMerchantID),
              (name: "MerchantTradeNo", value: "order0001"),
              (name: "TradeAmt", value: "300"), (name: "TradeStatus", value: "1"),
            ]))
        case "/B2CInvoice/GetIssue":
          return FakeAnswer(body: try encryptedEnvelope(json: #"{"RtnCode":2,"RtnMsg":"查無資料"}"#))
        case "/B2CInvoice/Issue":
          return FakeAnswer(
            body: try encryptedEnvelope(json: #"{"RtnCode":1,"InvoiceNo":"AB12345678"}"#))
        default:
          return FakeAnswer(status: 404)
        }
      } catch {
        return FakeAnswer(status: 500, body: "the fake could not encrypt: \(error)")
      }
    }
    try await withFakeECPay(responding: responder) { fake in
      let clients = try makeClients(
        urls: .custom(origin: fake.origin), environment: serverEnvironment)
      let client = clients.payment
      let form = try checkoutForm(
        client: client, tradeNo: "order0001", amount: 300, tradeDate: "2026/09/07 12:00:00")
      #expect(form.action == "\(fake.origin)/Cashier/AioCheckOut/V5")
      #expect(form.fields.last?.name == "CheckMacValue")
      // Python's hashlib.sha256 over the preimage ECPay documents, under the stage payment keys.
      #expect(
        form.fields.last?.value
          == "3FF3A1CF9601DD097D9E3C340C2654D88261A811316D89E01CBC34C1C74FB255")
      let orders = Mutex([Order(tradeNo: "order0001", amount: 300, paid: false)])
      let logged = Mutex<[String]>([])
      func answer(_ changes: [(name: String, value: String)]) throws -> String {
        var fields: [(name: String, value: String)] = [
          (name: "MerchantID", value: stageMerchantID),
          (name: "MerchantTradeNo", value: "order0001"),
          (name: "RtnCode", value: "1"), (name: "TradeAmt", value: "300"),
          (name: "SimulatePaid", value: "0"),
        ]
        for change in changes {
          fields.removeAll { $0.name == change.name }
          fields.append(change)
        }
        let mac = try stagePaymentKeys().checkMacValue(
          fields.filter { $0.name != "CheckMacValue" }, encryptType: .sha256)
        if !fields.contains(where: { $0.name == "CheckMacValue" }) {
          fields.append((name: "CheckMacValue", value: mac))
        }
        return answerToCallback(
          client: client, body: fields,
          order: { tradeNo in orders.withLock { $0.first { $0.tradeNo == tradeNo } } },
          markPaid: { tradeNo in
            orders.withLock { all in
              #expect(all.contains { $0.tradeNo == tradeNo && !$0.paid }, "paid twice")
              for index in all.indices where all[index].tradeNo == tradeNo {
                all[index].paid = true
              }
            }
          }, log: { line in logged.withLock { $0.append(line) } })
      }
      func paid() -> Bool { orders.withLock { $0[0].paid } }
      // each of these is signed by ECPay's keys and still not this order's payment
      #expect(try answer([(name: "CheckMacValue", value: "0")]) == "0|Error")
      #expect(try answer([(name: "MerchantID", value: sampleMerchantID)]) == "0|Error")
      #expect(try answer([(name: "MerchantTradeNo", value: "order0002")]) == "0|Error")
      #expect(try answer([(name: "TradeAmt", value: "1")]) == "0|Error")
      #expect(!paid())
      let lines = logged.withLock { $0 }
      #expect(lines.count == 4)
      #expect(lines.first?.hasPrefix("ecpay callback: the CheckMacValue is not the one") == true)
      #expect(try answer([(name: "SimulatePaid", value: "1")]) == "1|OK")
      #expect(try answer([(name: "RtnCode", value: "10100058")]) == "1|OK")
      #expect(!paid())
      #expect(try answer([]) == "1|OK")
      #expect(paid())
      #expect(try answer([]) == "1|OK")
      #expect(try await invoicePaidTrade(clients: clients, tradeNo: "order0001") == "AB12345678")
      #expect(
        fake.received.map(\.path)
          == ["/Cashier/QueryTradeInfo/V5", "/B2CInvoice/GetIssue", "/B2CInvoice/Issue"])
    }
  }
  /// A server that answers `invoicePaidTrade` about order0001: a trade of `status` and `amount`, `found` what GetIssue
  /// answers and `issued` what Issue does.
  private func invoicing(
    status: String? = "1", amount: String? = "300", found: String = #"{"RtnCode":2}"#,
    issued: String = #"{"RtnCode":1,"InvoiceNo":"AB12345678"}"#
  ) async throws -> (result: Result<String?, any Error>, asked: [String]) {
    var fields: [(name: String, value: String)] = [(name: "MerchantTradeNo", value: "order0001")]
    if let amount { fields.append((name: "TradeAmt", value: amount)) }
    if let status { fields.append((name: "TradeStatus", value: status)) }
    let trade = FakeAnswer(body: signedFormReply(fields))
    let invoice = FakeAnswer(body: try encryptedEnvelope(json: found))
    let issue = FakeAnswer(body: try encryptedEnvelope(json: issued))
    let responder: @Sendable (Received) -> FakeAnswer = { request in
      switch request.path {
      case "/Cashier/QueryTradeInfo/V5": trade
      case "/B2CInvoice/GetIssue": invoice
      case "/B2CInvoice/Issue": issue
      default: FakeAnswer(status: 404)
      }
    }
    return try await withFakeECPay(responding: responder) { fake in
      let clients = try makeClients(
        urls: .custom(origin: fake.origin), environment: serverEnvironment)
      let result: Result<String?, any Error>
      do {
        result = .success(try await invoicePaidTrade(clients: clients, tradeNo: "order0001"))
      } catch {
        result = .failure(error)
      }
      return (result: result, asked: fake.received.map { String($0.path.split(separator: "/")[1]) })
    }
  }

  @Test func theExampleGivesNilForAnUnpaidTradeAndAsksForNoInvoice() async throws {
    let unpaid = try await invoicing(status: "0")
    #expect(try unpaid.result.get() == nil)
    #expect(unpaid.asked == ["QueryTradeInfo"])
  }

  @Test(arguments: ["10200095", "10200163", "10200047", "", nil])
  func theExampleNamesAStatusThatIsNeither0Nor1(_ status: String?) async throws {
    let end = try await invoicing(status: status)
    #expect(end.asked == ["QueryTradeInfo"])
    #expect(
      throws: InvoicingError.tradeHasAnotherStatus(tradeNo: "order0001", status: status)
    ) {
      try end.result.get()
    }
  }

  @Test func theExampleGivesTheNumberOfAnInvoiceThatStandsAndIssuesNoOther() async throws {
    let standing = try await invoicing(
      found:
        #"{"RtnCode":1,"IIS_Relate_Number":"order0001","IIS_Number":"CD12345678","IIS_Issue_Status":"1","IIS_Invalid_Status":"0"}"#
    )
    #expect(try standing.result.get() == "CD12345678")
    #expect(standing.asked == ["QueryTradeInfo", "GetIssue"])
  }

  @Test
  func theExampleIssuesNothingWhereTheLookUpSaysNeitherThatThereIsAnInvoiceNorThatThereIsNone()
    async throws
  {
    let end = try await invoicing(found: #"{"RtnCode":9,"RtnMsg":"why"}"#)
    #expect(end.asked == ["QueryTradeInfo", "GetIssue"])
    #expect(throws: EcpayError.api(call: .getIssue, code: 9, message: "why")) {
      try end.result.get()
    }
  }

  @Test(arguments: ["", "300.5", "NT$300", nil])
  func theExampleSaysThatAPaidTradesAmountIsNoNumber(_ amount: String?) async throws {
    let unread = try await invoicing(amount: amount)
    #expect(unread.asked == ["QueryTradeInfo"])
    #expect(throws: InvoicingError.amountIsNoNumber(tradeNo: "order0001", amount: amount)) {
      try unread.result.get()
    }
  }

  @Test(arguments: [
    #""IIS_Issue_Status":"1","IIS_Invalid_Status":"1""#,
    #""IIS_Issue_Status":"0","IIS_Invalid_Status":"0""#, #""IIS_Issue_Status":"1""#,
    #""IIS_Invalid_Status":"0""#,
  ])
  func theExampleGivesNoInvoiceThatWasVoidedOrCancelledOrIsNotSaidToStand(
    _ statuses: String
  ) async throws {
    let voided = try await invoicing(
      found:
        #"{"RtnCode":1,"IIS_Relate_Number":"order0001","IIS_Number":"CD12345678",\#(statuses)}"#)
    #expect(voided.asked == ["QueryTradeInfo", "GetIssue"])
    #expect(
      throws: InvoicingError.invoiceDoesNotStand(tradeNo: "order0001", invoiceNo: "CD12345678")
    ) {
      try voided.result.get()
    }
  }

  @Test func theExampleTakesAnEmptyInvoiceNumberForNoNumber() async throws {
    let found = try await invoicing(
      found:
        #"{"RtnCode":1,"IIS_Relate_Number":"order0001","IIS_Issue_Status":"1","IIS_Invalid_Status":"0"}"#
    )
    #expect(throws: InvoicingError.invoiceHasNoNumber(tradeNo: "order0001")) {
      try found.result.get()
    }
    let issued = try await invoicing(issued: #"{"RtnCode":1}"#)
    #expect(issued.asked == ["QueryTradeInfo", "GetIssue", "Issue"])
    #expect(throws: EcpayError.issuedWithoutNumber(relateNumber: "order0001")) {
      try issued.result.get()
    }
  }

  @Test func theExampleAnswersASignedCallbackWithANameOf1MiBWithoutComparingItAsAString()
    async throws
  {
    let client = try makeClients(
      urls: .custom(origin: "http://127.0.0.1:1"), environment: serverEnvironment
    ).payment
    let keys = try stagePaymentKeys()
    let longName = slowestTextAsAString
    let ended = await resultWithin(.seconds(10)) {
      let fields: [(name: String, value: String)] = [
        (name: "MerchantID", value: stageMerchantID), (name: "MerchantTradeNo", value: "order0001"),
        (name: "RtnCode", value: "1"), (name: "TradeAmt", value: "300"),
        (name: longName, value: ""),
      ]
      let mac = keys.checkMacValue(fields, encryptType: .sha256)
      return answerToCallback(
        client: client, body: fields + [(name: "CheckMacValue", value: mac)],
        order: { Order(tradeNo: $0, amount: 300, paid: true) }, markPaid: { _ in }, log: { _ in })
    }
    let answer = try #require(
      ended,
      """
      answerToCallback had not ended after 10 s on a signed callback with a field whose name is 1 MiB of combining \
      marks, which takes it well under a second: look in verifiedCallback and EcpayCallback.field for a name that is \
      compared with == and not by its bytes.
      """)
    #expect(answer == "1|OK")
  }
}
