import Ecpay
import Foundation
import Testing

// The code between the two markers is README.md's usage example, compiled against the public API alone and run
// against the local fake with the dead proxy; `theReadmeShowsTheExampleThatIsTested` holds the two texts equal.

// README example begin
/// ECPay's published stage merchant. `urls` is `.stage` or `.production`; `environment` is
/// `ProcessInfo.processInfo.environment`, read in the program's `main`.
func makeClient(urls: EcpayURLs, environment: [String: String]) throws -> EcpayClient {
  try EcpayClient(merchantID: "2000132", urls: urls, environment: environment)
    .withPaymentKeys(EcpayKeys(key: "5294y06JbISpM5x9", iv: "v77hoKGq4kWxNNIS"))
    .withInvoiceKeys(EcpayKeys(key: "ejCk326UnaZWKisg", iv: "q9jcZX8Ib9LM8wYk"))
}

/// The form a browser POSTs to start an All-in-One checkout: its action URL and its hidden fields.
func checkoutForm(
  client: EcpayClient, tradeNo: String, amount: Int, tradeDate: String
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
  return (action: try client.checkoutURL(), fields: fields)
}

/// What a ReturnURL handler answers ECPay: `callback` is the decoded fields of the POST body.
func answerToCallback(client: EcpayClient, callback: [(name: String, value: String)]) -> String {
  client.verifyCheckMacValue(callback) ? "1|OK" : "0|CheckMacValue"
}

/// Asks ECPay whether the trade is paid and, if so, issues its invoice; the invoice number, or nil while unpaid.
func invoicePaidTrade(client: EcpayClient, tradeNo: String) async throws -> String? {
  let trade = try await client.queryTradeInfo(merchantTradeNo: tradeNo, now: Date())
  guard trade.tradeStatus == "1", let amount = Int64(trade.tradeAmt) else { return nil }
  let existing = try await client.getIssue(relateNumber: tradeNo, now: Date())
  if existing.rtnCode == 1 { return existing.iisNumber }
  let issued = try await client.issue(
    IssueInvoiceInput(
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

/// An invoice reply as a program standing in for ECPay makes it with the public API alone.
private func envelope(_ json: String) throws -> String {
  let data = try EcpayKeys(key: "ejCk326UnaZWKisg", iv: "q9jcZX8Ib9LM8wYk").encryptData(json: json)
  return #"{"TransCode":1,"TransMsg":"OK","Data":"\#(data)"}"#
}

@Suite struct ReadmeExampleTests {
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
              (name: "MerchantID", value: "2000132"), (name: "MerchantTradeNo", value: "order0001"),
              (name: "TradeAmt", value: "300"), (name: "TradeStatus", value: "1"),
            ]))
        case "/B2CInvoice/GetIssue":
          return FakeAnswer(body: try envelope(#"{"RtnCode":2,"RtnMsg":"查無資料"}"#))
        case "/B2CInvoice/Issue":
          return FakeAnswer(body: try envelope(#"{"RtnCode":1,"InvoiceNo":"AB12345678"}"#))
        default:
          return FakeAnswer(status: 404)
        }
      } catch {
        return FakeAnswer(status: 500, body: "the fake could not encrypt: \(error)")
      }
    }
    try await withFakeECPay(responding: responder) { fake in
      let client = try makeClient(
        urls: .custom(origin: fake.origin), environment: deadProxyEnvironment)
      let form = try checkoutForm(
        client: client, tradeNo: "order0001", amount: 300, tradeDate: "2026/09/07 12:00:00")
      #expect(form.action == "\(fake.origin)/Cashier/AioCheckOut/V5")
      #expect(form.fields.last?.name == "CheckMacValue")
      // Python's hashlib.sha256 over the preimage ECPay documents, under the stage payment keys.
      #expect(
        form.fields.last?.value
          == "3FF3A1CF9601DD097D9E3C340C2654D88261A811316D89E01CBC34C1C74FB255")
      #expect(answerToCallback(client: client, callback: form.fields) == "1|OK")
      #expect(
        answerToCallback(
          client: client, callback: form.fields + [(name: "TotalAmount", value: "1")])
          == "0|CheckMacValue")
      #expect(try await invoicePaidTrade(client: client, tradeNo: "order0001") == "AB12345678")
      #expect(
        fake.received.map(\.path)
          == ["/Cashier/QueryTradeInfo/V5", "/B2CInvoice/GetIssue", "/B2CInvoice/Issue"])
    }
  }
}
