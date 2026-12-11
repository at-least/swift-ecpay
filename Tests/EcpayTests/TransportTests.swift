import Foundation
import Synchronization
import Testing

@testable import Ecpay

@Suite struct TransportTests {
  // ecpay-rs tests/transport_edge.rs: redirects_are_not_followed.
  @Test func aRedirectIsAnErrorAndItsTargetIsNeverAsked() async throws {
    let responder: @Sendable (Received) -> FakeAnswer = { request in
      if request.path.hasPrefix("/target") {
        return FakeAnswer(body: "nope")
      }
      return FakeAnswer(status: 302, headers: [(name: "Location", value: "/target")])
    }
    try await withFakeECPay(responding: responder) { fake in
      let payment = try paymentClient(fake.origin + "/")
      await #expect(throws: EcpayError.httpStatus(service: .payment, status: 302, body: "")) {
        try await payment.queryTradeInfo(merchantTradeNo: "order_1", now: fixedNow)
      }
      let invoice = try invoiceClient(fake.origin + "/")
      await #expect(throws: EcpayError.httpStatus(service: .invoice, status: 302, body: "")) {
        try await invoice.getIssue(relateNumber: "o1", now: fixedNow)
      }
      #expect(fake.received.map(\.path) == ["/QueryTradeInfo/V5", "/GetIssue"])
    }
  }

  // ecpay-rs tests/transport_edge.rs: oversized_response_bodies_are_rejected,
  // oversized_close_delimited_bodies_are_rejected.
  @Test func anAnswerOverOneMebibyteIsRefusedWhetherOrNotItsLengthIsDeclared() async throws {
    let overCap = String(repeating: "a", count: (1 << 20) + 1)
    try await withFakeECPay(answering: FakeAnswer(body: overCap)) { fake in
      let client = try paymentClient(fake.origin)
      await #expect(throws: EcpayError.responseTooLarge(declaredLength: 1_048_577)) {
        try await client.queryTradeInfo(merchantTradeNo: "order_x", now: fixedNow)
      }
    }
    try await withFakeECPay(answering: FakeAnswer(body: overCap, declaresLength: false)) { fake in
      let client = try paymentClient(fake.origin)
      await #expect(throws: EcpayError.responseTooLarge(declaredLength: nil)) {
        try await client.queryTradeInfo(merchantTradeNo: "order_x", now: fixedNow)
      }
      let invoice = try invoiceClient(fake.origin)
      await #expect(throws: EcpayError.responseTooLarge(declaredLength: nil)) {
        try await invoice.getIssue(relateNumber: "o1", now: fixedNow)
      }
    }
    #expect(
      EcpayError.responseTooLarge(declaredLength: 1_048_577).description
        == "ecpay: response body exceeds the 1 MiB safety limit (1048577 bytes)")
    #expect(
      EcpayError.responseTooLarge(declaredLength: nil).description
        == "ecpay: response body exceeds the 1 MiB safety limit")
  }

  @Test func anInvoiceErrorStatusWithAnAnswerOverOneMebibyteKeepsItsStatus() async throws {
    let overCap = String(repeating: "x", count: (1 << 20) + 1)
    try await withFakeECPay(answering: FakeAnswer(status: 500, body: overCap)) { fake in
      let client = try invoiceClient(fake.origin)
      let want = EcpayError.httpStatusBodyReadFailed(
        service: .invoice, status: 500,
        reason: "ecpay: response body exceeds the 1 MiB safety limit (1048577 bytes)")
      await #expect(throws: want) {
        try await client.getIssue(relateNumber: "", now: fixedNow)
      }
      #expect(
        want.description
          == "ecpay invoice API error: status=500 (body read failed: ecpay: response body exceeds the 1 MiB safety limit (1048577 bytes))"
      )
    }
  }

  // ecpay-rs tests/transport_edge.rs: exactly_one_mib_body_is_accepted.
  @Test func anAnswerOfExactlyOneMebibyteIsRead() async throws {
    let prefix = "MerchantID=2000132&TradeStatus=1&CustomField1="
    let padding = String(
      repeating: "a", count: (1 << 20) - prefix.utf8.count - "&CheckMacValue=".utf8.count - 64)
    let mac = checkMacValueFor(
      params: [
        (name: "MerchantID", value: stageMerchantID), (name: "TradeStatus", value: "1"),
        (name: "CustomField1", value: padding),
      ], hashKey: stagePaymentKey, hashIV: stagePaymentIV)
    let body = prefix + padding + "&CheckMacValue=" + mac
    #expect(body.utf8.count == 1 << 20)
    for declaresLength in [true, false] {
      try await withFakeECPay(answering: FakeAnswer(body: body, declaresLength: declaresLength)) {
        fake in
        let out = try await paymentClient(fake.origin).queryTradeInfo(
          merchantTradeNo: "exact_1m", now: fixedNow)
        #expect(out.customField1.utf8.count == padding.utf8.count)
      }
    }
  }

  // ecpay-rs tests/conformance.rs: test_api_non_2xx_errors.
  @Test func aStatusOutside2xxCarriesItsBodyEvenWhenTheBodyIsNotUTF8() async throws {
    try await withFakeECPay(answering: FakeAnswer(status: 503, body: "<html>maintenance</html>")) {
      fake in
      let client = try invoiceClient(fake.origin)
      await #expect(
        throws: EcpayError.httpStatus(
          service: .invoice, status: 503, body: "<html>maintenance</html>")
      ) {
        try await client.issue(IssueInvoiceInput(), now: fixedNow)
      }
    }
    let notUTF8: [UInt8] = [0x61, 0xFF, 0x62, 0xE6, 0xB8]
    try await withFakeECPay(answering: FakeAnswer(status: 500, bytes: notUTF8)) { fake in
      let invoice = try invoiceClient(fake.origin)
      await #expect(
        throws: EcpayError.httpStatus(service: .invoice, status: 500, body: "a\u{FFFD}b\u{FFFD}")
      ) {
        try await invoice.getIssue(relateNumber: "o1", now: fixedNow)
      }
      let payment = try paymentClient(fake.origin)
      await #expect(
        throws: EcpayError.httpStatus(service: .payment, status: 500, body: "a\u{FFFD}b\u{FFFD}")
      ) {
        try await payment.queryTradeInfo(merchantTradeNo: "order_x", now: fixedNow)
      }
    }
  }

  @Test func aHostThatRefusesTheConnectionIsUnreachable() async throws {
    let client = try paymentClient("http://127.0.0.1:1")
    let error = await #expect(throws: EcpayError.self) {
      try await client.queryTradeInfo(merchantTradeNo: "order_x", now: fixedNow)
    }
    #expect(error?.isTransportUnreachable == true)
    #expect(
      error?.description.hasPrefix("http://127.0.0.1:1/QueryTradeInfo/V5 did not answer: ") == true)
  }

  // AsyncHTTPClient's own timeout ends when the answer's head arrives; this is the bound over the body.
  @Test func anAnswerWhoseBodyNeverComesEndsAtTheRequestsBound() async throws {
    #expect(ecpayRequestBound == .seconds(30))
    try await withFakeECPay(answering: FakeAnswer(stallsBeforeBody: true)) { fake in
      let url = try #require(URL(string: fake.origin + "/QueryTradeInfo/V5"))
      let started = ContinuousClock.now
      let error = await #expect(throws: TransportError.self) {
        try await post(
          Data("a=1".utf8), contentType: "application/x-www-form-urlencoded", to: url,
          proxies: ProxySettings(environment: [:]), within: .milliseconds(300))
      }
      guard case .unreachable(let reason)? = error else {
        Issue.record("a body that never came ended as \(String(describing: error))")
        return
      }
      #expect(reason == "\(fake.origin)/QueryTradeInfo/V5 did not answer within 0.3 seconds")
      #expect(ContinuousClock.now - started < .seconds(10))
    }
  }
}

