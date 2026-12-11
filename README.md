# swift-ecpay

Agents write this project entirely, and it is fully optimized for agent vibe coding, debugging, and RSI.

A Swift client for [ECPay](https://www.ecpay.com.tw) (綠界科技): the All-in-One payment API and the B2C e-invoice
API, for a server written in Swift 6.

## What it covers

All-in-One payment (全方位金流):

- `EcpayClient.checkoutURL()`: the `AioCheckOut/V5` URL a browser POSTs the checkout form to.
- `EcpayClient.checkMacValue(_:)`: the `CheckMacValue` of the form's fields, SHA-256 or MD5 as their `EncryptType`
  says.
- `EcpayClient.verifyCheckMacValue(_:)`: whether a payment callback (`ReturnURL`, `OrderResultURL`) is signed by
  ECPay.
- `EcpayClient.queryTradeInfo(merchantTradeNo:now:)`: `QueryTradeInfo/V5`, with the reply's `CheckMacValue`
  verified.

B2C e-invoice (B2C 電子發票, revision 3.0.0), each request and reply AES-128-CBC encrypted as ECPay specifies:

- `EcpayClient.issue(_:now:)`: `Issue` (開立發票).
- `EcpayClient.invalid(_:now:)`: `Invalid` (作廢發票).
- `EcpayClient.getIssue(relateNumber:now:)`: `GetIssue` (查詢發票) by `RelateNumber`.

For a program that stands in for ECPay in its own tests, `EcpayKeys` signs and encrypts as ECPay does:
`checkMacValue(_:encryptType:)`, `encryptData(json:)` and `decryptData(_:)`.

Nothing else of ECPay's APIs is here: no logistics, no credit-card actions (`DoAction`), no periodic payments, no
invoice allowances, no B2B invoices. The package builds no HTML and parses no HTTP request: the caller renders the
checkout form and decodes the callback's form body.

## Adding it

```swift
dependencies: [
  .package(url: "https://github.com/newlix/swift-ecpay.git", from: "0.1.0")
],
targets: [
  .target(name: "Shop", dependencies: [.product(name: "Ecpay", package: "swift-ecpay")])
]
```

It needs Swift 6.4 and macOS 15 or Linux.

## Using it

```swift
import Ecpay
import Foundation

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
```

Every failure is an `EcpayError`. Its `description` never holds a key, and text ECPay answered with has its
control characters escaped and is cut at 512 characters, so one error stays one bounded log line.

## Hosts

| | Payment | Invoice |
| --- | --- | --- |
| `EcpayURLs.stage` | `https://payment-stage.ecpay.com.tw/Cashier/` | `https://einvoice-stage.ecpay.com.tw/B2CInvoice/` |
| `EcpayURLs.production` | `https://payment.ecpay.com.tw/Cashier/` | `https://einvoice.ecpay.com.tw/B2CInvoice/` |

`EcpayURLs.custom(origin:)` points a client at a server of your own that stands in for ECPay. A client sends only
to `https://`, or to `http://` on a loopback host.

The package never reads the process's environment: the client is given it. Requests go through the proxy that
`HTTPS_PROXY` names there, unless `NO_PROXY` names the host. Only an `http://host:port` proxy without credentials is
supported; an `HTTPS_PROXY` that is set and cannot be used fails the request instead of sending it directly. Each
request has 30 seconds, an answer is read up to 1 MiB, and a redirect is an error.

## Test credentials

The merchant IDs, HashKeys and HashIVs in this repository (`2000132`, `3002607` and their keys) are the test
merchants ECPay publishes for its stage environment. They are not secrets and work only against the stage hosts.

The tests never contact ECPay: requests go to a server the test starts on `127.0.0.1`.

## Development

```sh
scripts/gate.sh
```

runs the format check, the build with warnings as errors, and the tests.

## License

MIT, see [LICENSE](LICENSE). The CheckMacValue and AES test vectors come from
[ecpay-rs](https://github.com/at-least/ecpay-rs) (MIT), which took them from ECPay's documentation and official SDKs.
