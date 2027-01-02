import AsyncHTTPClient
import Foundation
import NIOCore
import NIOPosix
import NIOSSL
import Testing

@testable import Ecpay

@Suite struct TransportTests {
  @Test func aRedirectIsAnErrorAndItsTargetIsNeverAsked() async throws {
    let responder: @Sendable (Received) -> FakeAnswer = { request in
      if request.path.hasPrefix("/target") {
        return FakeAnswer(body: "nope")
      }
      return FakeAnswer(status: 302, headers: [(name: "Location", value: "/target")])
    }
    try await withFakeECPay(responding: responder) { fake in
      let payment = try paymentClient(fake.origin + "/")
      await #expect(
        throws: EcpayError.httpStatus(call: .queryTradeInfo, status: 302, body: .text(""))
      ) {
        try await payment.queryTradeInfo(merchantTradeNo: "order_1", now: fixedNow)
      }
      let invoice = try invoiceClient(fake.origin + "/")
      await #expect(throws: EcpayError.httpStatus(call: .getIssue, status: 302, body: .text(""))) {
        try await invoice.lookUpInvoice(.relateNumber("o1"), now: fixedNow)
      }
      #expect(fake.received.map(\.path) == ["/QueryTradeInfo/V5", "/GetIssue"])
    }
  }

  @Test func anAnswerOverOneMebibyteIsRefusedWhetherOrNotItsLengthIsDeclared() async throws {
    let overCap = String(repeating: "a", count: (1 << 20) + 1)
    try await withFakeECPay(answering: FakeAnswer(body: overCap)) { fake in
      let client = try paymentClient(fake.origin)
      await #expect(
        throws: EcpayError.responseTooLarge(call: .queryTradeInfo, declaredLength: 1_048_577)
      ) {
        try await client.queryTradeInfo(merchantTradeNo: "order_x", now: fixedNow)
      }
    }
    try await withFakeECPay(answering: FakeAnswer(body: overCap, delivery: .chunked)) { fake in
      let client = try paymentClient(fake.origin)
      await #expect(throws: EcpayError.responseTooLarge(call: .queryTradeInfo, declaredLength: nil))
      {
        try await client.queryTradeInfo(merchantTradeNo: "order_x", now: fixedNow)
      }
      let invoice = try invoiceClient(fake.origin)
      await #expect(throws: EcpayError.responseTooLarge(call: .getIssue, declaredLength: nil)) {
        try await invoice.lookUpInvoice(.relateNumber("o1"), now: fixedNow)
      }
    }
    #expect(
      EcpayError.responseTooLarge(call: .queryTradeInfo, declaredLength: 1_048_577).description
        == "ecpay QueryTradeInfo: the answer is 1048577 bytes long, over the 1 MiB this package reads, and no answer of ECPay's is: look to what answers at the base URL and to the proxy. The call changes nothing at ECPay, and may be made again"
    )
    #expect(
      EcpayError.responseTooLarge(call: .queryTradeInfo, declaredLength: nil).description
        == "ecpay QueryTradeInfo: the answer is over the 1 MiB this package reads, and no answer of ECPay's is: look to what answers at the base URL and to the proxy. The call changes nothing at ECPay, and may be made again"
    )
  }

  @Test func anInvoiceErrorStatusWithAnAnswerOverOneMebibyteKeepsItsStatus() async throws {
    let overCap = String(repeating: "x", count: (1 << 20) + 1)
    try await withFakeECPay(answering: FakeAnswer(status: 500, body: overCap)) { fake in
      let client = try invoiceClient(fake.origin)
      let want = EcpayError.httpStatus(
        call: .getIssue, status: 500,
        body: .unread(reason: "it is 1048577 bytes long, over the 1 MiB this package reads"))
      await #expect(throws: want) {
        try await client.lookUpInvoice(.relateNumber("o1"), now: fixedNow)
      }
      #expect(
        want.description
          == "ecpay GetIssue: the answer has HTTP status 500, where 200 was wanted, and its body could not be read: it is 1048577 bytes long, over the 1 MiB this package reads. The call changes nothing at ECPay, and may be made again. This error does not say that there is no invoice: issue and void nothing by what it leaves unsaid"
      )
    }
  }

  @Test func anAnswerOfExactlyOneMebibyteIsRead() async throws {
    let prefix = "MerchantID=2000132&MerchantTradeNo=exact_1m&TradeStatus=1&CustomField1="
    let padding = String(
      repeating: "a", count: (1 << 20) - prefix.utf8.count - "&CheckMacValue=".utf8.count - 64)
    let mac = try checkMacValueFor(
      params: [
        (name: "MerchantID", value: stageMerchantID), (name: "MerchantTradeNo", value: "exact_1m"),
        (name: "TradeStatus", value: "1"),
        (name: "CustomField1", value: padding),
      ], keys: stagePaymentKeys())
    let body = prefix + padding + "&CheckMacValue=" + mac
    #expect(body.utf8.count == 1 << 20)
    for delivery in [FakeAnswer.Delivery.contentLength, .chunked] {
      try await withFakeECPay(answering: FakeAnswer(body: body, delivery: delivery)) { fake in
        let out = try await paymentClient(fake.origin).queryTradeInfo(
          merchantTradeNo: "exact_1m", now: fixedNow)
        #expect(out.customField1?.utf8.count == padding.utf8.count)
      }
    }
  }

  @Test func aStatusOutside2xxCarriesItsBodyEvenWhenTheBodyIsNotUTF8() async throws {
    try await withFakeECPay(answering: FakeAnswer(status: 503, body: "<html>maintenance</html>")) {
      fake in
      let client = try invoiceClient(fake.origin)
      await #expect(
        throws: EcpayError.httpStatus(
          call: .issue, status: 503, body: .text("<html>maintenance</html>"))
      ) {
        try await client.issueInvoice(blankIssueInput(), now: fixedNow)
      }
    }
    let notUTF8: [UInt8] = [0x61, 0xFF, 0x62, 0xE6, 0xB8]
    try await withFakeECPay(answering: FakeAnswer(status: 500, bytes: notUTF8)) { fake in
      let invoice = try invoiceClient(fake.origin)
      await #expect(
        throws: EcpayError.httpStatus(
          call: .getIssue, status: 500, body: .text("a\u{FFFD}b\u{FFFD}"))
      ) {
        try await invoice.lookUpInvoice(.relateNumber("o1"), now: fixedNow)
      }
      let payment = try paymentClient(fake.origin)
      await #expect(
        throws: EcpayError.httpStatus(
          call: .queryTradeInfo, status: 500, body: .text("a\u{FFFD}b\u{FFFD}"))
      ) {
        try await payment.queryTradeInfo(merchantTradeNo: "order_x", now: fixedNow)
      }
    }
  }

  // It holds the sockets `makeClient` in Transport.swift chooses, and says why: with macOS's others it ends as "did not
  // answer within 5.0 seconds". On Linux it cannot fail that way.
  //
  // A host with a name that refuses, or the proxy, is known to have got nothing. A URL's address in numbers that refuses is
  // not: its error is the one that the system may also give for a connection that stood.
  @Test func aClosedPortRefusesAtOnceDirectlyAndAsTheProxyWhichItNames() async throws {
    let requests: [(client: EcpayPaymentClient, start: String, outcome: EcpayRequestOutcome)] = [
      (
        try paymentClient("http://localhost:1"),
        "no request was sent to http://localhost:1/QueryTradeInfo/V5: ", .notSent
      ),
      (
        try paymentClient("http://127.0.0.1:1"),
        "http://127.0.0.1:1/QueryTradeInfo/V5 did not answer: ", .unknown
      ),
      (
        try paymentClient(unroutableURLs.payment),
        "no request was sent to https://payment.ecpay.invalid/Cashier/QueryTradeInfo/V5: ", .notSent
      ),
    ]
    for request in requests {
      var client = request.client
      client.sender.requestBound = .seconds(5)
      let error = await #expect(throws: EcpayError.self) {
        try await client.queryTradeInfo(merchantTradeNo: "order_x", now: fixedNow)
      }
      let text = error?.description ?? ""
      #expect(text.hasPrefix("ecpay QueryTradeInfo: \(request.start)"), "\(text)")
      #expect(error?.requestOutcome == request.outcome, "\(text)")
      #expect(text.contains("Connection refused"), "\(text)")
      // the port that refused: a direct request's own URL names it, a proxied one's only the refusal's reason
      #expect(text.contains("127.0.0.1:1"), "\(text)")
    }
  }

  // The test above can fail for its sockets on macOS alone: this one refuses the same mistake on Linux.
  @Test func eachHTTPClientIsGivenNIOsOwnSockets() throws {
    let wanted = "eventLoopGroup: MultiThreadedEventLoopGroup.singleton"
    let package = testsDirectory.deletingLastPathComponent()
    var clients = 0
    for file in try sources(under: package.appending(path: "Sources")) {
      for made in file.text.components(separatedBy: "HTTPClient(").dropFirst() {
        clients += 1
        let arguments = String(made.drop { $0.isWhitespace }.prefix(wanted.count))
        #expect(
          arguments == wanted,
          "Sources/\(file.path) makes an HTTPClient without naming its sockets, whose default on macOS does not do, as makeClient in Transport.swift says: write HTTPClient(\(wanted), configuration: ...)"
        )
      }
    }
    #expect(clients == 1, "Sources/ makes its HTTP clients in Transport.swift's makeClient alone")
  }

  // The fake speaks no TLS, so that the handshake fails, as it does on a certificate that is not trusted.
  @Test func aTLSConnectionThatIsNotMadeSendsNothing() async throws {
    try await withFakeECPay(answering: FakeAnswer(status: 200)) { fake in
      let origin = fake.origin.replacingOccurrences(of: "http://", with: "https://")
      let error = await #expect(throws: EcpayError.self) {
        try await paymentClient(origin).queryTradeInfo(
          merchantTradeNo: "order_x", now: fixedNow)
      }
      #expect(error?.requestOutcome == .notSent, "\(String(describing: error))")
      #expect(fake.received.isEmpty)
    }
  }

  @Test func eachErrorOfAConnectionThatWasNotMadeSaysThatNothingWasSentAndNoOtherDoes() async {
    // NIO makes this one itself alone, where a connection by name is refused
    let refused = await #expect(throws: NIOConnectionError.self) {
      try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
        .connect(host: "127.0.0.1", port: 1).get().close()
    }
    var notMade: [any Error] = [
      HTTPClientError.connectTimeout, HTTPClientError.getConnectionFromPoolTimeout,
      HTTPClientError.httpProxyHandshakeTimeout, HTTPClientError.invalidProxyResponse,
      HTTPClientError.proxyAuthenticationRequired, HTTPClientError.tlsHandshakeTimeout,
      NIOSSLError.handshakeFailed(.noError), NIOSSLExtraError.failedToValidateHostname,
    ]
    if let refused { notMade.append(refused) }
    for error in notMade {
      #expect(
        saysNothingWasSent(error), "\(error) comes before the request goes out, and was not said to"
      )
    }
    let mayHaveComeAfter: [any Error] = [
      HTTPClientError.remoteConnectionClosed, HTTPClientError.readTimeout,
      HTTPClientError.writeTimeout, HTTPClientError.deadlineExceeded, HTTPClientError.cancelled,
      HTTPClientError.uncleanShutdown, HTTPClientError.requestStreamCancelled,
      NIOSSLError.uncleanShutdown, ChannelError.ioOnClosedChannel, ChannelError.eof,
      IOError(errnoCode: ECONNREFUSED, reason: "connect"),
      IOError(errnoCode: ECONNRESET, reason: "read"),
    ]
    for error in mayHaveComeAfter {
      #expect(
        !saysNothingWasSent(error),
        "\(error) may come after the request went out, and was said not to"
      )
    }
  }

  @Test func aConnectionThatEndsWithNoAnswerMayHaveTakenTheRequest() async throws {
    try await withFakeECPay(answering: FakeAnswer(delivery: .closeBeforeHead)) { fake in
      let error = await #expect(throws: EcpayError.self) {
        try await invoiceClient(fake.origin).issueInvoice(blankIssueInput(), now: fixedNow)
      }
      guard case .noAnswer(.issue, let reason)? = error else {
        Issue.record(
          "issueInvoice, whose connection was closed with no answer, threw \(String(describing: error)), where .noAnswer of the call .issue was wanted"
        )
        return
      }
      #expect(reason.hasPrefix("\(fake.origin)/Issue did not answer: "), "\(reason)")
      #expect(fake.received.count == 1)
    }
  }

  // AsyncHTTPClient's own timeout ends when the answer's head arrives; this is the bound over the body.
  @Test func anAnswerWhoseBodyNeverComesEndsAtTheRequestsBound() async throws {
    #expect(ecpayRequestBound == .seconds(30))
    try await withFakeECPay(answering: FakeAnswer(delivery: .stallBeforeBody)) { fake in
      let url = try #require(URL(string: fake.origin + "/QueryTradeInfo/V5"))
      let started = ContinuousClock.now
      let error = await #expect(throws: TransportError.self) {
        try await post(
          Data("a=1".utf8), contentType: "application/x-www-form-urlencoded", to: url,
          proxy: nil, within: .milliseconds(300))
      }
      guard case .noAnswer(let reason)? = error else {
        Issue.record(
          "post, answered with a head and no body, threw \(String(describing: error)), where .noAnswer at its bound of 300 ms was wanted"
        )
        return
      }
      #expect(reason == "\(fake.origin)/QueryTradeInfo/V5 did not answer within 0.3 seconds")
      #expect(ContinuousClock.now - started < .seconds(10))
    }
  }
}