/// No test reaches ECPay: these hold what keeps it so.
@Suite struct NoTestReachesECPayTests {
  @Test func aClientForECPaysStageHostsWithTheDeadProxyNeverLeavesTheMachine() async throws {
    let client = try testClient(urls: .stage)
      .withPaymentKeys(EcpayKeys(key: stagePaymentKey, iv: stagePaymentIV))
      .withInvoiceKeys(EcpayKeys(key: stageInvoiceKey, iv: stageInvoiceIV))
    let payment = await #expect(throws: EcpayError.self) {
      try await client.queryTradeInfo(merchantTradeNo: "order_x", now: fixedNow)
    }
    #expect(payment?.isTransportUnreachable == true)
    #expect(
      payment?.description.hasPrefix(
        "https://payment-stage.ecpay.com.tw/Cashier/QueryTradeInfo/V5 did not answer: ") == true)
    let invoice = await #expect(throws: EcpayError.self) {
      try await client.getIssue(relateNumber: "o1", now: fixedNow)
    }
    #expect(invoice?.isTransportUnreachable == true)
    #expect(
      invoice?.description.hasPrefix(
        "https://einvoice-stage.ecpay.com.tw/B2CInvoice/GetIssue did not answer: ") == true)
  }

  @Test func aRequestForAnECPayHostGoesToTheProxyTheEnvironmentNames() async throws {
    try await withFakeECPay(answering: FakeAnswer(status: 502)) { proxy in
      for variable in ["HTTPS_PROXY", "https_proxy"] {
        let client = try EcpayClient(
          merchantID: stageMerchantID, urls: .stage, environment: [variable: proxy.origin]
        ).withPaymentKeys(EcpayKeys(key: stagePaymentKey, iv: stagePaymentIV))
        let error = await #expect(throws: EcpayError.self) {
          try await client.queryTradeInfo(merchantTradeNo: "order_x", now: fixedNow)
        }
        #expect(error?.isTransportUnreachable == true)
      }
      #expect(proxy.received.map(\.method) == ["CONNECT", "CONNECT"])
      #expect(
        proxy.received.map(\.path)
          == ["payment-stage.ecpay.com.tw:443", "payment-stage.ecpay.com.tw:443"])
    }
  }

  @Test func aProxyVariableThatCannotBeUsedFailsTheRequestInsteadOfSendingItDirectly() async throws
  {
    let client = try EcpayClient(
      merchantID: stageMerchantID, urls: .stage,
      environment: ["HTTPS_PROXY": "socks5://127.0.0.1:1080"]
    ).withPaymentKeys(EcpayKeys(key: stagePaymentKey, iv: stagePaymentIV))
    await #expect(
      throws: EcpayError.transportUnreachable(
        "https://payment-stage.ecpay.com.tw/Cashier/QueryTradeInfo/V5 did not answer: HTTPS_PROXY uses an unsupported proxy scheme (only http:// is supported)"
      )
    ) {
      try await client.queryTradeInfo(merchantTradeNo: "order_x", now: fixedNow)
    }
  }

  @Test func theTestsMakeEachClientWithTheDeadProxy() throws {
    // Where the tests may write the client's initializer: `testClient` itself, the two proxy tests above (an
    // environment of their own, a proxy on 127.0.0.1 or one that cannot be used), README's example (its test
    // passes the fake's URLs and the dead proxy), and the description `printingAClientOrItsKeysShowsNoKey` expects.
    let allowed = [
      "TestSupport.swift": 1, "TransportTests.swift": 2, "ReadmeExampleTests.swift": 1,
      "ClientTests.swift": 1,
    ]
    let directory = URL(filePath: #filePath).deletingLastPathComponent()
    let files = try FileManager.default.contentsOfDirectory(atPath: directory.path())
      .filter { $0.hasSuffix(".swift") }
    #expect(files.contains("TestSupport.swift"))
    for file in files {
      let source = try String(contentsOf: directory.appending(path: file), encoding: .utf8)
      let count = source.components(separatedBy: "Ecpay" + "Client(").count - 1
      #expect(
        count == allowed[file, default: 0],
        "\(file) writes the client's initializer \(count) times: make a test's client with testClient(merchantID:urls:)"
      )
    }
  }
}

