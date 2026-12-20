import Testing

@testable import Ecpay

@Suite struct ClientTests {
  // ecpay-rs tests/client_construction.rs: new_refuses_an_empty_merchant_id.
  @Test func aClientNeedsAMerchantID() {
    #expect(
      throws: EcpayError.validation(
        "MerchantID must be set — an empty merchant signs nothing ECPay accepts")
    ) {
      try testClient(merchantID: "", urls: .stage)
    }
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
        try testClient(urls: EcpayURLs(payment: base)).checkoutURL()
          == "https://payment.ecpay.com.tw/Cashier/AioCheckOut/V5")
    }
    // One rule joins every endpoint: whatever the base, the form and the calls share a root.
    for base in ["https://x.example/Cashier//", "https://x.example", "https://x.example/"] {
      let checkout = try testClient(urls: EcpayURLs(payment: base)).checkoutURL()
      let query = joinEcpayURL(base, action: "QueryTradeInfo/V5")
      #expect(checkout.hasSuffix("/AioCheckOut/V5"))
      #expect(
        checkout.dropLast("AioCheckOut/V5".count) == query.dropLast("QueryTradeInfo/V5".count))
    }
    #expect(
      try testClient(urls: EcpayURLs(payment: "https://x.example/Cashier//")).checkoutURL()
        == "https://x.example/Cashier//AioCheckOut/V5")
    #expect(
      try testClient(urls: .stage).checkoutURL()
        == "https://payment-stage.ecpay.com.tw/Cashier/AioCheckOut/V5")
  }

  // ecpay-rs tests/client_construction.rs: keys_new_validates_lengths_in_bytes.
  @Test func keysAreCheckedForTheLengthsAESTakesInBytes() throws {
    for key in ["16-byte-key-1234", "24-byte-key-111111111111", "32-byte-key-11111111111111111111"]
    {
      _ = try EcpayKeys(key: key, iv: samplePaymentIV)
    }
    let refused: [(String, String, String)] = [
      (
        "", samplePaymentIV,
        "ecpay: HashKey and HashIV must both be set — an empty pair signs nothing"
      ),
      (
        samplePaymentKey, "",
        "ecpay: HashKey and HashIV must both be set — an empty pair signs nothing"
      ),
      (
        "15-byte-key-123", samplePaymentIV,
        "ecpay: HashKey must be 16, 24, or 32 bytes for AES (got 15 bytes)"
      ),
      (
        "17-byte-key-12345", samplePaymentIV,
        "ecpay: HashKey must be 16, 24, or 32 bytes for AES (got 17 bytes)"
      ),
      (
        "short", samplePaymentIV, "ecpay: HashKey must be 16, 24, or 32 bytes for AES (got 5 bytes)"
      ),
      // Five characters, fifteen bytes.
      (
        "測試測試測", samplePaymentIV,
        "ecpay: HashKey must be 16, 24, or 32 bytes for AES (got 15 bytes)"
      ),
      (
        samplePaymentKey, "15-byte-iv-1234",
        "ecpay: HashIV must be exactly 16 bytes for AES-CBC (got 15 bytes)"
      ),
      (
        samplePaymentKey, "17-byte-iv-123456",
        "ecpay: HashIV must be exactly 16 bytes for AES-CBC (got 17 bytes)"
      ),
      (
        samplePaymentKey, "short",
        "ecpay: HashIV must be exactly 16 bytes for AES-CBC (got 5 bytes)"
      ),
    ]
    for (key, iv, want) in refused {
      do {
        let keys = try EcpayKeys(key: key, iv: iv)
        Issue.record(
          "\(keys) made from a key of \(key.utf8.count) bytes and an IV of \(iv.utf8.count)")
      } catch {
        #expect(error.description == want)
      }
    }
  }

  // ecpay-rs src/client.rs: ensure_https_allows_https_and_loopback_http_only; tests/transport_edge.rs:
  // loopback_http_urls_are_allowed_but_lookalikes_are_not, non_loopback_http_url_is_refused;
  // tests/client_construction.rs: base_url_validates_the_scheme_once.
  @Test func aSignedRequestGoesOnlyToHTTPSOrToALoopbackHost() throws {
    for accepted in [
      "https://payment.ecpay.com.tw/Cashier/", "HTTPS://payment.ecpay.com.tw/",
      "http://127.0.0.1:9527/Cashier/", "http://localhost/Cashier/", "http://LOCALHOST:80/x",
      "http://[::1]:8080/Action", "http://[::1]/Action",
    ] {
      try ensureEcpayHTTPS(accepted)
      _ = try testClient(urls: EcpayURLs(payment: accepted))
    }
    for refused in [
      "http://payment-stage.ecpay.com.tw/Cashier/", "http://payment.ecpay.com.tw/Cashier/",
      "http://127.0.0.1.evil.com/", "http://192.168.1.10/", "http://user@127.0.0.1/",
      "ftp://payment.ecpay.com.tw/", "ftp://x/", "payment.ecpay.com.tw", "", "http", "https",
      "HTTP",
      "HTTPS", "http://127.0.0.1:80@evil.com/x", "http://localhost:443@evil.com/x",
      "http://[::1]:80@evil.com/", "http://localhost@evil.com:80/", "http://127.0.0.1%40evil.com/",
      "http://127.0.0.1\\@evil.com/",
      // an `@` with a combining scalar after it is one Character that is not "@"
      "http://localhost:80@\u{FE0F}evil.com/", "http://127.0.0.1@\u{301}evil.com/",
      "http://[::1]evil.com/", "http://[::1].evil.com/", "http://[::1]:80evil.com/",
      "http://[::1", "http://[localhost]/", "http://::1/", "http://127.0.0.1:80:80/",
      "http://localhost:8a/", "http://localhost\u{FE0F}/", "http://127.0.0.1\u{301}/",
      "http:///x", "http://:80/",
    ] {
      let want = EcpayError.validation(
        "refusing to send signed payload over a non-https URL: \(refused) (use https; http is allowed only for loopback hosts: 127.0.0.1, localhost, ::1)"
      )
      #expect(throws: want, "\(refused)") {
        try ensureEcpayHTTPS(refused)
      }
      if !refused.isEmpty {
        #expect(throws: want, "\(refused)") {
          try testClient(urls: EcpayURLs(invoice: refused))
        }
      }
    }
  }

  // Joined to an action, a base without a host makes the action the host: https://QueryTradeInfo/V5.
  @Test func aURLThatNamesNoHostIsRefusedWhenTheClientIsMade() throws {
    let custom = EcpayURLs.custom(origin: "https://")
    for hostless in [
      "https://", "https:///Cashier/", "https://:443/Cashier/", "https://?x", "HTTPS://",
      custom.payment, custom.invoice,
    ] {
      let want = EcpayError.validation(
        "refusing to send signed payload to a URL without a host: \(hostless) (write it as https://host/path)"
      )
      #expect(throws: want, "\(hostless)") {
        try testClient(urls: EcpayURLs(payment: hostless))
      }
      #expect(throws: want, "\(hostless)") {
        try testClient(urls: EcpayURLs(invoice: hostless))
      }
    }
  }

  // ecpay-rs src/lib.rs: debug_redacts_the_signing_secrets.
  @Test func printingAClientOrItsKeysShowsNoKey() throws {
    let paymentKeys = try EcpayKeys(key: samplePaymentKey, iv: samplePaymentIV)
    let client = try testClient(merchantID: sampleMerchantID, urls: .production)
      .withPaymentKeys(paymentKeys)
      .withInvoiceKeys(EcpayKeys(key: stageInvoiceKey, iv: stageInvoiceIV))
    var dumped = ""
    dump(client, to: &dumped)
    dump(paymentKeys, to: &dumped)
    dumped +=
      "\(client) \(String(reflecting: client)) \(paymentKeys) \(String(reflecting: paymentKeys))"
    for secret in [samplePaymentKey, samplePaymentIV, stageInvoiceKey, stageInvoiceIV] {
      #expect(!dumped.contains(secret))
    }
    #expect(
      client.description
        == #"EcpayClient(merchantID: 3002607, urls: EcpayURLs(payment: "https://payment.ecpay.com.tw/Cashier/", invoice: "https://einvoice.ecpay.com.tw/B2CInvoice/"), payment: Keys{key: ***, iv: ***}, invoice: Keys{key: ***, iv: ***})"#
    )
    #expect(paymentKeys.description == "Keys{key: ***, iv: ***}")
  }

  // ecpay-rs tests/client_construction.rs: payment_call_without_payment_keys_is_refused_loudly,
  // custom_env_missing_family_url_refuses_not_falls_back_to_production.
  @Test func aFamilyWithoutKeysOrWithoutAURLIsRefusedBeforeAnythingIsSent() async throws {
    let paymentKeysMissing = EcpayError.validation(
      "the payment HashKey/HashIV were never configured — call withPaymentKeys(EcpayKeys(..)) on the client; refusing to sign or MAC-verify with an unconfigured family"
    )
    let invoiceKeysMissing = EcpayError.validation(
      "the invoice HashKey/HashIV were never configured — call withInvoiceKeys(EcpayKeys(..)) on the client; refusing to sign or MAC-verify with an unconfigured family"
    )
    let paymentURLMissing = EcpayError.validation(
      "the payment API base URL was never configured — stage/production URLs set every family, a custom URLs needs `payment`; refusing to guess an endpoint for signed traffic"
    )
    let invoiceURLMissing = EcpayError.validation(
      "the invoice API base URL was never configured — stage/production URLs set every family, a custom URLs needs `invoice`; refusing to guess an endpoint for signed traffic"
    )
    try await withFakeECPay(answering: FakeAnswer(status: 500)) { fake in
      let unkeyed = try testClient(urls: EcpayURLs.custom(origin: fake.origin))
      #expect(throws: paymentKeysMissing) {
        try unkeyed.checkMacValue([(name: "MerchantTradeNo", value: "x")])
      }
      await #expect(throws: paymentKeysMissing) {
        try await unkeyed.queryTradeInfo(merchantTradeNo: "x", now: fixedNow)
      }
      await #expect(throws: invoiceKeysMissing) {
        try await unkeyed.issue(IssueInvoiceInput(), now: fixedNow)
      }
      await #expect(throws: invoiceKeysMissing) {
        try await unkeyed.invalid(InvalidInvoiceInput(), now: fixedNow)
      }
      await #expect(throws: invoiceKeysMissing) {
        try await unkeyed.getIssue(.relateNumber("o1"), now: fixedNow)
      }
      #expect(fake.received.isEmpty)
    }

    let noURLs = try testClient(urls: EcpayURLs())
      .withPaymentKeys(EcpayKeys(key: stagePaymentKey, iv: stagePaymentIV))
      .withInvoiceKeys(EcpayKeys(key: stageInvoiceKey, iv: stageInvoiceIV))
    #expect(throws: paymentURLMissing) {
      try noURLs.checkoutURL()
    }
    await #expect(throws: paymentURLMissing) {
      try await noURLs.queryTradeInfo(merchantTradeNo: "x", now: fixedNow)
    }
    await #expect(throws: invoiceURLMissing) {
      try await noURLs.issue(IssueInvoiceInput(), now: fixedNow)
    }
    await #expect(throws: invoiceURLMissing) {
      try await noURLs.getIssue(.relateNumber("o1"), now: fixedNow)
    }
    #expect(!invoiceURLMissing.description.contains("ecpay.com.tw"))
  }

  // ecpay-rs tests/api_error.rs: test_api_error, api_error_display_bounds_the_server_message,
  // http_status_display_names_the_service, http_status_display_escapes_control_characters,
  // trans_code_display_escapes_and_bounds_the_server_message; src/client.rs: body_excerpt_is_bounded_and_escaped,
  // truncate_for_display_is_verbatim_within_the_bound; tests/transport_edge.rs:
  // status_error_display_is_bounded_but_the_field_keeps_the_body.
  @Test func anErrorsTextIsCutAt512CharactersAndCannotStartALogLine() {
    let renderings: [(name: String, render: (String) -> String, boom: String)] = [
      (
        "api", { EcpayError.api(code: 2, message: $0).description },
        #"ecpay: RtnCode=2, RtnMsg="boom""#
      ),
      (
        "httpStatus",
        { EcpayError.httpStatus(service: .payment, status: 500, body: $0).description },
        "ecpay payment API error: status=500 body=boom"
      ),
      (
        "transCode", { EcpayError.transCode(code: 910, message: $0).description },
        "ecpay TransCode error: code=910 msg=boom"
      ),
      (
        "notAnEnvelope", { EcpayError.notAnEnvelope(body: $0).description },
        #"ecpay: body is not an AES-JSON envelope: "boom""#
      ),
    ]
    for (name, render, boom) in renderings {
      #expect(render("boom") == boom, "\(name)")
      let controls = render("a\nb\r\0c\u{0085}d")
      #expect(!controls.contains("\n"), "\(name)")
      #expect(!controls.contains("\r"), "\(name)")
      #expect(!controls.contains("\0"), "\(name)")
      #expect(controls.contains(#"a\nb\r\0c\u{85}d"#), "\(name)")
      let long = render(String(repeating: "x", count: 1000))
      #expect(long.contains("1000 bytes total)"), "\(name)")
      #expect(long.utf8.count < 600, "\(name)")
      let over = render(String(repeating: "Q", count: 513))
      #expect(over.filter { $0 == "Q" }.count == 512, "\(name)")
      let wide = render(String(repeating: "中", count: 517))
      #expect(wide.contains("1551 bytes total)"), "\(name)")
      #expect(!render(String(repeating: "z", count: 512)).contains("…"), "\(name)")
    }
    #expect(
      EcpayError.api(code: 1, message: "Succeeded").description
        == #"ecpay: RtnCode=1, RtnMsg="Succeeded""#)
    #expect(
      EcpayError.httpStatus(service: .invoice, status: 500, body: "boom").description
        == "ecpay invoice API error: status=500 body=boom")
    let controls = "line1\nline2\tTAIL\u{7}"
    #expect(
      EcpayError.api(code: 2, message: controls).description
        == #"ecpay: RtnCode=2, RtnMsg="line1\nline2\tTAIL\u{7}""#)
    #expect(
      EcpayError.httpStatus(service: .payment, status: 502, body: controls).description
        == #"ecpay payment API error: status=502 body=line1\nline2\tTAIL\u{7}"#)
    #expect(
      EcpayError.transCode(code: 910, message: controls).description
        == #"ecpay TransCode error: code=910 msg=line1\nline2\tTAIL\u{7}"#)
    #expect(
      EcpayError.httpStatus(
        service: .payment, status: 502, body: String(repeating: "x", count: 1000)
      )
      .description.hasSuffix("… (truncated; 1000 bytes total)"))
    #expect(
      EcpayError.api(code: 1, message: String(repeating: "a", count: 600)).description
        == "ecpay: RtnCode=1, RtnMsg=\"\(String(repeating: "a", count: 512))… (truncated; 600 bytes total)\""
    )
    #expect(
      EcpayError.notAnEnvelope(body: String(repeating: "中", count: 513)).description
        == "ecpay: body is not an AES-JSON envelope: \"\(String(repeating: "中", count: 512))\"… (1539 bytes total)"
    )
    #expect(
      EcpayError.httpStatus(
        service: .invoice, status: 502, body: String(repeating: "x", count: 100_000)
      )
      .description.utf8.count < 700)
    #expect(
      EcpayError.transCode(code: 910, message: String(repeating: "a", count: 600)).description
        == "ecpay TransCode error: code=910 msg=\(String(repeating: "a", count: 512))… (truncated; 600 bytes total)"
    )
    #expect(
      EcpayError.notAnEnvelope(body: #"{"a":"b\c"}"#).description
        == #"ecpay: body is not an AES-JSON envelope: "{\"a\":\"b\\c\"}""#)
  }

  @Test func everyErrorHasItsExactText() {
    let texts: [(EcpayError, String)] = [
      (.validation("v"), "ecpay: v"),
      (.api(code: 2, message: "m"), #"ecpay: RtnCode=2, RtnMsg="m""#),
      (
        .httpStatus(service: .payment, status: 500, body: "b"),
        "ecpay payment API error: status=500 body=b"
      ),
      (
        .httpStatusBodyReadFailed(service: .invoice, status: 500, reason: "r"),
        "ecpay invoice API error: status=500 (body read failed: r)"
      ),
      (
        .responseTooLarge(declaredLength: 2_000_000),
        "ecpay: response body exceeds the 1 MiB safety limit (2000000 bytes)"
      ),
      (
        .responseTooLarge(declaredLength: nil),
        "ecpay: response body exceeds the 1 MiB safety limit"
      ),
      (.transCode(code: 0, message: "m"), "ecpay TransCode error: code=0 msg=m"),
      (.notAnEnvelope(body: "b"), #"ecpay: body is not an AES-JSON envelope: "b""#),
      (.checkMacValueMismatch, "ecpay: CheckMacValue is error!"),
      (
        .replyForAnotherTrade(asked: "a", answered: "b\n"),
        #"ecpay: asked about MerchantTradeNo "a", the signed reply is about "b\n""#
      ),
      (.unsupportedEncryptType(2), "unsupported EncryptType: 2"),
      (.aesKeySize(5), "crypto/aes: invalid key size 5"),
      (.invalidIVLength(got: 5, want: 16), "invalid IV length: 5 (must be 16)"),
      (.invalidCiphertextLength(7), "invalid ciphertext length: 7"),
      (.invalidPKCS7Padding, "invalid PKCS7 padding"),
      (.invalidBase64("line break in input"), "illegal base64 data: line break in input"),
      (.invalidDecryptedUTF8, "decrypted payload is not UTF-8"),
      (.invalidURLEscape("%zz"), #"invalid URL escape "%zz""#),
      (.invalidJSON("malformed"), "malformed"),
      (.invalidWireFloat("r"), "r"),
      (.cryptoFailure("r"), "ecpay crypto failure: r"),
      (.bodyReadFailed("r"), "r"),
      (.transportUnreachable("r"), "r"),
    ]
    for (error, want) in texts {
      #expect(error.description == want)
    }
  }

  @Test func anErrorSaysWhetherECPayWasReached() {
    let unreachable = EcpayError.transportUnreachable("https://x did not answer: refused")
    #expect(unreachable.isTransportUnreachable)
    #expect(unreachable.isConnectivityFailure)
    #expect(unreachable.description == "https://x did not answer: refused")
    let status = EcpayError.httpStatus(service: .payment, status: 503, body: "")
    #expect(!status.isTransportUnreachable)
    #expect(status.isConnectivityFailure)
    #expect(
      EcpayError.httpStatusBodyReadFailed(service: .invoice, status: 500, reason: "r")
        .isConnectivityFailure)
    for reached in [
      EcpayError.api(code: 2, message: "m"), .checkMacValueMismatch,
      .transCode(code: 0, message: ""),
      .responseTooLarge(declaredLength: nil), .notAnEnvelope(body: ""), .validation("v"),
    ] {
      #expect(!reached.isTransportUnreachable)
      #expect(!reached.isConnectivityFailure)
    }
  }
}
