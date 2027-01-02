# swift-ecpay

Agents write this project entirely, and it is fully optimized for agent vibe coding and debugging.

A Swift client for [ECPay](https://www.ecpay.com.tw) (綠界科技): the All-in-One payment API and the B2C e-invoice
API, for a server written in Swift 6.

## What it covers

Each of the two APIs has a client and keys of its own, whole as they are made: a call without its API's keys, or with the
other's, does not compile, and keys that are empty or cut short are refused as they are read.

All-in-One payment (全方位金流), `EcpayPaymentClient` with `EcpayPaymentKeys`:

- `EcpayPaymentClient.checkoutURL`: the `AioCheckOut/V5` URL a browser POSTs the checkout form to.
- `EcpayPaymentClient.checkMacValue(_:)`: the `CheckMacValue` of the form's fields, SHA-256 or MD5 as their `EncryptType`
  says. ECPay's stage cashier accepts both. It signs the fields as they are. A form with no `MerchantID`, or with another
  merchant's, is refused. So is one with a text of which ECPay makes no trade, or one that `queryTradeInfo` could not read
  the answer about once the buyer had paid: an `&` in a `CustomField1` to `CustomField4`, as it is or escaped (`%26`), an
  escaped `<` (`%3C`) there, and anything but the letters A to Z and a to z, digits and `/` in the `StoreID`.
- `EcpayPaymentClient.verifiedCallback(_:)`: the fields of a payment callback (`ReturnURL`, `OrderResultURL`), once their
  `CheckMacValue` is right, always with SHA-256, and no name comes twice. What it returns is the only thing to read of a
  callback: the body that was given may hold a field that is not signed. ECPay signs the fields joined with `&` and `=`,
  escapes neither, and ignores letter case, so that one signed callback can be cut into other fields with the same
  signature, and so can a checkout form of your own, which has the same keys' signature and which the buyer can read. A
  callback that shows a sign of such a cut is refused: one with `&` or `=` in a name, with a name of ECPay's in other
  letter case, with a value that holds `&`, a name of ECPay's and `=`, as `&TradeAmt=`, with any `&` in a field of ECPay's
  but `CustomField1` to `CustomField4` and `RtnMsg`, or with a `TotalAmount`, which every checkout form has and no callback.
  No form that this version signed has such a text in a `CustomField`, as its `checkMacValue(_:)` signs none with an `&`
  there; a form that an earlier version signed may have one, and its callback is then refused where the text shows such a
  sign. A cut that shows none can still do two things. It can hide or make up a field whose name is not among those of a
  payment's callback and of the callbacks of its payment information. The fields that `NeedExtraPaidInfo` adds, by ECPay's
  document 5675, are such fields, and they do tell of the payment: a `CustomField4` of `x&eci=5&gwsr=123` hides the `eci` and
  the `gwsr` of a card's payment, and one that a shop's form had may be cut into the two. So rely on none of them, there or
  missing. Of the names of those callbacks it hides none, and can make up a few: an `ExpireDate` or a missing `CustomField`
  out of the text of a `CustomField`, which say nothing of whether, for what or how much was paid, and a missing
  `SimulatePaid` or `StoreID` out of that of `RtnMsg`, which ECPay alone writes. A callback that passes is still no proof of
  a payment: the example below asks ECPay about the trade before it marks the order paid.
- `EcpayPaymentClient.queryTradeInfo(merchantTradeNo:now:)`: `QueryTradeInfo/V5`. A trade number with an `&` or an `=` in
  it is refused before anything is sent, as what it signs could be cut into a callback. The reply's `CheckMacValue` is
  verified, an answer that has none is an error that quotes it, as a page of a proxy's or of ECPay's own maintenance, and a
  reply that names another trade, or none, is refused; every other field of it is returned in `fields`, and most have a
  property of their own too: `ItemName` is one that `fields` alone has. Compare neither an `ItemName` nor a `CustomField`
  with what the checkout form sent: ECPay answers an `ItemName` with a space for each `&` and `=`, and a `CustomField` with
  a space for its `+` and an `A` for its `%41`.

B2C e-invoice (B2C 電子發票, revision 3.0.0), `EcpayInvoiceClient` with `EcpayInvoiceKeys`, each request and reply AES-CBC
encrypted as ECPay specifies:

- `EcpayInvoiceClient.issueInvoice(_:now:)`: `Issue` (開立發票). Who gets the invoice, and whether it is printed, donated or
  kept in a carrier (載具), is one `EcpayInvoiceRecipient`, and how it is taxed is one `EcpayInvoiceTax`. Each case of the
  two is a combination that ECPay's document takes. Nothing in a case of the tax is free text: the kind of a special tax
  (`EcpaySpecialTaxKind`), and the reason (`EcpayZeroTaxRateReason`) and the customs clearance (`EcpayCustomsClearance`)
  of a zero rate, are each one of ECPay's list, and a case takes a `taxAmount` only where ECPay's document leaves it
  open: a special tax invoice (特種稅額發票, `InvType` 08) is always sent with the `TaxAmount` 0 that the document wants of
  each. An empty text that a recipient needs is refused before anything is sent. The form of a text, as the eight digits
  of a tax ID, is ECPay's to judge. The `.other(_:)` of each sends ECPay's own members as they are given, for a
  combination that no case has. Whether prices include the tax (`vat`) and an item's `ItemTaxType` are each a type with
  ECPay's documented values named. What ECPay requires of every invoice has no default, with one exception: it requires
  a `customerEmail` or a `customerPhone`, either of the two, so both default to empty, and ECPay refuses an invoice with
  neither.
- `EcpayInvoiceClient.voidInvoice(_:reason:now:)`: `Invalid` (作廢發票). It takes the invoice as an
  `EcpayInvoiceNumberAndDay`, which is the `numberAndDay` of what `issueInvoice` and `lookUpInvoice` give. A program that has
  stored the two texts makes one of them with `EcpayInvoiceNumberAndDay(number:issuedAt:)`, which cuts the time off and is nil
  where there is no number or no day. An empty reason is refused before anything is sent, and a reply that names another
  invoice than the one to be voided is refused too.
- `EcpayInvoiceClient.lookUpInvoice(_:now:)`: `GetIssue` (查詢發票), by `RelateNumber` or by the invoice's number and day, as
  `voidInvoice` takes them.
  It returns `.invoice` with the invoice, or `.noInvoice` with ECPay's message where ECPay says that there is none; every
  other answer is an error, and so is a reply with another invoice than the one asked for. The invoice's `standing` says
  whether it stands, was voided (作廢) or was cancelled (註銷); a reply with an invoice that does not say it, or that does not
  give the invoice's number, is an error.

Each client takes a `platformID`: the platform (特約合作平台商) a merchant's requests are made through, or nil.

For a program that stands in for ECPay in its own tests, the keys sign and encrypt as ECPay does:
`EcpayPaymentKeys.checkMacValue(_:encryptType:)`, and `EcpayInvoiceKeys.encryptData(json:)` and `decryptData(_:)`. Every
failure of `decryptData` is an `EcpayUnreadableData` with one text, so that a sender who is told it learns nothing by it;
which step failed is in its `stepForServerLog`, for the server's own log alone. The time it takes still differs by that
step, so an endpoint that strangers can reach makes sure who the sender is before it decrypts anything.

Nothing else of ECPay's APIs is here: no builder or HTML for the checkout form, no `QueryPaymentInfo`, no
credit-card actions (`DoAction`), no periodic payments, no reconciliation downloads, none of the other B2C invoice
calls (allowances, delayed issue, void with reissue, the lookups), no B2B invoices, no logistics, no ECPG. The
package parses no HTTP request: the caller renders the checkout form and decodes the callback's form body. Its
HTTP client is its own, not one the caller passes in.

## Adding it

```swift
dependencies: [
  .package(url: "https://github.com/at-least/swift-ecpay.git", .upToNextMinor(from: "0.6.0"))
],
targets: [
  .target(name: "Shop", dependencies: [.product(name: "Ecpay", package: "swift-ecpay")])
]
```

It needs Swift 6.4 and macOS 15 or Linux. While its version is 0.x, a new minor version may change what your code calls:
`.upToNextMinor` takes only the patches of the one you name.

## Using it

```swift
import Ecpay
import Foundation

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
```

### When something fails

Each function of the package throws one type of error, so that the compiler knows it in a `catch`:

- `EcpayInputError`: what the program gave to something that is no call cannot be used. The keys and the clients throw it as
  they are made, and so do `EcpayPaymentClient.checkMacValue(_:)` and `EcpayInvoiceKeys.encryptData(json:)`. It has a text
  that says what is wrong and how to mend it, for a person, and nothing else to tell one from another by.
- `EcpayCallbackError`: `verifiedCallback(_:)` refuses the callback. `.repeatsField` is a name that comes twice, `.notSigned`
  a `CheckMacValue` that is missing or is not the one of the fields, and `.fieldAmbiguous` a sign that the fields were cut
  anew. Record nothing by any of them.
- `EcpayUnreadableData`: `decryptData(_:)` cannot read the `Data`.
- `EcpayError`: a call to ECPay failed: `queryTradeInfo`, `issueInvoice`, `voidInvoice` or `lookUpInvoice`.

A program tells one `EcpayError` or `EcpayCallbackError` from another by its case, never by its text, which changes. The
`call` of an `EcpayError` is the call that threw it, an `EcpayCall`. Its `requestOutcome` says what is known of the request:

- `.notSent`: ECPay got nothing. What the error names is mended, and the call is made again.
- `.refused`: ECPay said no, and its code and message say why. A RelateNumber that ECPay has already taken is refused too,
  though its invoice may stand: look it up with `lookUpInvoice(.relateNumber(_:))` before you tell a buyer that there is
  none. A `lookUpInvoice` that is refused does not say that there is no invoice either, whatever ECPay's message: only
  `.noInvoice` does, which is returned and never thrown. Issue and void nothing by a refusal.
- `.unknown`: no answer came, or one that cannot be read whole or does not say what ECPay did; an answer with status 500
  is one of these, but for the two named below. After `issueInvoice` and `voidInvoice` ECPay may have issued or voided the
  invoice: look it up with `lookUpInvoice` before you send again. `queryTradeInfo` and `lookUpInvoice` change nothing at
  ECPay, and can be made again. A look-up that failed does not say that there is no invoice: issue and void nothing by
  what its error leaves unsaid.

`EcpayError.unexpectedReply` is an answer that cannot be read whole, or one with an invoice that does not give its number or
does not say whether it stands. Its `invoice` says by a value what the answer tells of an invoice:

- `.theOneTheCallWasAbout`, with an `EcpayPartlyReadInvoice`: ECPay said that the call was done, and what could not be read is
  another part of its answer. After `issueInvoice` it is the invoice that ECPay says it issued, and after `lookUpInvoice` the
  one that was asked about, which may be voided or cancelled. The value has the `invoiceNo`, and what else the answer gave,
  each nil where it did not: `invoiceDate`; `numberAndDay`, as `voidInvoice` and a look-up by number take it; and, after
  `lookUpInvoice`, `standing`: whether the invoice stands, was voided or was cancelled. A nil `standing` says that the answer
  did not say it, and never that there is no invoice: a program then does not rely on the invoice and issues no other. It
  looks it up again, and where that fails the same way, somebody looks in ECPay's merchant console.
- `.theOneTheCallWasAboutWithNoNumber`: ECPay said that it found or issued the invoice, and the answer has no number or one
  that could not be read. It has the same `invoiceDate` and `standing`. There is an invoice, after `issueInvoice` of the
  `RelateNumber` that you gave, so issue no other: look it up, and where that fails the same way, look in ECPay's merchant
  console.
- `.notKnownToBeTheOneTheCallWasAbout`: ECPay's code could not be read, or what the look-up named the invoice by could not
  be read. Take no number from it. After `issueInvoice` or `voidInvoice`, look the invoice up; a look-up may be made again,
  and where it fails the same way, look in ECPay's merchant console.

A nil `invoice` says that the answer named no number and that what it says of an invoice could not be read. It does not say
that ECPay found or issued none.

`requestOutcome` is `.unknown` for each of them.

An error's `description` names ECPay's call, where it is a call's, what was found, what was wanted and the fix. It never
holds a key, and text ECPay answered with has its control characters escaped and is cut at 512 characters, so one error
stays one bounded log line.

ECPay refuses some invoice requests by a `TransCode`, with status 500: 104 for a `Timestamp` more than ten minutes off, and
110 for `Data` it does not take. Of 110 ECPay's message says what to mend: a member of the `Data`, where it names one, as
stage did for an `InvoiceDate` of `20261225`; and where it names none, ECPay could not decrypt the `Data`, and the keys
or the merchant are wrong. Both codes are `EcpayError.transCode`, `.refused`, as they would be with status 200. An
answer with status 200 and any other `TransCode` but 1 is `EcpayError.transCode` too, and `.unknown`, as nothing says
whether ECPay did what was asked. Every other answer with a status that is not 2xx is `EcpayError.httpStatus`, and
`.unknown`: its `body` is `.text` with what the answer said, or `.unread` where that broke off or is over 1 MiB.

## Hosts

| | Payment | Invoice |
| --- | --- | --- |
| `EcpayURLs.stage` | `https://payment-stage.ecpay.com.tw/Cashier/` | `https://einvoice-stage.ecpay.com.tw/B2CInvoice/` |
| `EcpayURLs.production` | `https://payment.ecpay.com.tw/Cashier/` | `https://einvoice.ecpay.com.tw/B2CInvoice/` |

A client is made with the one URL of its own API, as `EcpayURLs.stage.payment`. `EcpayURLs.custom(origin:)` has the two of a
server of your own that stands in for ECPay. A client sends only to `https://`, or to `http://` on a loopback host, and
refuses a URL with an `@`, a query or a fragment, or with a port outside 1 to 65535.

A stand-in that refuses the connection, as one that is not running, is told by how the origin names its host. At a name, as
`http://localhost:8080`, that is `EcpayError.notSent`, as it is for ECPay's own hosts, which are names. At an address in
numbers, as `http://127.0.0.1:8080`, it is `EcpayError.noAnswer`, whose `requestOutcome` is `.unknown`: the system may give
the same error there for a connection that stood and then broke. So a test of what your program does where ECPay got nothing
gives the stand-in as `localhost`. A connection that is made and then cut is `.noAnswer` at both, as the request may have
gone out.

The package never reads the process's environment: the client is given it. Requests go through the proxy that
`HTTPS_PROXY` names there, or `ALL_PROXY` where `HTTPS_PROXY` is not set, unless `NO_PROXY` names the host; a proxy set in
macOS's own network settings is not used. Only an `http://host:port` proxy without credentials is supported. Where the one of
the two variables that is read cannot be used, as an `ALL_PROXY` of `socks5://`, a client whose host it covers is not made,
and a program that makes its clients as it starts does not start: the `EcpayInputError` names the variable and says what is
wrong with it, and nothing is sent directly in its stead. Set `HTTPS_PROXY` to an `http://` proxy then, or name ECPay's hosts
in `NO_PROXY`. Each request has 30 seconds, an answer is read up to 1 MiB, and a redirect is an error.

## Test credentials

The merchant IDs, HashKeys and HashIVs in this repository (`2000132`, `3002607` and their keys) are the test
merchants ECPay publishes for its stage environment. They are not secrets and work only against the stage hosts. The
other keys in the tests are ECPay's published encryption sample, or made up for a test.

The unit tests never contact ECPay: their requests go to a server the test starts on `127.0.0.1`.

The stage tests (`Tests/EcpayStageTests`) do call ECPay, and only its stage hosts, as those published merchants:
they issue, read back and void an invoice, have ECPay refuse what it should, query an unknown trade and new, unpaid
ones and check the signature of ECPay's replies, and POST a signed checkout form to see ECPay's payment page, and the
same form with one character of its `CheckMacValue` changed to see ECPay refuse it. They also POST forms with texts that
`checkMacValue(_:)` refuses, to see that ECPay makes no trade of them or answers about it unreadably. A run voids each
invoice it issued; an error names one it could not void by its number, or by its RelateNumber where no answer told the
number.

## Development

```sh
swift build --build-tests
swift test --filter '^EcpayTests\.'
```

The first builds the package and its tests, with warnings as errors. The second runs the unit tests, on Linux and on a Mac,
and sends nothing to ECPay. Keep its filter: a `swift test` without one runs the stage tests too.

The project's own gate is [OneGate](https://github.com/at-least/one-gate)'s, which holds the files to its standard, builds and
runs the unit tests. Two of its steps, which `one-gate.json` names, then send to ECPay's stage, each where a file that is
listed for it has changed:

- `stage`, on Linux, runs all of the stage tests: they issue and void invoices, make trades that nobody pays and ask about
  them, as said above.
- `stage-certificate`, on a Mac, asks about an unknown trade as each of the two published merchants. It issues nothing, and
  shows that macOS trusts the certificate of ECPay's host.

Those two are for the project's own runs, as everyone who tests with ECPay shares its stage merchants and their invoice
numbers. A change of yours needs the two commands above alone, and not `one-gate test`, which would run one of those steps.
Where ECPay's stage hosts cannot be reached the gate fails, and each test that met it says so.

## License

MIT, see [LICENSE](LICENSE). Most of the CheckMacValue and AES test vectors come from
[ecpay-rs](https://github.com/at-least/ecpay-rs) (MIT), which took them from ECPay's documentation and official
SDKs.
