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

/// Called once, as the server starts, so that a key that is missing or cut short, or a proxy variable that cannot be used,
/// stops it there and not at the first buyer. `urls` is `.stage` or `.production`; `environment` is
/// `ProcessInfo.processInfo.environment`, read in the program's `main`. ECPay publishes the stage merchant 2000132 with the
/// payment keys 5294y06JbISpM5x9 and v77hoKGq4kWxNNIS and the invoice keys ejCk326UnaZWKisg and q9jcZX8Ib9LM8wYk.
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
      merchantID: merchantID, keys: EcpayPaymentKeys(key: payment.key, iv: payment.iv),
      url: urls.payment, environment: environment),
    invoice: try EcpayInvoiceClient(
      merchantID: merchantID, keys: EcpayInvoiceKeys(key: invoice.key, iv: invoice.iv),
      url: urls.invoice, environment: environment))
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

/// What the shop wrote down when it made a checkout form, and whether `answerToCallback`, the shop's own asking or a person
/// who looked in ECPay's merchant console has had it marked paid since.
struct Order {
  var tradeNo: String
  var amount: Int
  var paid: Bool
}

/// Whether TradeStatus 1 of `trade` says by itself that the trade is paid. It does not of a BNPL trade (無卡分期), and not of
/// one whose PaymentType is missing or empty, which may be one: nobody has seen what ECPay answers about a BNPL trade, and
/// about an unpaid trade its stage answers an empty PaymentType. A trade of which this is false is paid once a callback to
/// the ReturnURL has said so with RtnCode 1 and the status is 1 too.
///
/// ECPay's documents, read on 2026-12-25, say of BNPL:
/// - https://developers.ecpay.com.tw/2890/ (QueryTradeInfo): the ReturnURL alone tells the result of the payment
///   (BNPL只能透過 ReturnURL 來接收付款結果通知), and TradeStatus 1 is that the buyer's application succeeded
///   (消費者申請成功), where it is a paid trade of every other method.
/// - https://developers.ecpay.com.tw/36659/ (the BNPL order): that result comes 1 to 3 working days after the approval, and
///   where it does not, the shop is to ask QueryTradeInfo. No document says how that answer then tells a paid trade from
///   one that is approved.
/// - https://developers.ecpay.com.tw/37517/ (the callback to the PaymentInfoURL): RtnCode 2 is an application under way, any
///   other a failure, and neither says that the application succeeded or that anything was paid. The PaymentType of its own
///   example is CVS_CVS, so that callback does not tell a BNPL trade by it.
/// - https://developers.ecpay.com.tw/5686/ (the payment types): BNPL_URICH and BNPL_ZINGALA. It may get more.
func statusAloneSaysPaid(_ trade: EcpayQueryTradeInfoOutput) -> Bool {
  guard let paymentType = trade.paymentType, !paymentType.isEmpty else { return false }
  return !paymentType.hasPrefix("BNPL")
}

