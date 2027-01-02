import Foundation
import Testing

@testable import Ecpay

@Suite struct ClientTests {
  @Test func eachClientNeedsAMerchantIDAndTakesNoEmptyPlatformID() {
    let noMerchant = EcpayInputError(
      "the MerchantID is empty: give the merchant's own, as 2000132")
    let url = "http://127.0.0.1:1"
    #expect(throws: noMerchant) { try paymentClient(url, merchantID: "") }
    #expect(throws: noMerchant) { try invoiceClient(url, merchantID: "") }
    let noPlatform = EcpayInputError(
      "the PlatformID is empty: give nil for a merchant that calls for itself, or the platform's own"
    )
    #expect(throws: noPlatform) { try paymentClient(url, platformID: "") }
    #expect(throws: noPlatform) { try invoiceClient(url, platformID: "") }
  }

  @Test func theStageAndProductionURLsAreECPays() {
    #expect(EcpayURLs.stage.payment == "https://payment-stage.ecpay.com.tw/Cashier/")
    #expect(EcpayURLs.stage.invoice == "https://einvoice-stage.ecpay.com.tw/B2CInvoice/")
    #expect(EcpayURLs.production.payment == "https://payment.ecpay.com.tw/Cashier/")
    #expect(EcpayURLs.production.invoice == "https://einvoice.ecpay.com.tw/B2CInvoice/")
    for origin in ["http://127.0.0.1:9527", "http://127.0.0.1:9527/"] {
      #expect(
        EcpayURLs.custom(origin: origin)
          == EcpayURLs(
            payment: "http://127.0.0.1:9527/Cashier/", invoice: "http://127.0.0.1:9527/B2CInvoice/")
      )
    }
  }

  @Test func theCheckoutURLIsAioCheckOutUnderThePaymentBase() throws {
    for base in ["https://payment.ecpay.com.tw/Cashier/", "https://payment.ecpay.com.tw/Cashier"] {
      #expect(
        try paymentClient(base).checkoutURL
          == "https://payment.ecpay.com.tw/Cashier/AioCheckOut/V5")
    }
    // One rule joins every endpoint: whatever the base, the form and the calls share a root.
    for base in ["https://x.example/Cashier//", "https://x.example", "https://x.example/"] {
      let checkout = try paymentClient(base).checkoutURL
      let query = try paymentClient(base).sender.url(of: "QueryTradeInfo/V5").absoluteString
      #expect(checkout.hasSuffix("/AioCheckOut/V5"))
      #expect(
        checkout.dropLast("AioCheckOut/V5".count) == query.dropLast("QueryTradeInfo/V5".count))
    }
    #expect(
      try paymentClient("https://x.example/Cashier//").checkoutURL
        == "https://x.example/Cashier//AioCheckOut/V5")
    #expect(
      try paymentClient(EcpayURLs.stage.payment).checkoutURL
        == "https://payment-stage.ecpay.com.tw/Cashier/AioCheckOut/V5")
  }

  @Test func keysAreCheckedForTheLengthsAESTakesInBytes() throws {
    for key in ["16-byte-key-1234", "24-byte-key-111111111111", "32-byte-key-11111111111111111111"]
    {
      _ = try EcpayPaymentKeys(key: key, iv: samplePaymentIV)
      _ = try EcpayInvoiceKeys(key: key, iv: samplePaymentIV)
    }
    let fix = ": copy it whole from ECPay's merchant console (廠商後台)"
    // each {family} is the word payment, or invoice
    let refused: [(key: String, iv: String, faults: String)] = [
      ("", samplePaymentIV, "the {family} HashKey is empty"),
      (samplePaymentKey, "", "the {family} HashIV is empty"),
      ("", "", "the {family} HashKey is empty, and the {family} HashIV is empty"),
      (
        "15-byte-key-123", samplePaymentIV,
        "the {family} HashKey is 15 bytes long and is to be 16, 24 or 32"
      ),
      (
        "17-byte-key-12345", samplePaymentIV,
        "the {family} HashKey is 17 bytes long and is to be 16, 24 or 32"
      ),
      // Five characters, fifteen bytes.
      ("測試測試測", samplePaymentIV, "the {family} HashKey is 15 bytes long and is to be 16, 24 or 32"),
      (samplePaymentKey, "15-byte-iv-1234", "the {family} HashIV is 15 bytes long and is to be 16"),
      (
        samplePaymentKey, "17-byte-iv-123456",
        "the {family} HashIV is 17 bytes long and is to be 16"
      ),
      (
        "short", "17-byte-iv-123456",
        "the {family} HashKey is 5 bytes long and is to be 16, 24 or 32, and the {family} HashIV is 17 bytes long and is to be 16"
      ),
    ]
    for (key, iv, faults) in refused {
      func want(_ family: String) -> EcpayInputError {
        EcpayInputError(faults.replacingOccurrences(of: "{family}", with: family) + fix)
      }
      #expect(throws: want("payment")) { try EcpayPaymentKeys(key: key, iv: iv) }
      #expect(throws: want("invoice")) { try EcpayInvoiceKeys(key: key, iv: iv) }
    }
  }

  @Test func aSignedRequestGoesOnlyToHTTPSOrToALoopbackHost() throws {
    for accepted in [
      "https://payment.ecpay.com.tw/Cashier/", "HTTPS://payment.ecpay.com.tw/",
      "http://127.0.0.1:9527/Cashier/", "http://localhost/Cashier/", "http://LOCALHOST:80/x",
      "http://[::1]:8080/Action", "http://[::1]/Action",
    ] {
      _ = try ensureEcpayHTTPS(accepted)
      _ = try paymentClient(accepted)
      _ = try invoiceClient(accepted)
    }
    for refused in [
      "http://payment-stage.ecpay.com.tw/Cashier/", "http://payment.ecpay.com.tw/Cashier/",
      "http://127.0.0.1.evil.com/", "http://192.168.1.10/", "ftp://payment.ecpay.com.tw/",
      "ftp://x/", "payment.ecpay.com.tw", "http", "https", "HTTP", "HTTPS",
      "http://127.0.0.1%40evil.com/", "http://[localhost]/", "http:///x", "http://:80/",
      "http://payment.ecpay.com.tw:99999/",
    ] {
      #expect(refusals(of: refused) == Array(repeating: notHTTPS(#""\#(refused)""#), count: 3))
    }
    // a scalar that joins the character before it is quoted by its number
    for (refused, quoted) in [
      ("http://localhost\u{FE0F}/", #""http://localhost\u{fe0f}/""#),
      ("http://127.0.0.1\u{301}/", #""http://127.0.0.1\u{301}/""#),
    ] {
      #expect(refusals(of: refused) == Array(repeating: notHTTPS(quoted), count: 3))
    }
  }

  private func notHTTPS(_ quoted: String) -> EcpayInputError {
    EcpayInputError(
      "the base URL \(quoted) is not https, and nothing signed is sent to it: write it as https://host/path; http:// is for a loopback host alone (127.0.0.1, localhost, ::1)"
    )
  }

  /// What the rule itself and each of the two clients throw for the base URL `url`, nil where one takes it.
  private func refusals(of url: String) -> [EcpayInputError?] {
    func refusal(_ make: () throws(EcpayInputError) -> Void) -> EcpayInputError? {
      do {
        try make()
        return nil
      } catch {
        return error
      }
    }
    return [
      refusal { () throws(EcpayInputError) in _ = try ensureEcpayHTTPS(url) },
      refusal { () throws(EcpayInputError) in _ = try paymentClient(url) },
      refusal { () throws(EcpayInputError) in _ = try invoiceClient(url) },
    ]
  }

  @Test func aURLWithAnAtSignAnywhereIsRefusedByAnErrorThatDoesNotRepeatIt() {
    let atSign = EcpayInputError(
      "the base URL has an @ in it, and is not repeated here as what stands before that may be a password: write it as https://host/path"
    )
    for refused in [
      "https://user@payment.ecpay.com.tw/Cashier/", "https://user:hunter2@payment.ecpay.com.tw/",
      "https://:hunter2@payment.ecpay.com.tw/", "https://@payment.ecpay.com.tw/",
      "https://user:hunter2@payment.ecpay.com.tw/?x=1", "ftp://user:hunter2@x/",
      "http://user@127.0.0.1/", "http://127.0.0.1:80@evil.com/x", "http://localhost:443@evil.com/x",
      "http://[::1]:80@evil.com/", "http://localhost@evil.com:80/", "http://127.0.0.1\\@evil.com/",
      // an `@` with a combining scalar after it is one Character that is not "@"
      "http://localhost:80@\u{FE0F}evil.com/", "http://127.0.0.1@\u{301}evil.com/",
      "https://user:hunter2@\u{301}payment.ecpay.com.tw/",
      // with a slash, a ? or a # in the password the host is read as `user`, and without a scheme there is none
      "https://user:12/ss@payment.ecpay.com.tw/", "https://user:12?ss@payment.ecpay.com.tw/",
      "https://user:12#ss@payment.ecpay.com.tw/", "http://localhost:12/ss@payment.ecpay.com.tw/",
      "http://user:hunter2/x@127.0.0.1/", "user:hunter2@payment.ecpay.com.tw/",
      "https://payment.ecpay.com.tw/Cashier/@", "https://payment.ecpay.com.tw/?x=a@b",
    ] {
      #expect(refusals(of: refused) == [atSign, atSign, atSign], "\(refused)")
    }
  }

  @Test func aURLWithAQueryOrAFragmentIsRefusedByAnErrorThatDoesNotRepeatThem() {
    for after in ["?", "?token=hunter2", "#", "#part", "?a=1#b", "\u{301}?x"] {
      for base in ["https://payment.ecpay.com.tw/Cashier/", "http://127.0.0.1:9527/Cashier/"] {
        let errors = refusals(of: base + after)
        #expect(Set(errors.map { $0?.description }).count == 1)
        let text = errors.first??.description ?? ""
        #expect(text.hasPrefix(#"ecpay: the base URL "\#(base)"#), "\(text)")
        #expect(text.hasSuffix("has a query or a fragment after it: write it as https://host/path"))
        #expect(!text.contains("hunter2"))
      }
    }
  }

  // Joined to an action, a base without a host makes the action the host: https://QueryTradeInfo/V5.
  @Test func aURLThatNamesNoHostIsRefusedWhenTheClientIsMade() throws {
    let custom = EcpayURLs.custom(origin: "https://")
    for hostless in [
      "https://", "https:///Cashier/", "https:///x", "https://:443/Cashier/", "HTTPS://",
      custom.payment, custom.invoice,
    ] {
      let want = EcpayInputError(
        "the base URL \"\(hostless)\" names no host: write it as https://host/path"
      )
      #expect(throws: want, "\(hostless)") {
        try paymentClient(hostless)
      }
      #expect(throws: want, "\(hostless)") {
        try invoiceClient(hostless)
      }
    }
  }

  // swift-nio ends the program for such a port at an address in numbers and dials another one at a name, so nothing is sent
  // here: what is asked is the refusal alone.
  @Test func aURLWithAPortOutside1To65535IsRefusedWhenTheClientIsMade() {
    let custom = EcpayURLs.custom(origin: "http://127.0.0.1:99999")
    for refused in [
      "http://127.0.0.1:99999/", "http://localhost:99999/", "http://[::1]:99999/",
      "https://payment.example:99999/", "https://127.0.0.1:99999/", "https://[::1]:99999/",
      "http://127.0.0.1:0/", "https://payment.example:0/", "https://payment.example:00/",
      "http://localhost:65536/", "https://payment.example:65536", custom.payment, custom.invoice,
      // the greatest Int, and what is longer, which `URL.port` gives as nil: the scheme's own port would be dialed
      "https://payment.example:9223372036854775807/",
      "https://payment.example:9223372036854775808/",
      "https://payment.example:18446744073709551617/", "http://127.0.0.1:99999999999999999999/",
      "http://localhost:99999999999999999999/", "http://[::1]:99999999999999999999/",
    ] {
      let want = EcpayInputError(
        "the base URL \"\(refused)\" has a port outside 1 to 65535: write one of those, as https://host:8443/path, or none, as https://host/path, for the scheme's own (443 of https://, 80 of http://)"
      )
      #expect(refusals(of: refused) == [want, want, want], "\(refused)")
    }
  }

  // `port` is what the request is dialed at, and nil is the scheme's own.
  @Test func aPortFrom1To65535IsTakenAsItIsWrittenAndNoneIsTheSchemesOwn() throws {
    let taken: [(url: String, port: Int?)] = [
      ("https://payment.example:1/", 1), ("https://payment.example:65535/", 65535),
      ("http://127.0.0.1:1/", 1), ("http://localhost:65535/", 65535),
      ("http://[::1]:65535/", 65535),
      ("https://payment.example:00000000000000000000008443/", 8443),
      ("https://payment.example/", nil), ("http://localhost/", nil), ("https://[::1]/", nil),
      // a colon with no port after it names none (RFC 3986, 3.2.3)
      ("https://payment.example:/", nil), ("https://payment.example:", nil),
      ("http://127.0.0.1:/", nil), ("http://[::1]:/", nil),
      // digits after a colon in the path are no port
      ("https://payment.example/x:99999/", nil),
    ]
    for (url, port) in taken {
      #expect(refusals(of: url) == [nil, nil, nil], "\(url)")
      #expect(try ensureEcpayHTTPS(url).port == port, "\(url)")
    }
  }

  @Test func aBaseURLThatCannotBeParsedIsSaidToBeNoURL() {
    for refused in [
      "https://payment.example:notaport/", "https://payment.example:80:80/", "https://[::1/",
      "https://[::1]evil.com/", "https://pay ment.example/", "",
      "http://localhost:8a/", "http://127.0.0.1:80:80/", "http://[::1", "http://::1/",
      "http://[::1]evil.com/", "http://[::1].evil.com/", "http://[::1]:80evil.com/",
      // a port with a sign
      "https://payment.example:-1/", "https://payment.example:+443/", "http://127.0.0.1:-1/",
      "http://localhost:+80/",
    ] {
      let want = EcpayInputError(
        "the base URL \"\(refused)\" is no URL: write it as https://host/path or https://host:port/path, with the port in digits alone and an IPv6 address in brackets, as https://[::1]:8443/path"
      )
      #expect(refusals(of: refused) == [want, want, want], "\(refused)")
    }
  }

  @Test func printingAClientOrItsKeysShowsNoKey() throws {
    let paymentKeys = try samplePaymentKeys()
    let invoiceKeys = try stageInvoiceKeys()
    let payment = try paymentClient(
      EcpayURLs.production.payment, merchantID: sampleMerchantID, keys: paymentKeys)
    let invoice = try invoiceClient(EcpayURLs.production.invoice, platformID: "3002607")
    var printed = ""
    for value in [payment, invoice, paymentKeys, invoiceKeys] as [any CustomStringConvertible] {
      dump(value, to: &printed)
      printed += "\(value) \(String(reflecting: value))"
    }
    for secret in [samplePaymentKey, samplePaymentIV, stageInvoiceKey, stageInvoiceIV] {
      #expect(!printed.contains(secret))
    }
    #expect(
      payment.description
        == "EcpayPaymentClient(merchantID: 3002607, platformID: nil, url: https://payment.ecpay.com.tw/Cashier/, keys: EcpayPaymentKeys(key: ***, iv: ***))"
    )
    #expect(
      invoice.description
        == "EcpayInvoiceClient(merchantID: 2000132, platformID: 3002607, url: https://einvoice.ecpay.com.tw/B2CInvoice/, keys: EcpayInvoiceKeys(key: ***, iv: ***))"
    )
    #expect(paymentKeys.description == "EcpayPaymentKeys(key: ***, iv: ***)")
    #expect(invoiceKeys.description == "EcpayInvoiceKeys(key: ***, iv: ***)")
  }

  @Test func anErrorsTextIsCutAt512CharactersAndCannotStartALogLine() {
    let renderings: [(name: String, render: (String) -> String)] = [
      ("api", { EcpayError.api(call: .issue, code: 2, message: $0).description }),
      (
        "httpStatus",
        { EcpayError.httpStatus(call: .issue, status: 500, body: .text($0)).description }
      ),
      ("transCode", { EcpayError.transCode(call: .issue, code: 910, message: $0).description }),
      ("notAnEnvelope", { EcpayError.notAnEnvelope(call: .issue, body: $0).description }),
      ("notATradeInfoReply", { EcpayError.notATradeInfoReply(body: $0).description }),
      (
        "replyForAnotherTrade",
        { EcpayError.replyForAnotherTrade(asked: "a", answered: $0).description }
      ),
      (
        "invoiceNo",
        {
          EcpayError.unexpectedReply(
            call: .getIssue, reason: "r",
            invoice: .theOneTheCallWasAbout(
              EcpayPartlyReadInvoice(invoiceNo: $0, invoiceDate: "d", standing: .stands))
          ).description
        }
      ),
      (
        "invoiceDate",
        {
          EcpayError.unexpectedReply(
            call: .getIssue, reason: "r",
            invoice: .theOneTheCallWasAbout(
              EcpayPartlyReadInvoice(invoiceNo: "n", invoiceDate: $0, standing: .stands))
          ).description
        }
      ),
      (
        "invoiceDate, with no number",
        {
          EcpayError.unexpectedReply(
            call: .getIssue, reason: "r",
            invoice: .theOneTheCallWasAboutWithNoNumber(invoiceDate: $0, standing: .stands)
          ).description
        }
      ),
      ("repeatsField", { EcpayCallbackError.repeatsField(name: $0).description }),
      (
        "fieldAmbiguous",
        { EcpayCallbackError.fieldAmbiguous(name: $0, reason: "r").description }
      ),
    ]
    for (name, render) in renderings {
      #expect(render("boom").contains(#" "boom""#), "\(name)")
      #expect(
        render("a\nb\r\0c\u{0085}\t\u{7}d").contains(#""a\nb\r\0c\u{85}\t\u{7}d""#), "\(name)")
      #expect(render(#"{"a":"b\c"}"#).contains(#""{\"a\":\"b\\c\"}""#), "\(name)")
      let long = render(String(repeating: "中", count: 100_000))
      let cut = String(repeating: "中", count: 512)
      #expect(long.contains("\"\(cut)\"… (300000 bytes total)"), "\(name)")
      #expect(long.unicodeScalars.count < 1000, "\(name)")
      let whole = render(cut)
      #expect(whole.contains("\"\(cut)\""), "\(name)")
      #expect(!whole.contains("…"), "\(name)")
    }
  }

  /// Each case of `EcpayError`, with its text and what it says of the request.
  private let everyError: [(error: EcpayError, text: String, outcome: EcpayRequestOutcome)] = [
    (.validation(call: .issue, "v"), "ecpay Issue: v", .notSent),
    (
      .api(call: .issue, code: 2, message: "m"),
      #"ecpay Issue: ECPay refused it with RtnCode 2 and says "m": look to what that names"#,
      .refused
    ),
    (
      .api(call: .getIssue, code: 9, message: "查無資料"),
      #"ecpay GetIssue: ECPay refused it with RtnCode 9 and says "查無資料": look to what that names. This error does not say that there is no invoice: only the .noInvoice that lookUpInvoice returns does"#,
      .refused
    ),
    (
      .httpStatus(call: .queryTradeInfo, status: 500, body: .text("b")),
      #"ecpay QueryTradeInfo: the answer has HTTP status 500, where 200 was wanted, and the body "b": look to what that names. The call changes nothing at ECPay, and may be made again"#,
      .unknown
    ),
    (
      .httpStatus(call: .getIssue, status: 500, body: .unread(reason: "r")),
      "ecpay GetIssue: the answer has HTTP status 500, where 200 was wanted, and its body could not be read: r. The call changes nothing at ECPay, and may be made again. This error does not say that there is no invoice: issue and void nothing by what it leaves unsaid",
      .unknown
    ),
    (
      .responseTooLarge(call: .getIssue, declaredLength: 2_000_000),
      "ecpay GetIssue: the answer is 2000000 bytes long, over the 1 MiB this package reads, and no answer of ECPay's is: look to what answers at the base URL and to the proxy. The call changes nothing at ECPay, and may be made again. This error does not say that there is no invoice: issue and void nothing by what it leaves unsaid",
      .unknown
    ),
    (
      .responseTooLarge(call: .getIssue, declaredLength: nil),
      "ecpay GetIssue: the answer is over the 1 MiB this package reads, and no answer of ECPay's is: look to what answers at the base URL and to the proxy. The call changes nothing at ECPay, and may be made again. This error does not say that there is no invoice: issue and void nothing by what it leaves unsaid",
      .unknown
    ),
    (
      .transCode(call: .invalid, code: 104, message: "m"),
      #"ecpay Invalid: ECPay refused the request with TransCode 104 and says "m": its Timestamp is more than ten minutes off, so set this machine's clock right and give the call the present time as now"#,
      .refused
    ),
    (
      // stage's own message, of 2026-12-25, for the InvoiceDate 20261225
      .transCode(
        call: .getIssue, code: 110,
        message: "The parameter [Data] decrypt fail. InvoiceDate 格式錯誤"),
      #"ecpay GetIssue: ECPay refused the request with TransCode 110 and says "The parameter [Data] decrypt fail. InvoiceDate 格式錯誤": where that names a member of the Data beside Data itself, as InvoiceDate, mend what the call was given for it; where it names none, ECPay could not decrypt the Data, so check that the invoice HashKey and HashIV are those of the MerchantID"#,
      .refused
    ),
    (
      .transCode(call: .issue, code: 999, message: "m"),
      #"ecpay Issue: ECPay answered with TransCode 999, where 1 was wanted, and says "m": look to what that names. ECPay may have issued the invoice: look it up with lookUpInvoice(.relateNumber(_:)) before you send again"#,
      .unknown
    ),
    (
      .transCode(call: .getIssue, code: 0, message: "m"),
      #"ecpay GetIssue: ECPay answered with TransCode 0, where 1 was wanted, and says "m": look to what that names. The call changes nothing at ECPay, and may be made again. This error does not say that there is no invoice: issue and void nothing by what it leaves unsaid"#,
      .unknown
    ),
    (
      .notAnEnvelope(call: .getIssue, body: "b"),
      #"ecpay GetIssue: the answer is no envelope of ECPay's, which is a JSON object with a TransCode, but "b": look to what answers at the base URL and to the proxy. The call changes nothing at ECPay, and may be made again. This error does not say that there is no invoice: issue and void nothing by what it leaves unsaid"#,
      .unknown
    ),
    (
      .unexpectedReply(call: .getIssue, reason: "Items is a string", invoice: nil),
      "ecpay GetIssue: in the Data of ECPay's answer Items is a string: ECPay's document says otherwise, so tell https://github.com/at-least/swift-ecpay. The call changes nothing at ECPay, and may be made again. This error does not say that there is no invoice: issue and void nothing by what it leaves unsaid",
      .unknown
    ),
    (
      .unexpectedReply(
        call: .issue, reason: "InvoiceDate is a number",
        invoice: .theOneTheCallWasAbout(
          EcpayPartlyReadInvoice(invoiceNo: "AB12345678\n", invoiceDate: nil, standing: nil))),
      #"ecpay Issue: in the Data of ECPay's answer, which names invoice "AB12345678\n", the one the call was about, InvoiceDate is a number: ECPay's document says otherwise, so tell https://github.com/at-least/swift-ecpay. ECPay may have issued the invoice: look it up with lookUpInvoice(.relateNumber(_:)) before you send again"#,
      .unknown
    ),
    (
      .unexpectedReply(
        call: .getIssue, reason: "Items is a string",
        invoice: .theOneTheCallWasAbout(
          EcpayPartlyReadInvoice(
            invoiceNo: "AB12345678", invoiceDate: "2024-01-02\n", standing: .stands))),
      #"ecpay GetIssue: in the Data of ECPay's answer, which names invoice "AB12345678" of "2024-01-02\n", the one the call was about, and says that it stands, Items is a string: ECPay's document says otherwise, so tell https://github.com/at-least/swift-ecpay. The call changes nothing at ECPay, and may be made again. This error does not say that there is no invoice: issue and void nothing by what it leaves unsaid"#,
      .unknown
    ),
    (
      .unexpectedReply(
        call: .getIssue, reason: "Items is a string",
        invoice: .theOneTheCallWasAbout(
          EcpayPartlyReadInvoice(
            invoiceNo: "AB12345678", invoiceDate: "2024-01-02\n", standing: .voided))),
      #"ecpay GetIssue: in the Data of ECPay's answer, which names invoice "AB12345678" of "2024-01-02\n", the one the call was about, and says that it was voided (作廢), Items is a string: ECPay's document says otherwise, so tell https://github.com/at-least/swift-ecpay. The call changes nothing at ECPay, and may be made again. This error does not say that there is no invoice: issue and void nothing by what it leaves unsaid"#,
      .unknown
    ),
    (
      .unexpectedReply(
        call: .getIssue, reason: "Items is a string",
        invoice: .theOneTheCallWasAbout(
          EcpayPartlyReadInvoice(invoiceNo: "AB12345678", invoiceDate: nil, standing: .cancelled))),
      #"ecpay GetIssue: in the Data of ECPay's answer, which names invoice "AB12345678", the one the call was about, and says that it was cancelled (註銷), Items is a string: ECPay's document says otherwise, so tell https://github.com/at-least/swift-ecpay. The call changes nothing at ECPay, and may be made again. This error does not say that there is no invoice: issue and void nothing by what it leaves unsaid"#,
      .unknown
    ),
    (
      .unexpectedReply(
        call: .getIssue, reason: "Items is a string",
        invoice: .theOneTheCallWasAbout(
          EcpayPartlyReadInvoice(
            invoiceNo: "AB12345678", invoiceDate: nil, standing: .cancelledAndVoided))),
      #"ecpay GetIssue: in the Data of ECPay's answer, which names invoice "AB12345678", the one the call was about, and says that it was cancelled (註銷) and voided (作廢), Items is a string: ECPay's document says otherwise, so tell https://github.com/at-least/swift-ecpay. The call changes nothing at ECPay, and may be made again. This error does not say that there is no invoice: issue and void nothing by what it leaves unsaid"#,
      .unknown
    ),
    (
      .unexpectedReply(
        call: .getIssue, reason: "Items is a string",
        invoice: .theOneTheCallWasAbout(
          EcpayPartlyReadInvoice(
            invoiceNo: "AB12345678", invoiceDate: "2024-01-02\n", standing: nil))),
      #"ecpay GetIssue: in the Data of ECPay's answer, which names invoice "AB12345678" of "2024-01-02\n", the one the call was about, Items is a string: ECPay's document says otherwise, so tell https://github.com/at-least/swift-ecpay. The call changes nothing at ECPay, and may be made again. This error does not say that there is no invoice: issue and void nothing by what it leaves unsaid"#,
      .unknown
    ),
    (
      .unexpectedReply(
        call: .getIssue, reason: "IIS_Number is missing",
        invoice: .theOneTheCallWasAboutWithNoNumber(
          invoiceDate: "2024-01-02\n", standing: .stands)),
      #"ecpay GetIssue: in the Data of ECPay's answer, which says that ECPay found the invoice of "2024-01-02\n" that the call asked about and does not give its number, and says that it stands, IIS_Number is missing: ECPay's document says otherwise, so tell https://github.com/at-least/swift-ecpay. The call changes nothing at ECPay, and may be made again. This error does not say that there is no invoice: issue and void nothing by what it leaves unsaid"#,
      .unknown
    ),
    (
      .unexpectedReply(
        call: .getIssue, reason: "IIS_Number is missing",
        invoice: .theOneTheCallWasAboutWithNoNumber(invoiceDate: nil, standing: nil)),
      "ecpay GetIssue: in the Data of ECPay's answer, which says that ECPay found the invoice that the call asked about and does not give its number, IIS_Number is missing: ECPay's document says otherwise, so tell https://github.com/at-least/swift-ecpay. The call changes nothing at ECPay, and may be made again. This error does not say that there is no invoice: issue and void nothing by what it leaves unsaid",
      .unknown
    ),
    (
      .unexpectedReply(
        call: .issue, reason: "InvoiceNo is missing",
        invoice: .theOneTheCallWasAboutWithNoNumber(invoiceDate: "2024-01-02", standing: nil)),
      #"ecpay Issue: in the Data of ECPay's answer, which says that ECPay issued the invoice of "2024-01-02" and does not give its number, InvoiceNo is missing: ECPay's document says otherwise, so tell https://github.com/at-least/swift-ecpay. ECPay may have issued the invoice: look it up with lookUpInvoice(.relateNumber(_:)) before you send again"#,
      .unknown
    ),
    (
      .unexpectedReply(
        call: .getIssue, reason: "RtnCode is missing",
        invoice: .notKnownToBeTheOneTheCallWasAbout(invoiceNo: "AB12345678\n")),
      #"ecpay GetIssue: in the Data of ECPay's answer, which names invoice "AB12345678\n", not known to be the one the call was about, RtnCode is missing: ECPay's document says otherwise, so tell https://github.com/at-least/swift-ecpay. The call changes nothing at ECPay, and may be made again. This error does not say that there is no invoice: issue and void nothing by what it leaves unsaid"#,
      .unknown
    ),
    (
      .replyNotSigned(merchantID: "2000132"),
      "ecpay QueryTradeInfo: the CheckMacValue of ECPay's reply is not the one of its fields under the payment keys: check that the payment HashKey and HashIV are those of merchant 2000132. Where they are, the checkout form of the trade may have had an & in a CustomField, as an earlier version of this package signed, and ECPay's answer about such a trade can never be read: look the trade up in ECPay's merchant console. The call changes nothing at ECPay, and may be made again",
      .unknown
    ),
    (
      .notATradeInfoReply(body: "<html>\n"),
      #"ecpay QueryTradeInfo: the answer is no signed reply of QueryTradeInfo, which has a CheckMacValue, but "<html>\n". It may be a page of the proxy's, of a server that the base URL should not name, or of ECPay's own, as during maintenance: look to what it says, and where that is not ECPay's, to the base URL and to the proxy. The call changes nothing at ECPay, and may be made again"#,
      .unknown
    ),
    (
      .replyForAnotherTrade(asked: "a", answered: "b\n"),
      #"ecpay QueryTradeInfo: ECPay's signed reply is about MerchantTradeNo "b\n", and "a" was asked about: take nothing from it. The call changes nothing at ECPay, and may be made again"#,
      .unknown
    ),
    (
      .replyForAnotherTrade(asked: "a", answered: nil),
      #"ecpay QueryTradeInfo: ECPay's signed reply names no MerchantTradeNo, and "a" was asked about: take nothing from it. The call changes nothing at ECPay, and may be made again"#,
      .unknown
    ),
    (
      .replyForAnotherInvoice(
        call: .getIssue, member: "RelateNumber", asked: "a", answered: "b\n"),
      #"ecpay GetIssue: ECPay's reply is about the invoice of RelateNumber "b\n", and "a" was asked about: take nothing from it. The call changes nothing at ECPay, and may be made again. This error does not say that there is no invoice: issue and void nothing by what it leaves unsaid"#,
      .unknown
    ),
    (
      .replyForAnotherInvoice(call: .getIssue, member: "RelateNumber", asked: "a", answered: nil),
      #"ecpay GetIssue: ECPay's reply names no RelateNumber, and "a" was asked about: take nothing from it. The call changes nothing at ECPay, and may be made again. This error does not say that there is no invoice: issue and void nothing by what it leaves unsaid"#,
      .unknown
    ),
    (
      .replyForAnotherInvoice(call: .invalid, member: "InvoiceNo", asked: "a", answered: "b"),
      #"ecpay Invalid: ECPay's reply is about the invoice of InvoiceNo "b", and "a" was asked about: take nothing from it. ECPay may have voided the invoice: look it up with lookUpInvoice, by .invoice(_:) or .relateNumber(_:), and see by the standing of the invoice it finds whether that is voided, before you send again"#,
      .unknown
    ),
    (
      .dataUnreadable(call: .getIssue, EcpayUnreadableData(stepForServerLog: .padding)),
      "ecpay GetIssue: the Data of ECPay's answer cannot be read with the invoice keys: check that the invoice HashKey and HashIV are the merchant's own. The call changes nothing at ECPay, and may be made again. This error does not say that there is no invoice: issue and void nothing by what it leaves unsaid",
      .unknown
    ),
    (
      .cryptoFailure(call: .issue, "r"),
      "ecpay Issue: the encryption library failed on a request that is right (r): tell https://github.com/at-least/swift-ecpay",
      .notSent
    ),
    (
      .bodyReadFailed(call: .issue, "r"),
      "ecpay Issue: the answer broke off: r. ECPay may have issued the invoice: look it up with lookUpInvoice(.relateNumber(_:)) before you send again",
      .unknown
    ),
    (.notSent(call: .issue, "r"), "ecpay Issue: r: mend that and send it again", .notSent),
    (
      .noAnswer(call: .issue, "r"),
      "ecpay Issue: r. ECPay may have issued the invoice: look it up with lookUpInvoice(.relateNumber(_:)) before you send again",
      .unknown
    ),
    (
      .cancelled(call: .issue, requestHandedOver: true),
      "ecpay Issue: the call was cancelled while its request was under way. ECPay may have issued the invoice: look it up with lookUpInvoice(.relateNumber(_:)) before you send again",
      .unknown
    ),
    (
      .cancelled(call: .issue, requestHandedOver: false),
      "ecpay Issue: the call was cancelled before its request was sent", .notSent
    ),
  ]

  private let everyCallbackError: [(error: EcpayCallbackError, text: String)] = [
    (
      .repeatsField(name: "a\n"),
      #"ecpay callback: the field "a\n" comes more than once, and ECPay gives each name once: take it as forged and record nothing"#
    ),
    (
      .notSigned(merchantID: "2000132", hasCheckMacValue: true),
      "ecpay callback: the CheckMacValue is not the one of its fields under the payment keys: record nothing; it is forged, or, if ECPay sent it, check that the payment HashKey and HashIV are those of merchant 2000132"
    ),
    (
      .notSigned(merchantID: "2000132", hasCheckMacValue: false),
      "ecpay callback: there is no CheckMacValue: record nothing; it is forged, or, if ECPay sent it, check that the payment HashKey and HashIV are those of merchant 2000132"
    ),
    (
      .fieldAmbiguous(name: "a\n", reason: "r"),
      #"ecpay callback: the CheckMacValue is right for these fields and for others, by the field "a\n": r. ECPay signs the fields joined with & and = and escapes neither, so that they may have been cut anew: record nothing, ask ECPay about the trade with queryTradeInfo, and sign checkout forms with EcpayPaymentClient.checkMacValue(_:), which lets no CustomField have such a text"#
    ),
  ]

  /// A change of an error's text is seen here. A program tells errors apart by their case, so that a text may change.
  @Test func everyErrorHasItsExactText() {
    for (error, want) in everyCallbackError {
      #expect(error.description == want)
    }
    #expect(EcpayInputError("v").description == "ecpay: v")
    // what `encryptData` throws where the library fails, which no key or text that it takes makes it do
    #expect(
      EcpayInputError(EncryptionFailure(reason: "r").fault).description
        == "ecpay: the encryption library failed on a request that is right (r): tell https://github.com/at-least/swift-ecpay"
    )
    #expect(
      EcpayUnreadableData(stepForServerLog: .padding).description
        == "ecpay: the Data cannot be read with the invoice keys: it has to be what ECPay encrypts for the merchant of these keys"
    )
    for (error, want, _) in everyError {
      #expect(error.description == want)
    }
  }

  // The compiler holds this test: a function that throws another type, or any, does not compile here.
  @Test func eachFunctionThrowsTheOneTypeOfItsErrors() throws {
    typealias Fields = [(name: String, value: String)]
    let payment = try paymentClient("http://127.0.0.1:1")
    let invoice = try invoiceClient("http://127.0.0.1:1")
    let _: (String, String) throws(EcpayInputError) -> EcpayPaymentKeys = {
      (key, iv) throws(EcpayInputError) in try EcpayPaymentKeys(key: key, iv: iv)
    }
    let _: (String, String) throws(EcpayInputError) -> EcpayInvoiceKeys = {
      (key, iv) throws(EcpayInputError) in try EcpayInvoiceKeys(key: key, iv: iv)
    }
    let _:
      (String, String?, EcpayPaymentKeys, String, [String: String]) throws(EcpayInputError) ->
        EcpayPaymentClient = {
          (merchantID, platformID, keys, url, environment) throws(EcpayInputError) in
          try EcpayPaymentClient(
            merchantID: merchantID, platformID: platformID, keys: keys, url: url,
            environment: environment)
        }
    let _:
      (String, String?, EcpayInvoiceKeys, String, [String: String]) throws(EcpayInputError) ->
        EcpayInvoiceClient = {
          (merchantID, platformID, keys, url, environment) throws(EcpayInputError) in
          try EcpayInvoiceClient(
            merchantID: merchantID, platformID: platformID, keys: keys, url: url,
            environment: environment)
        }
    let _: (Fields) throws(EcpayInputError) -> String = payment.checkMacValue
    let _: (String) throws(EcpayInputError) -> String = invoice.keys.encryptData(json:)
    let _: (String) throws(EcpayUnreadableData) -> String = invoice.keys.decryptData
    let _: (Fields) throws(EcpayCallbackError) -> EcpayCallback = payment.verifiedCallback
    let _: (String, Date) async throws(EcpayError) -> EcpayQueryTradeInfoOutput =
      payment.queryTradeInfo
    let _: (EcpayIssueInvoiceInput, Date) async throws(EcpayError) -> EcpayIssueInvoiceOutput =
      invoice.issueInvoice
    let _:
      (EcpayInvoiceNumberAndDay, String, Date) async throws(EcpayError) -> EcpayVoidInvoiceOutput =
        invoice.voidInvoice
    let _: (EcpayLookUpInvoiceQuery, Date) async throws(EcpayError) -> EcpayLookUpInvoiceOutput =
      invoice.lookUpInvoice
  }

  @Test func everyErrorOfACallHasTheCallThatItsTextNames() {
    let calls = [EcpayCall.queryTradeInfo, .issue, .invalid, .getIssue]
    for (error, text, _) in everyError {
      #expect(error.call == calls.first { text.hasPrefix("ecpay \($0.rawValue): ") }, "\(error)")
    }
    for call in calls {
      #expect(everyError.contains { $0.error.call == call }, "\(call)")
    }
  }

  @Test func anUnknownOutcomesTextSaysWhatIsNotToBeSentBeforeTheInvoiceIsLookedUp() {
    for (error, text, outcome) in everyError {
      let mayHaveIssued = outcome == .unknown && text.hasPrefix("ecpay Issue")
      #expect(text.contains("may have issued") == mayHaveIssued, "\(error)")
      let lookUpFailed = outcome == .unknown && text.hasPrefix("ecpay GetIssue")
      #expect(
        error.description.contains("does not say that there is no invoice: issue and void nothing")
          == lookUpFailed, "\(error)")
    }
    #expect(
      EcpayError.noAnswer(call: .invalid, "r").description
        == "ecpay Invalid: r. ECPay may have voided the invoice: look it up with lookUpInvoice, by .invoice(_:) or .relateNumber(_:), and see by the standing of the invoice it finds whether that is voided, before you send again"
    )
  }

  @Test func everyErrorSaysWhatIsKnownOfItsRequest() throws {
    for (error, _, outcome) in everyError {
      #expect(error.requestOutcome == outcome, "\(error)")
    }
    let source = try String(
      contentsOf: URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Sources/Ecpay/EcpayErrors.swift"),
      encoding: .utf8)
    func cases(of type: String) throws -> Set<String> {
      let declared = try #require(
        source.components(separatedBy: "public enum \(type):").last?
          .components(separatedBy: "\n  public ").first)
      return Set(declared.matches(of: #/\n  case (\w+)\(/#).map { String($0.output.1) })
    }
    func held(_ errors: [any Error]) -> Set<String> {
      Set(errors.compactMap { Mirror(reflecting: $0).children.first?.label })
    }
    let ofACall = try cases(of: "EcpayError")
    #expect(ofACall.count > 15)
    #expect(
      ofACall == held(everyError.map(\.error)), "everyError has an error of each case of EcpayError"
    )
    let ofACallback = try cases(of: "EcpayCallbackError")
    #expect(ofACallback.count > 2)
    #expect(
      ofACallback == held(everyCallbackError.map(\.error)),
      "everyCallbackError has an error of each case of EcpayCallbackError")
  }
}