@Suite struct TransportEdgeTests {
  @Test func aStatus204WithNoBodyIsNoSignedReplyAndNoEnvelope() async throws {
    try await withFakeECPay(answering: FakeAnswer(status: 204)) { fake in
      let payment = try paymentClient(fake.origin)
      await #expect(throws: EcpayError.notATradeInfoReply(body: "")) {
        try await payment.queryTradeInfo(merchantTradeNo: "order_x", now: fixedNow)
      }
      let invoice = try invoiceClient(fake.origin)
      await #expect(throws: EcpayError.notAnEnvelope(call: .getIssue, body: "")) {
        try await invoice.lookUpInvoice(.relateNumber("o1"), now: fixedNow)
      }
      #expect(fake.received.count == 2)
    }
  }

  @Test func aServerThatNeverAnswersEndsTheCallAtTheClientsBound() async throws {
    try await withFakeECPay(answering: FakeAnswer(delivery: .stallBeforeHead)) { fake in
      var payment = try paymentClient(fake.origin)
      #expect(payment.sender.requestBound == .seconds(30))
      payment.sender.requestBound = .milliseconds(300)
      var invoice = try invoiceClient(fake.origin)
      invoice.sender.requestBound = .milliseconds(300)
      let started = ContinuousClock.now
      let paymentError = await #expect(throws: EcpayError.self) {
        try await payment.queryTradeInfo(merchantTradeNo: "order_x", now: fixedNow)
      }
      let invoiceError = await #expect(throws: EcpayError.self) {
        try await invoice.lookUpInvoice(.relateNumber("o1"), now: fixedNow)
      }
      #expect(ContinuousClock.now - started < .seconds(10))
      #expect(
        paymentError
          == .noAnswer(
            call: .queryTradeInfo,
            "\(fake.origin)/QueryTradeInfo/V5 did not answer within 0.3 seconds"))
      #expect(
        invoiceError
          == .noAnswer(
            call: .getIssue, "\(fake.origin)/GetIssue did not answer within 0.3 seconds"))
    }
  }

  @Test func aBodyThatEndsWhereTheConnectionClosesIsRefusedOverOneMebibyteAndReadUnderIt()
    async throws
  {
    let overCap = FakeAnswer(
      body: String(repeating: "a", count: (1 << 20) + 1), delivery: .closeDelimited)
    try await withFakeECPay(answering: overCap) { fake in
      let client = try paymentClient(fake.origin)
      await #expect(throws: EcpayError.responseTooLarge(call: .queryTradeInfo, declaredLength: nil))
      {
        try await client.queryTradeInfo(merchantTradeNo: "order_x", now: fixedNow)
      }
    }
    let small = FakeAnswer(
      body: try signedTradeInfoReply([
        (name: "MerchantTradeNo", value: "order_x"), (name: "TradeStatus", value: "1"),
      ]), delivery: .closeDelimited)
    try await withFakeECPay(answering: small) { fake in
      let out = try await paymentClient(fake.origin).queryTradeInfo(
        merchantTradeNo: "order_x", now: fixedNow)
      #expect(out.tradeStatus == "1")
    }
  }

  @Test func aPaymentErrorStatusWithAnAnswerOverOneMebibyteKeepsItsStatus() async throws {
    let overCap = String(repeating: "x", count: (1 << 20) + 1)
    try await withFakeECPay(answering: FakeAnswer(status: 500, body: overCap)) { fake in
      let client = try paymentClient(fake.origin)
      await #expect(
        throws: EcpayError.httpStatus(
          call: .queryTradeInfo, status: 500,
          body: .unread(reason: "it is 1048577 bytes long, over the 1 MiB this package reads"))
      ) {
        try await client.queryTradeInfo(merchantTradeNo: "order_x", now: fixedNow)
      }
    }
    try await withFakeECPay(
      answering: FakeAnswer(status: 502, body: overCap, delivery: .chunked)
    ) { fake in
      let client = try paymentClient(fake.origin)
      await #expect(
        throws: EcpayError.httpStatus(
          call: .queryTradeInfo, status: 502,
          body: .unread(reason: "it is over the 1 MiB this package reads"))
      ) {
        try await client.queryTradeInfo(merchantTradeNo: "order_x", now: fixedNow)
      }
    }
  }

  @Test func aLargeErrorBodyIsKeptWholeAndPrintedCut() async throws {
    let large = String(repeating: "x", count: 100_000)
    try await withFakeECPay(answering: FakeAnswer(status: 502, body: large)) { fake in
      let client = try paymentClient(fake.origin)
      let error = await #expect(throws: EcpayError.self) {
        try await client.queryTradeInfo(merchantTradeNo: "order_x", now: fixedNow)
      }
      #expect(error == .httpStatus(call: .queryTradeInfo, status: 502, body: .text(large)))
      let text = error?.description ?? ""
      #expect(
        text
          == #"ecpay QueryTradeInfo: the answer has HTTP status 502, where 200 was wanted, and the body "\#(String(repeating: "x", count: 512))"… (100000 bytes total): look to what that names. The call changes nothing at ECPay, and may be made again"#
      )
    }
  }

  // The reason is what NIO's HTTPParserError.invalidEOFState says, as AsyncHTTPClient gives it where a connection closes
  // before the bytes its Content-Length named came.
  @Test func aBodyThatBreaksOffUnder2xxIsAnErrorThatSaysTheAnswerBrokeOffAndWhy() async throws {
    let broke = EcpayError.bodyReadFailed(
      call: .queryTradeInfo, "stream ended at an unexpected time")
    #expect(broke.requestOutcome == .unknown)
    #expect(
      broke.description
        == "ecpay QueryTradeInfo: the answer broke off: stream ended at an unexpected time. The call changes nothing at ECPay, and may be made again"
    )
    try await withFakeECPay(
      answering: FakeAnswer(body: "0123456789", delivery: .cutShort(declaring: 100))
    ) { fake in
      let payment = try paymentClient(fake.origin)
      await #expect(throws: broke) {
        try await payment.queryTradeInfo(merchantTradeNo: "order_x", now: fixedNow)
      }
      let invoice = try invoiceClient(fake.origin)
      await #expect(
        throws: EcpayError.bodyReadFailed(call: .getIssue, "stream ended at an unexpected time")
      ) {
        try await invoice.lookUpInvoice(.relateNumber("o1"), now: fixedNow)
      }
      #expect(fake.received.count == 2)
    }
  }

  @Test func aBodyThatBreaksOffUnderAStatusOutside2xxKeepsItsStatusAndSaysItsBodyWasNotRead()
    async throws
  {
    let unread = "stream ended at an unexpected time"
    try await withFakeECPay(
      answering: FakeAnswer(status: 502, body: "0123456789", delivery: .cutShort(declaring: 100))
    ) { fake in
      await #expect(
        throws: EcpayError.httpStatus(
          call: .queryTradeInfo, status: 502, body: .unread(reason: unread))
      ) {
        try await paymentClient(fake.origin).queryTradeInfo(
          merchantTradeNo: "order_x", now: fixedNow)
      }
      #expect(fake.received.count == 1)
    }
    try await withFakeECPay(
      answering: FakeAnswer(status: 500, body: "0123456789", delivery: .cutShort(declaring: 100))
    ) { fake in
      await #expect(
        throws: EcpayError.httpStatus(call: .getIssue, status: 500, body: .unread(reason: unread))
      ) {
        try await invoiceClient(fake.origin).lookUpInvoice(.relateNumber("o1"), now: fixedNow)
      }
      #expect(fake.received.count == 1)
    }
  }
}

