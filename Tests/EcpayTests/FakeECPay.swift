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
  /// How the fake delivers the answer's body after its head.
  enum Delivery: Sendable {
    /// With a `Content-Length` of the body's size, over HTTP/1.1: what the client refuses an answer by where it is over
    /// its limit.
    case contentLength
    /// In chunks, over HTTP/1.1, with no `Content-Length` for the client to refuse it by.
    case chunked
    /// As HTTP/1.0 does, with neither a length nor chunks: it ends where the connection closes.
    case closeDelimited
    /// With a `Content-Length` of `declaring` bytes, over HTTP/1.1, and fewer written: the body breaks off where the
    /// connection closes.
    case cutShort(declaring: Int)
    /// Not at all: the head is sent and then nothing, the connection staying open.
    case stallBeforeBody
    /// Not at all: nothing is sent, not even the head, and the connection stays open.
    case stallBeforeHead
    /// Not at all: the connection is closed with nothing sent, once the request has arrived whole.
    case closeBeforeHead
  }

  var status: Int
  var headers: [(name: String, value: String)]
  var body: [UInt8]
  var delivery: Delivery

  init(
    status: Int = 200, headers: [(name: String, value: String)] = [], body: String = "",
    delivery: Delivery = .contentLength
  ) {
    self.init(
      status: status, headers: headers, bytes: Array(body.utf8), delivery: delivery)
  }

  init(
    status: Int, headers: [(name: String, value: String)] = [], bytes: [UInt8],
    delivery: Delivery = .contentLength
  ) {
    self.status = status
    self.headers = headers
    self.body = bytes
    self.delivery = delivery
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
      let status = HTTPResponseStatus(statusCode: answer.status)
      let declared: Int?
      let version: HTTPVersion
      switch answer.delivery {
      case .stallBeforeHead: return
      case .closeBeforeHead:
        context.close(promise: nil)
        return
      case .stallBeforeBody:
        let stalledHead = HTTPResponseHead(version: .http1_1, status: status, headers: headers)
        context.writeAndFlush(wrapOutboundOut(.head(stalledHead)), promise: nil)
        return
      case .contentLength:
        declared = answer.body.count
        version = .http1_1
      case .chunked:
        declared = nil
        version = .http1_1
      case .closeDelimited:
        declared = nil
        version = .http1_0
      case .cutShort(declaring: let declaredBytes):
        declared = declaredBytes
        version = .http1_1
      }
      if let declared { headers.add(name: "Content-Length", value: String(declared)) }
      headers.add(name: "Connection", value: "close")
      let responseHead = HTTPResponseHead(version: version, status: status, headers: headers)
      context.write(wrapOutboundOut(.head(responseHead)), promise: nil)
      context.write(
        wrapOutboundOut(.body(.byteBuffer(ByteBuffer(bytes: answer.body)))), promise: nil)
      let channel = context.channel
      context.writeAndFlush(wrapOutboundOut(.end(nil))).whenComplete { _ in
        channel.close(promise: nil)
      }
    }
  }
}