@Suite struct ProxySettingsTests {
  private func url(_ text: String) throws -> URL {
    try #require(URL(string: text))
  }

  @Test func anHTTPSRequestGoesThroughHTTPSProxyAndTheUppercaseNameComesFirst() throws {
    let settings = ProxySettings(environment: ["HTTPS_PROXY": "http://proxy.example:3128"])
    #expect(
      settings.proxy(for: try url("https://payment.ecpay.com.tw/Cashier/"))
        == .endpoint(ProxyEndpoint(host: "proxy.example", port: 3128)))
    #expect(settings.proxy(for: try url("http://example.com/")) == nil)
    #expect(
      ProxySettings(environment: ["HTTP_PROXY": "http://proxy.example:3128"])
        .proxy(for: try url("http://example.com/")) == nil)
    #expect(ProxySettings(environment: [:]).proxy(for: try url("https://example.com/")) == nil)
    #expect(
      ProxySettings(environment: ["HTTPS_PROXY": "  ", "https_proxy": "lower.example"])
        .proxy(for: try url("https://example.com/"))
        == .endpoint(ProxyEndpoint(host: "lower.example", port: 80)))
    #expect(
      ProxySettings(environment: [
        "HTTPS_PROXY": "http://upper.example:1", "https_proxy": "http://lower.example",
      ])
      .proxy(for: try url("https://example.com/"))
        == .endpoint(ProxyEndpoint(host: "upper.example", port: 1)))
  }

  @Test func aLoopbackHostAndAHostNoProxyNamesAreNeverProxied() throws {
    let settings = ProxySettings(environment: [
      "HTTPS_PROXY": "http://127.0.0.1:1",
      "NO_PROXY": "internal.example, .corp.example ,,EXACT.example",
    ])
    for direct in [
      "http://127.0.0.1:8080/x", "http://localhost/x", "http://[::1]:9/x", "https://LOCALHOST/x",
      "https://internal.example/", "https://api.internal.example/", "https://corp.example/",
      "https://a.b.corp.example/", "https://exact.example/",
    ] {
      #expect(settings.proxy(for: try url(direct)) == nil, "\(direct)")
    }
    for proxied in [
      "https://payment-stage.ecpay.com.tw/", "https://notinternal.example/", "https://127.0.0.2/",
      "https://example.corp/",
    ] {
      #expect(
        settings.proxy(for: try url(proxied))
          == .endpoint(ProxyEndpoint(host: "127.0.0.1", port: 1)),
        "\(proxied)")
    }
    #expect(
      ProxySettings(environment: ["HTTPS_PROXY": "http://127.0.0.1:1", "no_proxy": "*"])
        .proxy(for: try url("https://example.com/")) == nil)
  }

  @Test func aProxyThatCannotBeUsedSaysWhyWithoutItsValue() throws {
    let refused: [(String, String)] = [
      (
        "https://proxy.example:3128",
        "HTTPS_PROXY uses an unsupported proxy scheme (only http:// is supported)"
      ),
      (
        "socks5://proxy.example",
        "HTTPS_PROXY uses an unsupported proxy scheme (only http:// is supported)"
      ),
      (
        "http://user:hunter2@proxy.example:3128",
        "HTTPS_PROXY proxy authentication is not supported"
      ),
      ("http://proxy.example:3128/path", "HTTPS_PROXY is not a valid http://host:port proxy"),
      ("http://proxy.example:3128/?q=1", "HTTPS_PROXY is not a valid http://host:port proxy"),
      ("http://", "HTTPS_PROXY is not a valid http://host:port proxy"),
      ("http://proxy.example:0", "HTTPS_PROXY has an out-of-range port"),
    ]
    for (value, reason) in refused {
      #expect(
        ProxySettings(environment: ["HTTPS_PROXY": value]).proxy(
          for: try url("https://example.com/"))
          == .invalid(reason), "\(value)")
    }
    #expect(
      ProxySettings(environment: ["HTTPS_PROXY": " http://proxy.example:3128/ "])
        .proxy(for: try url("https://example.com/"))
        == .endpoint(ProxyEndpoint(host: "proxy.example", port: 3128)))
  }
}