/// Waits until the task it runs in is cancelled.
private func untilCancelled() async {
  while !Task.isCancelled {
    // it throws as soon as the task is cancelled, which the loop's condition then sees
    try? await Task.sleep(for: .seconds(60))
  }
}

/// The body of an answer whose head has come and of which no chunk ever does. It says on `asked` that a chunk is waited for,
/// and a cancellation of that wait throws what AsyncHTTPClient's own body does.
private struct BodyThatNeverComes: AsyncSequence, AsyncIteratorProtocol {
  let asked: AsyncStream<Void>.Continuation

  func makeAsyncIterator() -> Self { self }

  func next() async throws -> ByteBuffer? {
    asked.yield()
    await untilCancelled()
    throw CancellationError()
  }
}

/// A call that is cancelled ends with an error, or with the answer it already had, and never stops the program.
@Suite struct CancelledCallTests {
  private let url = URL(filePath: "/order")
  private let answer = HTTPAnswer(status: 200, body: Data("a=1".utf8))

  @Test func aCallCancelledBeforeItStartsSendsNothing() async throws {
    try await withFakeECPay(answering: FakeAnswer(status: 500)) { fake in
      let client = try invoiceClient(fake.origin)
      let call = Task {
        await untilCancelled()
        return await #expect(throws: EcpayError.self) {
          try await client.issueInvoice(blankIssueInput(), now: fixedNow)
        }
      }
      call.cancel()
      let error = try #require(await call.value)
      #expect(error == .cancelled(call: .issue, requestHandedOver: false))
      #expect(error.requestOutcome == .notSent)
      #expect(fake.received.isEmpty)
    }
  }

  @Test func aCallCancelledOnceItsRequestHasArrivedIsCancelledWithAnUnknownOutcome() async throws {
    let (arrivals, arrived) = AsyncStream.makeStream(of: Void.self)
    let answer = FakeAnswer(delivery: .stallBeforeHead)
    let responder: @Sendable (Received) -> FakeAnswer = { _ in
      arrived.yield()
      return answer
    }
    try await withFakeECPay(responding: responder) { fake in
      let client = try invoiceClient(fake.origin)
      let call = Task {
        await #expect(throws: EcpayError.self) {
          try await client.issueInvoice(blankIssueInput(), now: fixedNow)
        }
      }
      for await _ in arrivals { break }
      let cancelledAt = ContinuousClock.now
      call.cancel()
      let error = try #require(await call.value)
      #expect(ContinuousClock.now - cancelledAt < .seconds(10), "it waited for the bound of 30 s")
      #expect(error == .cancelled(call: .issue, requestHandedOver: true))
      #expect(error.requestOutcome == .unknown)
    }
  }

  // The body is given here and not sent by the fake, as nothing outside the client tells when it has read the head.
  @Test func aCallCancelledWhileItWaitsForTheAnswersBodyIsCancelledWithItsRequestHandedOver()
    async throws
  {
    let (asks, asked) = AsyncStream.makeStream(of: Void.self)
    let reading = Task { await readAnswer(status: 200, body: BodyThatNeverComes(asked: asked)) }
    for await _ in asks { break }
    reading.cancel()
    let result = await reading.value
    guard case .failure(.cancelled(requestHandedOver: true)) = result else {
      Issue.record(
        "readAnswer, cancelled while it waited for a chunk of the body, gave \(result), where the failure .cancelled(requestHandedOver: true) was wanted"
      )
      return
    }
  }

  @Test func aCallCancelledAsItsBoundPassesEndsAtTheBound() async throws {
    // the bound's end is what cancels the operation; the caller's cancellation then comes before the operation's result
    let (calls, called) = AsyncStream.makeStream(of: Task<HTTPAnswer, any Error>.self)
    let call = Task {
      try await withDeadline(.milliseconds(20), url: url) {
        await untilCancelled()
        for await call in calls {
          call.cancel()
          break
        }
        return .success(answer)
      }
    }
    called.yield(call)
    let error = await #expect(throws: TransportError.self) { try await call.value }
    guard case .noAnswer(let reason)? = error else {
      Issue.record(
        "withDeadline, cancelled once its bound of 20 ms had passed, threw \(String(describing: error)), where .noAnswer at that bound was wanted"
      )
      return
    }
    #expect(reason == "\(url.absoluteString) did not answer within 0.02 seconds")
  }

  @Test func aCallWhoseBoundsWaitIsCancelledStillHasTheResultOfItsOperation() async throws {
    let beforeItStarts = Task {
      await untilCancelled()
      return try await withDeadline(.seconds(30), url: url) { .success(answer) }
    }
    beforeItStarts.cancel()
    #expect(try await beforeItStarts.value.body == answer.body)
    let whileItWaits = Task {
      try await withDeadline(.seconds(30), url: url) {
        await untilCancelled()
        return .success(answer)
      }
    }
    whileItWaits.cancel()
    #expect(try await whileItWaits.value.body == answer.body)
  }
}