/// What a ReturnURL handler answers ECPay. `body` is the decoded fields of the POST body, `order` finds the shop's own
/// record of a MerchantTradeNo, `markPaid` records the payment, and changes nothing where it is recorded already, as two
/// callbacks about one trade may be answered at the same time, and `log` writes a line for the shop's own eyes.
///
/// Callbacks alone do not get every paid order marked. By ECPay's document, a callback that is not answered "1|OK" is sent
/// again after 5 to 15 minutes, four times that day, and then no more: a paid order whose callbacks all came while ECPay
/// could not be asked, or while the trade's status was not yet 1, would stay unpaid for good. So the shop also asks
/// `queryTradeInfo` by itself about each of its orders that is still unpaid, and marks it paid by the same status and amount
/// as here. It does so until the payment deadline that the form gave has passed, and for some days more. By ECPay's
/// documents that deadline is `ExpireDate` for ATM, 3 days where the form gives none and 60 at most, and `StoreExpireDate`
/// for CVS (in minutes) and BARCODE (in days), 7 days where it gives none and 30 at most; for CVS it is the last moment to
/// print the slip, which has a deadline of its own on it. The shop asks about one order after another: ECPay answers calls
/// that come too fast with status 403, and wants 30 minutes without one.
///
/// Its own asking marks no order paid by a status 1 of which `statusAloneSaysPaid` is false, and does not pass over that
/// order either: the buyer may have paid, and every callback that said so may have been refused here. It tells a person of
/// each such order. By ECPay's document the payment's result comes 1 to 3 working days after the approval, and the answer
/// does not say when that was: so the result is late once 3 working days have passed since the asking that first gave status
/// 1. The person then looks the trade up in ECPay's merchant console, and has the order marked paid where that says so.
func answerToCallback(
  client: EcpayPaymentClient, body: [(name: String, value: String)],
  order: (String) -> Order?, markPaid: (String) -> Void, log: (String) -> Void
) async -> String {
  // Every refusal is the same answer, so a forger learns nothing from it. ECPay sends the callback again, a few times.
  let refusal = "0|Error"
  let callback: EcpayCallback
  do {
    callback = try client.verifiedCallback(body)
  } catch {
    log("\(error)")
    return refusal
  }
  // The signature does not prove that ECPay sent the fields: the shop signs its checkout forms with the same keys.
  guard callback.field("MerchantID") == client.merchantID,
    let tradeNo = callback.field("MerchantTradeNo"), let recorded = order(tradeNo)
  else {
    log("a callback with a right CheckMacValue is about no order of this shop")
    return refusal
  }
  // Any other RtnCode is no payment, or none yet. The callback is answered "1|OK" and does not come again, so its code is
  // written down here. Should the order be paid later, the shop's own asking finds it, but for a trade of BNPL: its payment is
  // told by another callback to the ReturnURL, with RtnCode 1, and where that never comes or is refused here, the asking has
  // a person look the trade up.
  guard callback.field("RtnCode") == "1" else {
    log(
      "a callback about order \(recorded.tradeNo) has RtnCode \(callback.field("RtnCode") ?? "none"), and 1 alone is a payment: look the trade up in ECPay's merchant console"
    )
    return "1|OK"
  }
  // A callback that comes again changes nothing. `SimulatePaid` is 1 for the test callback ECPay's merchant console
  // sends, which is no payment.
  guard callback.field("SimulatePaid") != "1", !recorded.paid else { return "1|OK" }
  // ECPay's signature does not hold where one field ends and the next begins, so the callback says only which trade to ask
  // ECPay about, and the answer alone says whether it is paid, and with what amount. Where `statusAloneSaysPaid` is false the
  // answer does not say that for certain: the order is marked paid here because this callback has RtnCode 1 and the answer
  // agrees.
  // Where many callbacks come at once, ECPay may answer this call with status 403 too, as one that comes too fast: the
  // callback is then refused as below.
  let trade: EcpayQueryTradeInfoOutput
  do {
    trade = try await client.queryTradeInfo(merchantTradeNo: tradeNo, now: Date())
  } catch {
    log("\(error)")
    return refusal
  }
  guard trade.tradeStatus == "1", trade.tradeAmt == String(recorded.amount) else {
    log(
      "a callback says that order \(recorded.tradeNo) is paid, and ECPay answers TradeStatus \(trade.tradeStatus ?? "none") and TradeAmt \(trade.tradeAmt ?? "none"), where 1 and \(recorded.amount) were wanted"
    )
    return refusal
  }
  markPaid(tradeNo)
  return "1|OK"
}

/// Why there is no invoice number to give.
enum InvoicingError: Error, Equatable {
  /// The trade's status is neither 0 nor 1, nil where ECPay names none. By ECPay's document of QueryTradeInfo the
  /// payment failed (10200095) or the BNPL application was refused (10200163); ECPay's stage answers 10200047 for a
  /// trade it does not know.
  case tradeHasAnotherStatus(tradeNo: String, status: String?)
  /// The trade's status is 1, which does not say by itself that this trade is paid, as `statusAloneSaysPaid` tells, and the
  /// order is not marked paid, as no callback has said so. It is no order that nobody paid: the buyer may have. Tell a person,
  /// who looks the trade up in ECPay's merchant console once the result is late, as `answerToCallback` says, and has the
  /// order marked paid where that says so. `paymentType` is nil where ECPay names none.
  case paymentToBeConfirmedInMerchantConsole(tradeNo: String, paymentType: String?)
  /// ECPay says that the trade is paid, with another amount than the order's, nil where ECPay names none. Tell a person, who
  /// looks the trade up in ECPay's merchant console: nothing is invoiced.
  case tradeHasAnotherAmount(tradeNo: String, amount: String?, wanted: Int)
  /// The trade's invoice was voided (作廢) or cancelled (註銷). ECPay takes a RelateNumber once, so where the trade is to
  /// have another invoice, that one needs a RelateNumber of its own.
  case invoiceDoesNotStand(tradeNo: String, invoiceNo: String)
}

