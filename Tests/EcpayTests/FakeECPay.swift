import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import Synchronization

/// One request the fake took.
struct Received: Sendable {
  var method: String
  var path: String
  var headers: [(name: String, value: String)]
  var body: Data

  var text: String { String(decoding: body, as: UTF8.self) }

  func header(_ name: String) -> String? {
    headers.first { $0.name.lowercased() == name.lowercased() }?.value
  }
}

struct FakeAnswer: Sendable {
  var status: Int
  var headers: [(name: String, value: String)]
  var body: [UInt8]
  /// False sends the body chunked, with no Content-Length for the client to refuse it by.
  var declaresLength: Bool
  /// True sends the head and then nothing: the body never comes and the connection stays open.
  var stallsBeforeBody: Bool
  /// True sends nothing at all, not even the head, and keeps the connection open.
  var stallsBeforeHead = false
  /// True closes the connection with nothing sent, once the request has arrived whole.
  var closesBeforeHead = false
  /// True sends the body as HTTP/1.0 does, with neither a length nor chunks: it ends where the connection closes.
  var endsBodyByClosing = false

  init(
    status: Int = 200, headers: [(name: String, value: String)] = [], body: String = "",
    declaresLength: Bool = true, stallsBeforeBody: Bool = false
  ) {
    self.init(
      status: status, headers: headers, bytes: Array(body.utf8), declaresLength: declaresLength,
      stallsBeforeBody: stallsBeforeBody)
  }

  init(
    status: Int, headers: [(name: String, value: String)] = [], bytes: [UInt8],
    declaresLength: Bool = true, stallsBeforeBody: Bool = false
  ) {
    self.status = status
    self.headers = headers
    self.body = bytes
    self.declaresLength = declaresLength
    self.stallsBeforeBody = stallsBeforeBody
  }
}

/// A server on 127.0.0.1 standing in for ECPay: it keeps each request and answers what the test says.
final class FakeECPay: Sendable {
  let origin: String
  private let requests = Mutex<[Received]>([])

  fileprivate init(port: Int) {
    origin = "http://127.0.0.1:\(port)"
  }

  var received: [Received] { requests.withLock { $0 } }

  fileprivate func add(_ request: Received) {
    requests.withLock { $0.append(request) }
  }
}

func withFakeECPay<T>(
  answering answered: FakeAnswer, _ body: (FakeECPay) async throws -> T
) async throws -> T {
  try await withFakeECPay(responding: { _ in answered }, body)
}

func withFakeECPay<T>(
  responding: @escaping @Sendable (Received) -> FakeAnswer, _ body: (FakeECPay) async throws -> T
) async throws -> T {
  let started = Mutex<FakeECPay?>(nil)
  let channel = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
    .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
    .childChannelInitializer { channel in
      channel.eventLoop.makeCompletedFuture {
        try channel.pipeline.syncOperations.configureHTTPServerPipeline()
        try channel.pipeline.syncOperations.addHandler(
          FakeHandler(
            record: { request in started.withLock { $0?.add(request) } }, responding: responding))
      }
    }
    .bind(host: "127.0.0.1", port: 0)
    .get()
  guard let port = channel.localAddress?.port else {
    try await channel.close()
    throw FakeECPayError.noPort
  }
  let fake = FakeECPay(port: port)
  started.withLock { $0 = fake }
  do {
    let result = try await body(fake)
    try await channel.close()
    return result
  } catch {
    try await channel.close()
    throw error
  }
}

enum FakeECPayError: Error {
  case noPort
}

private final class FakeHandler: ChannelInboundHandler {
  typealias InboundIn = HTTPServerRequestPart
  typealias OutboundOut = HTTPServerResponsePart

  private let record: @Sendable (Received) -> Void
  private let responding: @Sendable (Received) -> FakeAnswer
  private var head: HTTPRequestHead?
  private var body = Data()

  init(
    record: @escaping @Sendable (Received) -> Void,
    responding: @escaping @Sendable (Received) -> FakeAnswer
  ) {
    self.record = record
    self.responding = responding
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    switch unwrapInboundIn(data) {
    case .head(let requestHead):
      head = requestHead
      body = Data()
    case .body(let buffer):
      body.append(contentsOf: buffer.readableBytesView)
    case .end:
      guard let head else { return }
      let request = Received(
        method: head.method.rawValue, path: head.uri,
        headers: head.headers.map { (name: $0.name, value: $0.value) }, body: body)
      record(request)
      let answer = responding(request)
      var headers = HTTPHeaders()
      for header in answer.headers {
        headers.add(name: header.name, value: header.value)
      }
      let bytes = answer.body
      if answer.stallsBeforeHead {
        return
      }
      if answer.closesBeforeHead {
        context.close(promise: nil)
        return
      }
      if answer.stallsBeforeBody {
        let stalledHead = HTTPResponseHead(
          version: .http1_1, status: HTTPResponseStatus(statusCode: answer.status),
          headers: headers)
        context.writeAndFlush(wrapOutboundOut(.head(stalledHead)), promise: nil)
        return
      }
      if answer.declaresLength && !answer.endsBodyByClosing {
        headers.add(name: "Content-Length", value: String(bytes.count))
      }
      headers.add(name: "Connection", value: "close")
      let responseHead = HTTPResponseHead(
        version: answer.endsBodyByClosing ? .http1_0 : .http1_1,
        status: HTTPResponseStatus(statusCode: answer.status), headers: headers)
      context.write(wrapOutboundOut(.head(responseHead)), promise: nil)
      context.write(
        wrapOutboundOut(.body(.byteBuffer(ByteBuffer(bytes: bytes)))), promise: nil)
      let channel = context.channel
      context.writeAndFlush(wrapOutboundOut(.end(nil))).whenComplete { _ in
        channel.close(promise: nil)
      }
    }
  }
}