/// A host no resolver answers for (RFC 6761's `.invalid`), standing where ECPay's hosts stand in a test that
/// sends: were the proxy rule under test broken, the request would still reach nobody.
private let unroutableURLs = EcpayURLs(
  payment: "https://payment.ecpay.invalid/Cashier/",
  invoice: "https://einvoice.ecpay.invalid/B2CInvoice/")

/// The variables that name a proxy, in the order they are read: the first that is set and not blank is the one used.
private let proxyVariables = ["HTTPS_PROXY", "https_proxy", "ALL_PROXY", "all_proxy"]

/// No test reaches ECPay: these hold what keeps it so.
@Suite struct NoTestReachesECPayTests {
  @Test func everyECPayURLIsProxiedAndAnUnusableProxyIsNeverADirectConnection() throws {
    let dead = ProxySettings(environment: deadProxyEnvironment)
    for urls in [EcpayURLs.stage, .production] {
      for base in [urls.payment, urls.invoice] {
        let url = try #require(URL(string: base))
        #expect(
          try dead.proxy(for: url) == ProxyEndpoint(host: "127.0.0.1", port: 1), "\(base)")
        for variable in proxyVariables {
          let unusable = ProxySettings(environment: [variable: "socks5://127.0.0.1:1080"])
          let refusal = #expect(throws: EcpayInputError.self, "\(base)") {
            try unusable.proxy(for: url)
          }
          #expect(refusal?.description.hasPrefix("ecpay: \(variable) names a proxy") == true)
        }
      }
    }
  }

  // The reason is to be the proxy's refusal, named by its address: without the proxy the same .notSent is thrown for a
  // host no resolver answers for, which is not the dead proxy's doing.
  @Test func aClientWithTheDeadProxyReachesNoHostButALoopbackOne() async throws {
    let payment = await #expect(throws: EcpayError.self) {
      try await paymentClient(unroutableURLs.payment).queryTradeInfo(
        merchantTradeNo: "order_x", now: fixedNow)
    }
    #expect(payment?.requestOutcome == .notSent)
    #expect(
      payment?.description.hasPrefix(
        "ecpay QueryTradeInfo: no request was sent to https://payment.ecpay.invalid/Cashier/QueryTradeInfo/V5: "
      ) == true)
    #expect(
      payment?.description.contains("Connection refused") == true,
      "\(payment.map(String.init(describing:)) ?? "nil")")
    #expect(
      payment?.description.contains("127.0.0.1:1") == true,
      "\(payment.map(String.init(describing:)) ?? "nil")")
    let invoice = await #expect(throws: EcpayError.self) {
      try await invoiceClient(unroutableURLs.invoice).lookUpInvoice(
        .relateNumber("o1"), now: fixedNow)
    }
    #expect(invoice?.requestOutcome == .notSent)
    #expect(
      invoice?.description.hasPrefix(
        "ecpay GetIssue: no request was sent to https://einvoice.ecpay.invalid/B2CInvoice/GetIssue: "
      )
        == true)
    #expect(
      invoice?.description.contains("Connection refused") == true,
      "\(invoice.map(String.init(describing:)) ?? "nil")")
    #expect(
      invoice?.description.contains("127.0.0.1:1") == true,
      "\(invoice.map(String.init(describing:)) ?? "nil")")
  }

  // The proxy refuses the tunnel, and the request itself never reaches it. 407 is the answer of one that wants credentials.
  // Each client is made with the proxy variable alone, so that a client which read no environment would send directly.
  @Test(arguments: [(502, "invalidProxyResponse"), (407, "proxyAuthenticationRequired")])
  func aRequestGoesToTheProxyTheEnvironmentNamesAndIsNotSentWhereThatOpensNoTunnel(
    _ status: Int, _ reason: String
  ) async throws {
    try await withFakeECPay(answering: FakeAnswer(status: status)) { proxy in
      for variable in proxyVariables {
        let environment = [variable: proxy.origin]
        let payment = try EcpayPaymentClient(
          merchantID: stageMerchantID, keys: stagePaymentKeys(),
          url: unroutableURLs.payment, environment: environment)
        let invoice = try EcpayInvoiceClient(
          merchantID: stageMerchantID, keys: stageInvoiceKeys(),
          url: unroutableURLs.invoice, environment: environment)
        for (error, call) in [
          (
            await #expect(throws: EcpayError.self) {
              try await payment.queryTradeInfo(merchantTradeNo: "order_x", now: fixedNow)
            }, "QueryTradeInfo"
          ),
          (
            await #expect(throws: EcpayError.self) {
              try await invoice.lookUpInvoice(.relateNumber("o1"), now: fixedNow)
            }, "GetIssue"
          ),
        ] {
          #expect(error?.requestOutcome == .notSent, "\(String(describing: error))")
          #expect(error?.description.contains(reason) == true, "\(String(describing: error))")
          #expect(
            error?.description.hasPrefix("ecpay \(call): no request was sent to ") == true,
            "\(String(describing: error))")
        }
      }
      #expect(
        proxy.received.map(\.method) == Array(repeating: "CONNECT", count: 2 * proxyVariables.count)
      )
      #expect(
        proxy.received.map(\.path)
          == proxyVariables.flatMap { _ in
            ["payment.ecpay.invalid:443", "einvoice.ecpay.invalid:443"]
          })
    }
  }

  /// What making each of the two clients throws, with `environment` and the base URLs `urls`: nil where one is made.
  private func refusals(
    of urls: EcpayURLs, environment: [String: String]
  ) throws -> [EcpayInputError?] {
    let paymentKeys = try stagePaymentKeys()
    let invoiceKeys = try stageInvoiceKeys()
    func refusal(_ make: () throws(EcpayInputError) -> Void) -> EcpayInputError? {
      do {
        try make()
        return nil
      } catch {
        return error
      }
    }
    return [
      refusal { () throws(EcpayInputError) in
        _ = try EcpayPaymentClient(
          merchantID: stageMerchantID, keys: paymentKeys, url: urls.payment,
          environment: environment)
      },
      refusal { () throws(EcpayInputError) in
        _ = try EcpayInvoiceClient(
          merchantID: stageMerchantID, keys: invoiceKeys, url: urls.invoice,
          environment: environment)
      },
    ]
  }

  @Test func noClientIsMadeWithAProxyVariableThatCannotBeUsedForItsHost() throws {
    for variable in proxyVariables {
      let environment = [variable: "socks5://user:hunter2@127.0.0.1:1080"]
      let instead =
        variable.lowercased() == "all_proxy"
        ? ". HTTPS_PROXY, where it is set, is read in its place" : ""
      let want = ["payment.ecpay.invalid", "einvoice.ecpay.invalid"].map {
        EcpayInputError(
          "\(variable) names a proxy by a scheme other than http://, and nothing is sent to \"\($0)\" past it: write it as http://host:port with no credentials, or name the host in NO_PROXY where it needs no proxy\(instead)"
        )
      }
      #expect(try refusals(of: unroutableURLs, environment: environment) == want, "\(variable)")
      // a host that no proxy is used for does not need one that can be used
      for origin in ["http://127.0.0.1:1", "http://localhost:1", "https://[::1]:1"] {
        let loopback = EcpayURLs.custom(origin: origin)
        #expect(
          try refusals(of: loopback, environment: environment) == [nil, nil],
          "\(variable) \(origin)")
      }
      let named = environment.merging(["NO_PROXY": "ecpay.invalid"]) { $1 }
      #expect(try refusals(of: unroutableURLs, environment: named) == [nil, nil], "\(variable)")
    }
  }

  // A unit test that sends names the fake's origin or `unroutableURLs`; ECPay's URLs appear only where a test
  // signs, prints or reads one, or outside the tests of a file none of whose tests or helpers sends.
  @Test func noTestThatSendsNamesECPaysHosts() throws {
    for file in try sources(under: testsDirectory.appending(path: "EcpayTests")) {
      #expect(unitTestFaults(path: file.path, text: file.text) == [])
    }
  }

  // Each text is cut in two, so that the scan above does not read it as this test's own.
  @Test func theScanKnowsEveryCallThatSendsAndEverySpellingOfAnECPayHost() {
    for call in [
      "client.queryTrade" + "Info(merchantTradeNo: x", "client.lookUp" + "Invoice(.relateNumber(x)",
      "client.issue" + "Invoice(input", "client.void" + "Invoice(\n  input",
      "sender.se" + "nd(call: .getIssue", "client.callInvoice" + "API(", "await po" + "st(body",
      "await\n  po" + "st(body", "Ecpay.po" + "st(body", "await an" + "swerToCallback(client: c",
      "await invo" + "icePaidTrade(clients: c",
    ] {
      #expect(sendsARequest(call), "\(call)")
    }
    for other in ["stagePo" + "st(body", "Issue.record(x)"] {
      #expect(!sendsARequest(other), "\(other)")
    }
    for host in [
      "EcpayURLs.st" + "age", "urls: .prod" + "uction",
      "https://payment.ecpay" + ".com.tw/Cashier/",
      "https://payment.ecpay" + ".com.tw", "HTTPS://PAYMENT.ECPAY" + ".COM.TW/",
    ] {
      #expect(namesAnECPayHost(host), "\(host)")
    }
    #expect(!namesAnECPayHost("https://payment.ecpay.invalid/Cashier/"))
  }

  // Each text is cut in two, so that `noTestThatSendsNamesECPaysHosts` does not read it as this test's own.
  @Test func aHostNamedByATestThatSendsOrOutsideTheTestsOfAFileThatSendsIsRefused() {
    let production = "EcpayURLs.pr" + "oduction"
    let sends = """
      @Suite struct S {
        @Test func t() async throws {
          _ = try await paymentClient(origin).queryTradeInfo(merchantTradeNo: "x", now: fixedNow)
        }
      }
      """
    let signs = """
      @Suite struct S {
        @Test func t() throws {
          _ = try stagePaymentKeys().checkMacValue([], encryptType: .sha256)
        }
      }
      """
    for outside in [
      "private let urls = HOST\n",
      "let urls = EcpayURLs.st" + "age\n",
      "let origin = \"https://payment.ecpay" + ".com.tw/Cashier/\"\n",
      "private func origin() -> String { HOST.payment }\n",
    ] {
      let named = outside.replacingOccurrences(of: "HOST", with: production)
      #expect(!unitTestFaults(path: "New.swift", text: named + sends).isEmpty, "\(named)")
      // where nothing of the file sends, a host outside its tests reaches nobody
      #expect(unitTestFaults(path: "New.swift", text: named + signs) == [], "\(named)")
      // nor does one in a comment
      #expect(unitTestFaults(path: "New.swift", text: "// HOST\n" + sends) == [], "\(named)")
    }
    let inATest = """
      @Suite struct S {
        @Test func t() async throws {
          _ = try await paymentClient(HOST.payment).queryTradeInfo(merchantTradeNo: "x", now: fixedNow)
        }
      }
      """
    #expect(
      !unitTestFaults(
        path: "New.swift", text: inATest.replacingOccurrences(of: "HOST", with: production)
      ).isEmpty)
    // a test declared with arguments ends at the brace of its func's line, not at one within it
    let withArguments = """
      @Suite struct S {
        @Test(arguments: ["a", "b"])
        func t(_ x: String) async throws {
          if x.isEmpty {
            #expect(HOST.payment.hasPrefix("https://"))
          }
          _ = try await paymentClient(HOST.payment).queryTradeInfo(merchantTradeNo: x, now: fixedNow)
        }
      }
      """
    #expect(
      unitTestFaults(
        path: "New.swift", text: withArguments.replacingOccurrences(of: "HOST", with: production)
      )
        == [
          "New.swift t sends a request and names ECPay's hosts: send to the fake's origin or to unroutableURLs"
        ])
    // a host outside the tests is refused once a test of the file sends, by its name, where the test that names it sends
    // nothing
    let signsWithArguments =
      "private let urls = HOST\n" + """
        @Suite struct S {
          @Test(arguments: ["a", "b"])
          func t(_ x: String) throws {
            if x.isEmpty {
              #expect(HOST.payment.hasPrefix("https://"))
              return
            }
            _ = try stagePaymentKeys().checkMacValue([], encryptType: .sha256)
          }
        }
        """
    #expect(
      unitTestFaults(
        path: "New.swift",
        text: signsWithArguments.replacingOccurrences(of: "HOST", with: production))
        == [])
    let alsoSending =
      signsWithArguments + """
        @Suite struct S2 {
          @Test func s() async throws {
            _ = try await paymentClient(urls.payment).queryTradeInfo(merchantTradeNo: "x", now: fixedNow)
          }
        }
        """
    let faults = unitTestFaults(
      path: "New.swift", text: alsoSending.replacingOccurrences(of: "HOST", with: production))
    #expect(
      faults == [
        "New.swift names ECPay's hosts outside its tests, where a test sends a request: a constant or helper holds an ECPay URL only in a file none of whose tests send; send to the fake's origin or to unroutableURLs"
      ],
      "\(faults)")
  }

  // README's example makes both clients itself, with the environment and URLs it is given. No other file calls it, and each
  // call of its own file gives it the dead proxy and a URL that reaches the fake or nobody.
  @Test func theReadmesExampleIsCalledByItsOwnTestsAloneWithTheDeadProxyAndAFakeOrUnroutableURL()
    throws
  {
    let files = try sources(under: testsDirectory.appending(path: "EcpayTests"))
    let makeClients = "make" + "Clients"
    for (written, name) in [
      (makeClients + "(", makeClients), ("answerTo" + "Callback(", "answerTo" + "Callback"),
      ("invoice" + "PaidTrade(", "invoice" + "PaidTrade"),
    ] {
      let writers = files.filter { $0.text.contains(written) }.map(\.path)
      #expect(
        writers == ["ReadmeExampleTests.swift"],
        "\(name) is written in \(writers): README's example is called by ReadmeExampleTests.swift alone, which gives it the dead proxy; make a client with paymentClient(_:) or invoiceClient(_:)"
      )
    }
    let readme = try #require(files.first { $0.path == "ReadmeExampleTests.swift" })
    // the server's environment is the dead proxy's with the merchant and keys beside them: nothing of it names a proxy
    let definition = readme.text.components(
      separatedBy: "private let serverEnvironment = deadProxyEnvironment.merging([")
    #expect(
      definition.count == 2,
      "ReadmeExampleTests.swift no longer makes serverEnvironment of deadProxyEnvironment")
    let merged = definition.last?.components(separatedBy: ") { $1 }").first ?? ""
    for variable in proxyVariables + ["NO_PROXY", "no_proxy"] {
      #expect(
        !merged.contains(variable),
        "serverEnvironment names \(variable): it is the dead proxy's, with the merchant and keys beside them"
      )
    }
    let calls = arguments(of: makeClients + "(", in: readme.text)
    #expect(calls.count == 5, "\(calls)")
    for call in calls {
      let sides = call.components(separatedBy: "environment: ")
      #expect(
        sides.count == 2,
        "\(makeClients)(\(call)) does not name urls: before environment: once each")
      let urls = (sides.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines).dropFirst(
        "urls: ".count
      )
      .trimmingCharacters(in: CharacterSet(charactersIn: ", \n"))
      let environment = sides.last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      #expect(
        isAFakeOrUnroutableOrigin(String(urls)),
        "\(makeClients)(\(call)) is given \(urls) as its URLs: give .custom(origin: fake.origin), or a literal origin of a loopback host or under .invalid"
      )
      #expect(
        ["serverEnvironment", "deadProxyEnvironment"].contains { environment.hasPrefix($0) },
        "\(makeClients)(\(call)) is given \(environment) as its environment: give serverEnvironment or deadProxyEnvironment, which name the dead proxy"
      )
    }
  }

  // What makes a request without a client of TestSupport's: `EcpaySender`, which reads the environment as the clients do, and
  // the transport's `post`. The one call of it is to the fake's origin, with no proxy.
  @Test func theTestsMakeEachClientWithTheDeadProxyAndSendThroughOne() throws {
    // Where the unit tests may write a client's initializer: `paymentClient` and `invoiceClient` themselves, the two
    // proxy tests above (an environment of their own: a proxy on 127.0.0.1, or one that cannot be used, with which a client is
    // made and sends nothing), README's example
    // (its test passes the fake's URLs and the dead proxy), the descriptions that `printingAClientOrItsKeysShowsNoKey`
    // expects, and the two closures of `eachFunctionThrowsTheOneTypeOfItsErrors`, which are never run.
    let allowed = [
      "TestSupport.swift": 2, "TransportTests.swift": 4, "ReadmeExampleTests.swift": 2,
      "ClientTests.swift": 4,
    ]
    let files = try sources(under: testsDirectory.appending(path: "EcpayTests"))
    #expect(files.contains { $0.path == "TestSupport.swift" })
    for file in files {
      let count = file.text.matches(of: #/Ecpay(Payment|Invoice)Client\(/#).count
      #expect(
        count == allowed[file.path, default: 0],
        "\(file.path) writes the client's initializer \(count) times: make a test's client with paymentClient(_:) or invoiceClient(_:)"
      )
      let spellsInit = file.text.contains(#/Client\.init/#)
      #expect(!spellsInit, "\(file.path) spells the client's initializer another way")
      let senders = file.text.matches(of: #/EcpaySender\(/#).count
      #expect(
        senders == 0,
        "\(file.path) makes an EcpaySender \(senders) times, reading an environment of the test's own: make a client with paymentClient(_:) or invoiceClient(_:), which give it the dead proxy"
      )
      let transportCalls = file.text.matches(of: #/\bpost\(/#.wordBoundaryKind(.simple)).count
      #expect(
        transportCalls == (file.path == "TransportTests.swift" ? 1 : 0),
        "\(file.path) calls post \(transportCalls) times, each with a proxy of the test's own: send with a client of paymentClient(_:) or invoiceClient(_:), or, where the transport itself is the subject, account the call here and give it the fake's origin"
      )
    }
  }

  // `EcpayStageTests` is the one target that sends to ECPay: to the stage hosts, as the merchants ECPay publishes
  // for them. Its clients, keys and its one call of the transport are in StageSupport.swift alone.
  @Test func theStageTestsReachOnlyTheStageHostsAsThePublishedMerchants() throws {
    #expect(
      try FileManager.default.contentsOfDirectory(atPath: testsDirectory.path()).sorted()
        == ["EcpayStageTests", "EcpayTests"],
      "a new test target: no test of it may send to ECPay")
    let manifest = try String(
      contentsOf: testsDirectory.deletingLastPathComponent().appending(path: "Package.swift"),
      encoding: .utf8)
    func count(_ text: String, in source: String) -> Int {
      source.components(separatedBy: text).count - 1
    }
    let testTargets = count(".test" + "Target(", in: manifest)
    let namesAPath = manifest.contains("path" + ":")
    #expect(testTargets == 2)
    #expect(!namesAPath, "a target outside Tests/ is one these scans do not read")

    let files = try sources(under: testsDirectory.appending(path: "EcpayStageTests"))
    #expect(files.contains { $0.path == "StageSupport.swift" })
    for file in files {
      #expect(stageFaults(path: file.path, text: file.text) == [])
    }
    let support = files.first { $0.path == "StageSupport.swift" }?.text ?? ""
    var credentials: Set<String> = []
    for label in ["merchant" + "ID: \"", "key: \"", "iv: \""] {
      for value in support.components(separatedBy: label).dropFirst() {
        credentials.insert(String(value.prefix { $0 != "\"" }))
      }
    }
    #expect(
      credentials == [
        sampleMerchantID, samplePaymentKey, samplePaymentIV, stageMerchantID, stagePaymentKey,
        stagePaymentIV, stageInvoiceKey, stageInvoiceIV,
      ], "a stage test signs only as ECPay's published stage merchants")
  }

  // A review of the code runs with no way to the hosts that one-gate.json names. Every URL that the package has as a text of
  // its own is one that it sends to; ECPay's documents are linked in comments alone, and stay readable.
  @Test func oneGateClosesToReviewsEachHostThatThePackageSendsTo() throws {
    let package = testsDirectory.deletingLastPathComponent()
    var sentTo: Set<String> = []
    for file in try sources(under: package.appending(path: "Sources")) {
      for url in file.text.matches(of: #/"https://([^/"\\]+)/#) { sentTo.insert(String(url.1)) }
    }
    for urls in [EcpayURLs.stage, .production] {
      for base in [urls.payment, urls.invoice] {
        let host = try #require(URL(string: base)?.host)
        try #require(sentTo.contains(host), "the scan of Sources did not find \(host) of EcpayURLs")
      }
    }
    let key = "hosts-closed-to-reviews"
    let settings = try parseJSON(
      String(contentsOf: package.appending(path: "one-gate.json"), encoding: .utf8).utf8)
    let wanted = JSONValue.array(sentTo.sorted().map { .string($0) })
    var closed: Set<String> = []
    if case .array(let hosts)? = settings.member(key) {
      for case .string(let host) in hosts { closed.insert(host) }
    }
    #expect(
      closed == sentTo,
      "one-gate.json closes \(closed.sorted()) to reviews, where the hosts that Sources sends to were wanted: write \"\(key)\": \(text(wanted)) at its top level"
    )
  }

  // A step that OneGate ends while an invoice stands at ECPay leaves it there. The numbers are read from the text of
  // StageSupport.swift, as this target cannot import the one of the stage tests.
  @Test func oneGateGivesEachStageStepMoreTimeThanItsRequestsMayTake() throws {
    let support = try String(
      contentsOf: testsDirectory.appending(path: "EcpayStageTests/StageSupport.swift"),
      encoding: .utf8)
    func number(_ pattern: Regex<(Substring, Substring)>, writtenAs line: String) throws -> Int64 {
      let found = support.matches(of: pattern)
      try #require(
        found.count == 1,
        "StageSupport.swift has \(found.count) lines `\(line)`, where one was wanted: write it so, or change what this test reads"
      )
      return try #require(Int64(found[0].1))
    }
    let ofARun = try number(
      #/(?m)^let stageMaxRunRequests = (\d+)$/#, writtenAs: "let stageMaxRunRequests = <number>")
    let ofATest = try number(
      #/(?m)^let stageMaxSingleTestRequests = (\d+)$/#,
      writtenAs: "let stageMaxSingleTestRequests = <number>")
    let seconds = try number(
      #/(?m)^let stageRequestBound = Duration\.seconds\((\d+)\)$/#,
      writtenAs: "let stageRequestBound = Duration.seconds(<number>)")
    // StageCertificateTests asks for one trade as each of the two published merchants.
    let ofTheCertificate: Int64 = 2

    let settings = try parseJSON(
      String(
        contentsOf: testsDirectory.deletingLastPathComponent().appending(path: "one-gate.json"),
        encoding: .utf8
      ).utf8)
    var steps: [JSONValue] = []
    if case .array(let parts)? = settings.member("parts") {
      for part in parts {
        if case .array(let some)? = part.member("steps") { steps += some }
      }
    }
    // Every step that runs the stage tests sends to ECPay, and OneGate ends it at its bounds: a new one is read below before
    // it runs, with how many requests it may make.
    let checked: Set<String> = ["stage", "stage-certificate"]
    for step in steps {
      var targets: [String] = []
      if case .array(let named)? = step.member("swift-test")?.member("targets") {
        for case .string(let target) in named { targets.append(target) }
      }
      guard targets.contains("EcpayStageTests") else { continue }
      let name = step.member("step")
      #expect(
        checked.contains { name == .string($0) },
        "one-gate.json has the step \(name.map(text) ?? "nil"), which runs EcpayStageTests and whose bounds this test does not read: add it to \"checked\" here with the requests it may make, as a step OneGate ends while an invoice stands leaves it there"
      )
    }
    for (name, key, requests) in [
      ("stage", "stops-after", ofARun), ("stage", "stops-when-silent", ofATest),
      ("stage-certificate", "stops-after", ofTheCertificate),
      ("stage-certificate", "stops-when-silent", ofTheCertificate),
    ] {
      let step = try #require(
        steps.first { $0.member("step") == .string(name) },
        "one-gate.json has no step \"\(name)\", whose bounds this test reads: name it here as it is named there"
      )
      var bound: Int64?
      if case .number(let number)? = step.member(key) { bound = number.int64 }
      let taken = requests * seconds
      #expect(
        bound.map { $0 > taken } == true,
        "one-gate.json gives the step \"\(name)\" \"\(key)\": \(bound.map(String.init) ?? "no whole number"), where more than \(taken) was wanted, as its \(requests) requests of \(seconds) s each may take that long: write a larger number there"
      )
    }
  }

  // Each text is cut in two, so that `noTestThatSendsNamesECPaysHosts` does not read it as this test's own.
  @Test func aStageFileThatNamesAHostOrCallsTheTransportItselfIsRefused() {
    for fault in [
      "https://payment.ecpay" + ".com.tw/", "HTTPS://PAYMENT.ECPAY" + ".COM.TW/",
      "HTTPS://other.example/", "HTTP" + "://other.example/", "EcpayURLs.prod" + "uction",
      "EcpayURLs.cust" + "om(origin: x)", "await po" + "st(body", "await\n  po" + "st(body",
      "Ecpay.po" + "st(body", "sender.se" + "nd(call: .getIssue", "client.callInvoice" + "API(",
      "EcpayPayment" + "Client(merchantID: x", "EcpayInvoice" + "Client(merchantID: x",
      "make(url" + ": x)",
    ] {
      #expect(!stageFaults(path: "NewTests.swift", text: fault).isEmpty, "\(fault)")
    }
    let clean = "try await stagePo" + "st(form, to: url) // https://example.com/ecpay/return"
    #expect(stageFaults(path: "NewTests.swift", text: clean) == [])
  }
}