/// Asks ECPay whether the trade of `order` is paid, with the order's amount, and if so issues its invoice, unless it has one:
/// the invoice's number, or nil for a trade whose status is 0.
///
/// That is one nobody has paid yet, and also one whose bank has not answered ECPay yet, or whose BNPL application is not
/// decided. By ECPay's document of QueryTradeInfo, ask again ten minutes later for a card or TWQR; for ATM, CVS, BARCODE and
/// BNPL, wait for the callback. Where none comes, the shop's own asking does what `answerToCallback` says.
///
/// `order` is the shop's record as it is now: read it again after `markPaid`, as one that was read before still says that the
/// order is not paid, and a BNPL trade then throws `paymentToBeConfirmedInMerchantConsole`.
///
/// The trade's number is the invoice's RelateNumber too, and ECPay takes 123abc456 and 123ABC456 as one RelateNumber: of two
/// trades whose numbers differ by letter case alone, the second is given the number of the first's invoice and has none of
/// its own.
func invoicePaidTrade(clients: EcpayClients, order: Order) async throws -> String? {
  let tradeNo = order.tradeNo
  let trade = try await clients.payment.queryTradeInfo(merchantTradeNo: tradeNo, now: Date())
  switch trade.tradeStatus {
  case "1":
    guard order.paid || statusAloneSaysPaid(trade) else {
      throw InvoicingError.paymentToBeConfirmedInMerchantConsole(
        tradeNo: tradeNo, paymentType: trade.paymentType)
    }
  case "0": return nil
  default:
    throw InvoicingError.tradeHasAnotherStatus(tradeNo: tradeNo, status: trade.tradeStatus)
  }
  guard trade.tradeAmt == String(order.amount) else {
    throw InvoicingError.tradeHasAnotherAmount(
      tradeNo: tradeNo, amount: trade.tradeAmt, wanted: order.amount)
  }
  // The look-up returns the invoice or ECPay's word that there is none, and throws every other answer: an invoice is issued
  // only where ECPay says that there is none.
  switch try await clients.invoice.lookUpInvoice(.relateNumber(tradeNo), now: Date()) {
  case .noInvoice: break
  case .invoice(let found):
    // That an invoice was found does not say that it stands. An answer that does not say whether it does is thrown too.
    guard found.standing == .stands else {
      throw InvoicingError.invoiceDoesNotStand(tradeNo: tradeNo, invoiceNo: found.iisNumber)
    }
    return found.iisNumber
  }
  let issued = try await clients.invoice.issueInvoice(
    EcpayIssueInvoiceInput(
      relateNumber: tradeNo,
      customerEmail: "buyer@example.com",
      recipient: .person(carrier: .ecpay),
      tax: .dutiable(),
      salesAmount: Int64(order.amount),
      items: [
        EcpayInvoiceItem(
          itemSeq: 1, itemName: "Phone case", itemCount: 1, itemWord: "pc",
          itemPrice: Double(order.amount), itemTaxType: .dutiable, itemAmount: Double(order.amount))
      ],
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

  @Test func theExamplesServerDoesNotStartWithAProxyThatCannotBeUsed() {
    let environment = serverEnvironment.merging(["HTTPS_PROXY": "socks5://127.0.0.1:1080"]) { $1 }
    #expect(throws: EcpayInputError.self) {
      try makeClients(urls: .custom(origin: "https://ecpay.invalid"), environment: environment)
    }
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
            body: try signedTradeInfoReply([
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
      let marked = Mutex<[String]>([])
      let answer = await answerToCallback(
        client: client, body: try signedCallback([]),
        order: { Order(tradeNo: $0, amount: 300, paid: false) },
        markPaid: { tradeNo in marked.withLock { $0.append(tradeNo) } },
        log: {
          Issue.record(
            "answerToCallback, given the callback of a payment that QueryTradeInfo confirms, logged \"\($0)\", where it was to log nothing"
          )
        })
      #expect(answer == "1|OK")
      #expect(marked.withLock { $0 } == ["order0001"])
      #expect(
        try await invoicePaidTrade(
          clients: clients, order: Order(tradeNo: "order0001", amount: 300, paid: true))
          == "AB12345678")
      #expect(
        fake.received.map(\.path)
          == [
            "/Cashier/QueryTradeInfo/V5", "/Cashier/QueryTradeInfo/V5", "/B2CInvoice/GetIssue",
            "/B2CInvoice/Issue",
          ])
    }
  }

  /// The fields of a callback that says that order0001 is paid with 300, with `changes` in place of its own, signed with
  /// the keys of 2000132 unless they have a `CheckMacValue`.
  private func signedCallback(
    _ changes: [(name: String, value: String)]
  ) throws -> [(name: String, value: String)] {
    let paid: [(name: String, value: String)] = [
      (name: "MerchantID", value: stageMerchantID), (name: "MerchantTradeNo", value: "order0001"),
      (name: "RtnCode", value: "1"), (name: "TradeAmt", value: "300"),
      (name: "SimulatePaid", value: "0"),
    ]
    let fields = paid.filter { own in !changes.contains { $0.name == own.name } } + changes
    if changes.contains(where: { $0.name == "CheckMacValue" }) { return fields }
    let mac = try stagePaymentKeys().checkMacValue(fields, encryptType: .sha256)
    return fields + [(name: "CheckMacValue", value: mac)]
  }

  /// What the example's handler does with `signedCallback(changes)` in a shop whose one order is order0001 of 300, `paid`
  /// before or not, where ECPay answers `trade` when it is asked about it.
  private func handling(
    _ changes: [(name: String, value: String)] = [], paid: Bool = false, trade: FakeAnswer
  ) async throws -> (answer: String, marked: [String], logged: [String], asked: Int) {
    try await withFakeECPay(answering: trade) { fake in
      let client = try makeClients(
        urls: .custom(origin: fake.origin), environment: serverEnvironment
      ).payment
      let marked = Mutex<[String]>([])
      let logged = Mutex<[String]>([])
      let answer = await answerToCallback(
        client: client, body: try signedCallback(changes),
        order: { $0 == "order0001" ? Order(tradeNo: $0, amount: 300, paid: paid) : nil },
        markPaid: { tradeNo in marked.withLock { $0.append(tradeNo) } },
        log: { line in logged.withLock { $0.append(line) } })
      return (
        answer: answer, marked: marked.withLock { $0 }, logged: logged.withLock { $0 },
        asked: fake.received.count
      )
    }
  }

  /// ECPay's signed answer about order0001.
  private func trade(
    status: String?, amount: String?, paymentType: String? = "Credit_CreditCard"
  ) throws -> FakeAnswer {
    var fields: [(name: String, value: String)] = [(name: "MerchantTradeNo", value: "order0001")]
    if let paymentType { fields.append((name: "PaymentType", value: paymentType)) }
    if let amount { fields.append((name: "TradeAmt", value: amount)) }
    if let status { fields.append((name: "TradeStatus", value: status)) }
    return try FakeAnswer(body: signedTradeInfoReply(fields))
  }

  @Test func theExampleRefusesACallbackThatIsNotSignedOrIsAboutNoOrderAndAsksECPayNothing()
    async throws
  {
    let paid = try trade(status: "1", amount: "300")
    let forged = try await handling([(name: "CheckMacValue", value: "0")], trade: paid)
    #expect(forged.logged.count == 1)
    #expect(
      forged.logged.first?.hasPrefix("ecpay callback: the CheckMacValue is not the one") == true)
    let anothers = try await handling([(name: "MerchantID", value: sampleMerchantID)], trade: paid)
    let unknown = try await handling([(name: "MerchantTradeNo", value: "order0002")], trade: paid)
    for strange in [anothers, unknown] {
      #expect(
        strange.logged == ["a callback with a right CheckMacValue is about no order of this shop"])
    }
    for refused in [forged, anothers, unknown] {
      #expect(refused.answer == "0|Error")
      #expect(refused.marked == [])
      #expect(refused.asked == 0)
    }
  }

  @Test func theExampleTakesACallbackThatIsNoNewPaymentAndAsksECPayNothing() async throws {
    let paid = try trade(status: "1", amount: "300")
    let notPaid =
      "a callback about order order0001 has RtnCode 10100058, and 1 alone is a payment: look the trade up in ECPay's merchant console"
    for (taken, logged) in [
      (try await handling([(name: "SimulatePaid", value: "1")], trade: paid), []),
      (try await handling([(name: "RtnCode", value: "10100058")], trade: paid), [notPaid]),
      (try await handling(paid: true, trade: paid), []),
    ] {
      #expect(taken.answer == "1|OK")
      #expect(taken.marked == [])
      #expect(taken.logged == logged)
      #expect(taken.asked == 0)
    }
  }

  @Test func theExampleMarksAnOrderPaidByECPaysAnswerAndNotByTheCallbacksAmount() async throws {
    for amount in ["300", "1"] {
      let paid = try await handling(
        [(name: "TradeAmt", value: amount)], trade: trade(status: "1", amount: "300"))
      #expect(paid.answer == "1|OK", "\(amount)")
      #expect(paid.marked == ["order0001"], "\(amount)")
      #expect(paid.logged == [], "\(amount)")
      #expect(paid.asked == 1, "\(amount)")
    }
  }

  @Test func theExampleMarksNoOrderPaidThatECPayDoesNotSayIsPaidWithItsAmount() async throws {
    let answers: [(status: String?, amount: String?, said: String)] = [
      ("0", "300", "TradeStatus 0 and TradeAmt 300"),
      ("10200095", "300", "TradeStatus 10200095 and TradeAmt 300"),
      (nil, "300", "TradeStatus none and TradeAmt 300"),
      ("1", "1", "TradeStatus 1 and TradeAmt 1"),
      ("1", nil, "TradeStatus 1 and TradeAmt none"),
    ]
    for (status, amount, said) in answers {
      let refused = try await handling(trade: trade(status: status, amount: amount))
      #expect(refused.answer == "0|Error", "\(said)")
      #expect(refused.marked == [], "\(said)")
      #expect(
        refused.logged == [
          "a callback says that order order0001 is paid, and ECPay answers \(said), where 1 and 300 were wanted"
        ])
    }
    let failed = try await handling(trade: FakeAnswer(status: 502, body: "Bad Gateway"))
    #expect(failed.answer == "0|Error")
    #expect(failed.marked == [])
    #expect(failed.logged.count == 1)
    #expect(failed.logged.first?.hasPrefix("ecpay QueryTradeInfo: the answer has HTTP") == true)
  }

  @Test(arguments: ["BNPL_URICH", "BNPL_ZINGALA"])
  func theExampleMarksABNPLOrderPaidOnceTheCallbackAndECPaysAnswerBothSaySo(
    _ paymentType: String
  ) async throws {
    let succeeded = try trade(status: "1", amount: "300", paymentType: paymentType)
    let paid = try await handling([(name: "PaymentType", value: paymentType)], trade: succeeded)
    #expect(paid.answer == "1|OK")
    #expect(paid.marked == ["order0001"])
    let undecided = try await handling(
      [(name: "PaymentType", value: paymentType)],
      trade: trade(status: "0", amount: "300", paymentType: paymentType))
    #expect(undecided.answer == "0|Error")
    #expect(undecided.marked == [])
    // by ECPay's document 37517, RtnCode 2 is an application under way
    let applied = try await handling(
      [(name: "PaymentType", value: paymentType), (name: "RtnCode", value: "2")], trade: succeeded)
    #expect(applied.answer == "1|OK")
    #expect(applied.marked == [])
    #expect(applied.asked == 0)
  }

  /// A server that answers `invoicePaidTrade` about order0001, marked paid or not: a trade of `status`, `amount` and
  /// `paymentType`, `found` what GetIssue answers and `issued` what Issue does.
  private func invoicing(
    status: String? = "1", amount: String? = "300", paymentType: String? = "Credit_CreditCard",
    paid: Bool = false, found: String = #"{"RtnCode":2}"#,
    issued: String = #"{"RtnCode":1,"InvoiceNo":"AB12345678"}"#
  ) async throws -> (result: Result<String?, any Error>, asked: [String]) {
    let trade = try trade(status: status, amount: amount, paymentType: paymentType)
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
        result = .success(
          try await invoicePaidTrade(
            clients: clients, order: Order(tradeNo: "order0001", amount: 300, paid: paid)))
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

  // stage answers an empty PaymentType about an unpaid trade, and nobody has seen the answer about a BNPL trade
  @Test(arguments: ["BNPL_URICH", "BNPL_ZINGALA", "", nil])
  func theExampleHasAPersonConfirmATradeThatStatus1DoesNotSayIsPaidAndNoCallbackDid(
    _ paymentType: String?
  ) async throws {
    let unconfirmed = try await invoicing(paymentType: paymentType)
    #expect(
      throws: InvoicingError.paymentToBeConfirmedInMerchantConsole(
        tradeNo: "order0001", paymentType: paymentType)
    ) {
      try unconfirmed.result.get()
    }
    #expect(unconfirmed.asked == ["QueryTradeInfo"])
    // once a callback has had the order marked paid
    let paid = try await invoicing(paymentType: paymentType, paid: true)
    #expect(try paid.result.get() == "AB12345678")
    #expect(paid.asked == ["QueryTradeInfo", "GetIssue", "Issue"])
    // of a trade that is not approved, or that nobody paid, there is nothing to confirm
    for markedPaid in [false, true] {
      let undecided = try await invoicing(
        status: "0", paymentType: paymentType, paid: markedPaid)
      #expect(try undecided.result.get() == nil)
      #expect(undecided.asked == ["QueryTradeInfo"])
    }
  }

  @Test func theExampleInvoicesATradeOfAnotherMethodByItsStatusThoughItsOrderIsNotMarkedPaid()
    async throws
  {
    for paymentType in ["Credit_CreditCard", "ATM_TAISHIN", "TWQR_OPAY"] {
      let paid = try await invoicing(paymentType: paymentType)
      #expect(try paid.result.get() == "AB12345678", "\(paymentType)")
    }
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

  @Test(arguments: ["1", "3000", "", "300.5", "NT$300", nil])
  func theExampleInvoicesNoTradePaidWithAnotherAmountThanTheOrders(_ amount: String?) async throws {
    let other = try await invoicing(amount: amount, paid: true)
    #expect(other.asked == ["QueryTradeInfo"])
    #expect(
      throws: InvoicingError.tradeHasAnotherAmount(
        tradeNo: "order0001", amount: amount, wanted: 300)
    ) {
      try other.result.get()
    }
  }

  @Test(arguments: [
    #""IIS_Issue_Status":"1","IIS_Invalid_Status":"1""#,
    #""IIS_Issue_Status":"0","IIS_Invalid_Status":"0""#,
    #""IIS_Issue_Status":"0","IIS_Invalid_Status":"1""#,
  ])
  func theExampleGivesNoInvoiceThatWasVoidedOrCancelled(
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

  @Test(arguments: [
    #""IIS_Issue_Status":"1""#, #""IIS_Invalid_Status":"0""#,
    #""IIS_Issue_Status":"1","IIS_Invalid_Status":"2""#,
  ])
  func theExampleGivesAndIssuesNoInvoiceWhereTheLookUpDoesNotSayWhetherTheOneItFoundStands(
    _ statuses: String
  ) async throws {
    let unsaid = try await invoicing(
      found:
        #"{"RtnCode":1,"IIS_Relate_Number":"order0001","IIS_Number":"CD12345678",\#(statuses)}"#)
    #expect(unsaid.asked == ["QueryTradeInfo", "GetIssue"])
    do {
      let given = try unsaid.result.get()
      Issue.record(
        "invoicePaidTrade, whose look-up found an invoice with \(statuses), gave \(given ?? "nil"), where .unexpectedReply of GetIssue was to be thrown"
      )
    } catch {
      guard case EcpayError.unexpectedReply(.getIssue, _, .theOneTheCallWasAbout?) = error else {
        Issue.record(
          "invoicePaidTrade, whose look-up found an invoice with \(statuses), threw \(error), where .unexpectedReply of GetIssue with .theOneTheCallWasAbout was wanted"
        )
        return
      }
    }
  }

  @Test func theExampleGivesNoEmptyInvoiceNumberAndIssuesNoOtherInvoice() async throws {
    let found = try await invoicing(
      found:
        #"{"RtnCode":1,"IIS_Relate_Number":"order0001","IIS_Issue_Status":"1","IIS_Invalid_Status":"0"}"#
    )
    #expect(found.asked == ["QueryTradeInfo", "GetIssue"])
    #expect(
      throws: EcpayError.unexpectedReply(
        call: .getIssue,
        reason: "IIS_Number is missing, where a string with the invoice's number was wanted",
        invoice: .theOneTheCallWasAboutWithNoNumber(invoiceDate: nil, standing: .stands))
    ) {
      try found.result.get()
    }
    let issued = try await invoicing(issued: #"{"RtnCode":1}"#)
    #expect(issued.asked == ["QueryTradeInfo", "GetIssue", "Issue"])
    #expect(
      throws: EcpayError.unexpectedReply(
        call: .issue,
        reason: "InvoiceNo is missing, where a string with the invoice's number was wanted",
        invoice: .theOneTheCallWasAboutWithNoNumber(invoiceDate: nil, standing: nil))
    ) {
      try issued.result.get()
    }
  }
}