/// Whether `text` calls the transport or a method of the client, or a function of README's example, that sends a request.
private func sendsARequest(_ text: String) -> Bool {
  let call =
    #"\b(queryTradeInfo|lookUpInvoice|issueInvoice|voidInvoice|send|callInvoiceAPI|post|answerToCallback|invoicePaidTrade)\("#
  return text.range(of: call, options: .regularExpression) != nil
}

private func namesAnECPayHost(_ text: String) -> Bool {
  [".st" + "age", ".prod" + "uction", ".ecpay" + ".com"].contains { text.lowercased().contains($0) }
}

/// What the text of a file of `EcpayTests` writes that could send to ECPay: a test that sends a request and names ECPay's
/// hosts, and a host named outside the tests of a file where a test or a helper sends, which a test may use as its URL.
private func unitTestFaults(path: String, text: String) -> [String] {
  let (tests, outside) = testsAndWhatStandsOutsideThem(text)
  var faults: [String] = []
  for test in tests where sendsARequest(test.text) && namesAnECPayHost(test.text) {
    faults.append(
      "\(path) \(test.name) sends a request and names ECPay's hosts: send to the fake's origin or to unroutableURLs"
    )
  }
  let sendsOutside = sendsARequest(outside)
  if namesAnECPayHost(outside), sendsOutside || tests.contains(where: { sendsARequest($0.text) }) {
    faults.append(
      "\(path) names ECPay's hosts outside its tests, where \(sendsOutside ? "a helper" : "a test") sends a request: a constant or helper holds an ECPay URL only in a file none of whose tests send; send to the fake's origin or to unroutableURLs"
    )
  }
  return faults
}

/// The tests of `text`, a file of this target, each from its `@Test` to the end of its body, and what stands outside them
/// all. A test's body ends at the first line after it that closes at the indentation of its `@Test`, as swift-format lays
/// each out. A line that begins with `//` names nothing to a client, and is left out of both. The example of README.md,
/// between its two markers, stands in no part: `theReadmeShowsTheExampleThatIsTested` holds it equal to README's, and
/// `theReadmesExampleIsCalledByItsOwnTestsAloneWithTheDeadProxyAndAFakeOrUnroutableURL` holds what its tests give it.
private func testsAndWhatStandsOutsideThem(_ text: String) -> (
  tests: [(name: String, text: String)], outside: String
) {
  let lines = text.components(separatedBy: "\n")
  var tests: [(name: String, text: String)] = []
  var outside: [String] = []
  var inReadmeExample = false
  var index = 0
  while index < lines.count {
    let line = lines[index]
    let trimmed = line.drop(while: { $0 == " " })
    if trimmed == "// README example " + "begin" { inReadmeExample = true }
    if inReadmeExample {
      if trimmed == "// README example " + "end" { inReadmeExample = false }
      index += 1
      continue
    }
    guard trimmed.hasPrefix("@Te" + "st") else {
      if !trimmed.hasPrefix("//") { outside.append(line) }
      index += 1
      continue
    }
    let start = index
    let closing = String(repeating: " ", count: line.prefix { $0 == " " }.count) + "}"
    index += 1
    while index < lines.count, lines[index] != closing { index += 1 }
    let body = lines[start..<min(index, lines.count)].filter {
      !$0.drop(while: { $0 == " " }).hasPrefix("//")
    }
    let declaration = body.first { $0.contains("func ") } ?? ""
    let name =
      declaration.components(separatedBy: "func ").dropFirst().first?.prefix { $0 != "(" } ?? ""
    tests.append((name: String(name), text: body.joined(separator: "\n")))
    index += 1
  }
  return (tests: tests, outside: outside.joined(separator: "\n"))
}

/// The text between the parentheses of each call of `call` in `text`, `call` being a name with its opening parenthesis; a
/// declaration of that name is no call.
private func arguments(of call: String, in text: String) -> [String] {
  var found: [String] = []
  var rest = text[...]
  while let range = rest.range(of: call) {
    guard !rest[..<range.lowerBound].hasSuffix("func ") else {
      rest = rest[range.upperBound...]
      continue
    }
    var depth = 1
    var index = range.upperBound
    var argument = ""
    while index < rest.endIndex, depth > 0 {
      switch rest[index] {
      case "(": depth += 1
      case ")": depth -= 1
      default: break
      }
      if depth > 0 { argument.append(rest[index]) }
      index = rest.index(after: index)
    }
    found.append(argument)
    rest = rest[index...]
  }
  return found
}

/// Whether `urls` is `.custom(origin:)` of the fake's origin, or of a literal one that is a loopback host's or under `.invalid`.
private func isAFakeOrUnroutableOrigin(_ urls: String) -> Bool {
  guard urls.hasPrefix(".custom(origin: "), urls.hasSuffix(")") else { return false }
  let origin = String(urls.dropFirst(".custom(origin: ".count).dropLast())
  if origin == "fake.origin" { return true }
  guard origin.hasPrefix("\""), origin.hasSuffix("\""),
    let host = URL(string: String(origin.dropFirst().dropLast()))?.host
  else { return false }
  return ["127.0.0.1", "localhost", "[::1]", "::1"].contains(host) || host.hasSuffix(".invalid")
}

/// What the text of a file of `EcpayStageTests` writes that it may not: a host or URLs of its own in any file, and
/// a client, a key or a call of the transport in any but StageSupport.swift.
private func stageFaults(path: String, text: String) -> [String] {
  func count(_ part: String) -> Int { text.components(separatedBy: part).count - 1 }
  let lowercased = text.lowercased()
  var faults: [String] = []
  for never in [
    ".prod" + "uction", "ecpay" + ".com", "cust" + "om(", "ecpay" + "urls(", "http" + "://",
    ".in" + "it(", ".payment" + " =", ".invoice" + " =",
  ] where lowercased.contains(never) {
    faults.append(
      "\(path) writes \(never) in some letter case: a stage test names no host and makes no URLs of its own"
    )
  }
  for address in lowercased.components(separatedBy: "https" + "://").dropFirst()
  where !address.hasPrefix("example.com/") {
    faults.append("\(path) writes an https URL that is not a field's example.com value")
  }
  if count("url" + ":") != count("url: EcpayURLs.st" + "age") {
    faults.append("\(path) makes a client with a URL other than a stage one")
  }
  for internalCall in [".se" + "nd(", "callInvoice" + "API("]
  where text.contains(internalCall) {
    faults.append(
      "\(path) calls \(internalCall): a stage test sends with the client's public methods or stagePost"
    )
  }
  let supportOnly = [
    "EcpayPayment" + "Client(": 1, "EcpayInvoice" + "Client(": 1, "EcpayPayment" + "Keys(": 2,
    "EcpayInvoice" + "Keys(": 2, "url: EcpayURLs.st" + "age": 2, "merchant" + "ID: \"": 3,
    "key: \"": 4,
    "iv: \"": 4,
  ]
  var written = supportOnly.map { (part: $0.key, times: count($0.key), allowed: $0.value) }
  let transportCalls = text.matches(of: #/\bpost\(/#.wordBoundaryKind(.simple)).count
  written.append((part: "po" + "st(", times: transportCalls, allowed: 1))
  for (part, times, allowed) in written
  where times != (path == "StageSupport.swift" ? allowed : 0) {
    faults.append(
      "\(path) writes \(part) \(times) times: clients, keys and the transport call are StageSupport.swift's"
    )
  }
  return faults
}

private let testsDirectory = URL(filePath: #filePath).deletingLastPathComponent()
  .deletingLastPathComponent()

/// Every .swift file under `directory` with its path from there: SwiftPM compiles a target's subfolders too.
private func sources(under directory: URL) throws -> [(path: String, text: String)] {
  try FileManager.default.subpathsOfDirectory(atPath: directory.path())
    .filter { $0.hasSuffix(".swift") }.sorted()
    .map { path in
      (path: path, text: try String(contentsOf: directory.appending(path: path), encoding: .utf8))
    }
}

@Suite struct ProxySettingsTests {
  private func url(_ text: String) throws -> URL {
    try #require(URL(string: text))
  }

  @Test func anHTTPSRequestGoesThroughHTTPSProxyAndTheUppercaseNameComesFirst() throws {
    let settings = ProxySettings(environment: ["HTTPS_PROXY": "http://proxy.example:3128"])
    #expect(
      try settings.proxy(for: try url("https://payment.ecpay.com.tw/Cashier/"))
        == ProxyEndpoint(host: "proxy.example", port: 3128))
    #expect(try settings.proxy(for: try url("http://example.com/")) == nil)
    #expect(
      try ProxySettings(environment: ["HTTP_PROXY": "http://proxy.example:3128"])
        .proxy(for: try url("http://example.com/")) == nil)
    #expect(try ProxySettings(environment: [:]).proxy(for: try url("https://example.com/")) == nil)
    #expect(
      try ProxySettings(environment: ["HTTPS_PROXY": "  ", "https_proxy": "lower.example"])
        .proxy(for: try url("https://example.com/"))
        == ProxyEndpoint(host: "lower.example", port: 80))
    #expect(
      try ProxySettings(environment: [
        "HTTPS_PROXY": "http://upper.example:1", "https_proxy": "http://lower.example",
      ])
      .proxy(for: try url("https://example.com/"))
        == ProxyEndpoint(host: "upper.example", port: 1))
  }

  @Test func allProxyIsReadWhereHTTPSProxyIsNotSetUnderTheSameRules() throws {
    let request = try url("https://payment.ecpay.com.tw/Cashier/")
    // each variable in its turn, once all before it are gone or blank
    for blank in [nil, "", "  "] as [String?] {
      for (index, variable) in proxyVariables.enumerated() {
        var environment: [String: String] = [:]
        for earlier in proxyVariables[..<index] { environment[earlier] = blank }
        for set in proxyVariables[index...] { environment[set] = "http://\(set).example:3128" }
        #expect(
          try ProxySettings(environment: environment).proxy(for: request)
            == ProxyEndpoint(host: "\(variable).example", port: 3128),
          "\(environment)")
      }
    }
    // an HTTPS_PROXY that is set and cannot be used is an error, and is not passed over for ALL_PROXY
    #expect(throws: EcpayInputError.self) {
      try ProxySettings(environment: [
        "HTTPS_PROXY": "socks5://proxy.example", "ALL_PROXY": "http://proxy.example:3128",
      ]).proxy(for: request)
    }
    for noProxy in ["NO_PROXY", "no_proxy"] {
      #expect(
        try ProxySettings(environment: [
          "ALL_PROXY": "http://proxy.example:3128", noProxy: "ecpay.com.tw",
        ]).proxy(for: request) == nil)
    }
    let all = ProxySettings(environment: ["ALL_PROXY": "http://proxy.example:3128"])
    #expect(try all.proxy(for: try url("http://127.0.0.1:8080/")) == nil)
    #expect(try all.proxy(for: try url("https://localhost/")) == nil)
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
      #expect(try settings.proxy(for: try url(direct)) == nil, "\(direct)")
    }
    for proxied in [
      "https://payment-stage.ecpay.com.tw/", "https://notinternal.example/", "https://127.0.0.2/",
      "https://example.corp/",
    ] {
      #expect(
        try settings.proxy(for: try url(proxied))
          == ProxyEndpoint(host: "127.0.0.1", port: 1),
        "\(proxied)")
    }
    #expect(
      try ProxySettings(environment: ["HTTPS_PROXY": "http://127.0.0.1:1", "no_proxy": "*"])
        .proxy(for: try url("https://example.com/")) == nil)
  }

  // The name resolver and `URL.host` take an IPv6 address without the brackets a URL writes it in.
  @Test func anIPv6AddressIsReadWithItsBracketsOrWithoutThem() throws {
    for value in ["http://[2001:db8::1]:3128", "[2001:DB8::1]:3128"] {
      let endpoint = try #require(
        try ProxySettings(environment: ["HTTPS_PROXY": value])
          .proxy(for: try url("https://example.com/")), "\(value)")
      #expect(endpoint.host.lowercased() == "2001:db8::1", "\(value)")
      #expect(endpoint.port == 3128, "\(value)")
    }
    for entry in ["2001:db8::1", "[2001:db8::1]", "[2001:DB8::1]"] {
      let settings = ProxySettings(environment: [
        "HTTPS_PROXY": "http://127.0.0.1:1", "NO_PROXY": entry,
      ])
      #expect(try settings.proxy(for: try url("https://[2001:db8::1]/")) == nil, "\(entry)")
      #expect(try settings.proxy(for: try url("https://[2001:db8::2]/")) != nil, "\(entry)")
    }
  }

  @Test func aNoProxyEntryOfOneDotNamesNoHost() throws {
    let settings = ProxySettings(environment: [
      "HTTPS_PROXY": "http://127.0.0.1:1", "NO_PROXY": ".",
    ])
    // the dot at the end is the root a full domain name ends with
    for host in ["https://example.com./", "https://example.com/"] {
      #expect(
        try settings.proxy(for: try url(host))
          == ProxyEndpoint(host: "127.0.0.1", port: 1), "\(host)")
    }
  }

  @Test func aProxyThatCannotBeUsedSaysWhyWithoutItsValue() throws {
    let refused: [(value: String, reason: String)] = [
      ("https://proxy.example:3128", "names a proxy by a scheme other than http://"),
      ("socks5://proxy.example", "names a proxy by a scheme other than http://"),
      (
        "http://user:hunter2@proxy.example:3128",
        "has credentials for the proxy, which this package does not send"
      ),
      ("http://proxy.example:3128/path", "is no http://host:port"),
      ("http://proxy.example:3128/?q=1", "is no http://host:port"),
      ("http://", "is no http://host:port"),
      ("http://proxy.example:0", "has a port outside 1 to 65535"),
      ("http://proxy.example:65536", "has a port outside 1 to 65535"),
      // longer than an Int, which `URLComponents.port` gives as nil
      ("http://proxy.example:99999999999999999999", "has a port outside 1 to 65535"),
    ]
    for (value, reason) in refused {
      for variable in proxyVariables {
        let error = try #require(throws: EcpayInputError.self, "\(value)") {
          try ProxySettings(environment: [variable: value]).proxy(
            for: try url("https://example.com/"))
        }
        #expect(
          error.description.hasPrefix(
            "ecpay: \(variable) \(reason), and nothing is sent to \"example.com\" past it: "),
          "\(error)")
        #expect(!error.description.contains("hunter2"))
      }
    }
    #expect(
      try ProxySettings(environment: ["HTTPS_PROXY": " http://proxy.example:3128/ "])
        .proxy(for: try url("https://example.com/"))
        == ProxyEndpoint(host: "proxy.example", port: 3128))
  }
}
