import AsyncHTTPClient
import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOSSL

struct HTTPAnswer: Sendable {
  var status: Int
  var body: Data
}

enum TransportError: Error {
  /// Not one byte of the request went out: the proxy setting cannot be used, or no connection was made. The text names the
  /// URL and the reason, as that of `noAnswer` does.
  case notSent(String)
  /// The request may have gone out and no answer came: the connection broke, or the request's bound passed.
  case noAnswer(String)
  /// The task was cancelled: `requestHandedOver` is false where it was before the request was given to the HTTP client.
  case cancelled(requestHandedOver: Bool)
  case answerTooLarge(status: Int, declaredLength: Int64?)
  case bodyReadFailed(status: Int, reason: String)
}

let ecpayBodyLimit = 1 << 20
/// What a request to ECPay is given for its answer's head and body together.
let ecpayRequestBound: Duration = .seconds(30)

private func notSent(to url: URL, reason: String) -> TransportError {
  .notSent("no request was sent to \(url.absoluteString): \(reason)")
}

private func noAnswer(from url: URL, reason: String) -> TransportError {
  .noAnswer("\(url.absoluteString) did not answer: \(reason)")
}

private func timedOut(_ url: URL, bound: Duration) -> TransportError {
  .noAnswer("\(url.absoluteString) did not answer within \(bound)")
}

/// Whether `error`, which AsyncHTTPClient ended a request with, says for certain that the request did not go out: each of
/// these comes while the connection it was to go over is still being made, its tunnel through the proxy and its TLS
/// handshake too. Any other error, and one of a later version, is taken as one that may have come after. So is NIO's
/// `IOError` of ECONNREFUSED, which it gives where a URL whose host is an address in numbers refuses: NIO gives whatever
/// error the system holds for a socket, and that of one that stood may be this one too. ECPay's hosts, and any proxy, are
/// connected to by name, whose refusal is a `NIOConnectionError`.
///
/// `eachErrorOfAConnectionThatWasNotMadeSaysThatNothingWasSentAndNoOtherDoes` holds each of them: an error that is wrongly
/// one of these is thrown as `.notSent`, and a program then takes it that ECPay issued nothing.
func saysNothingWasSent(_ error: any Error) -> Bool {
  switch error {
  case is NIOConnectionError: true
  case let error as HTTPClientError:
    [
      .connectTimeout, .getConnectionFromPoolTimeout, .httpProxyHandshakeTimeout,
      .invalidProxyResponse, .proxyAuthenticationRequired, .tlsHandshakeTimeout,
    ].contains(error)
  case NIOSSLError.handshakeFailed: true
  case let error as NIOSSLExtraError: error == .failedToValidateHostname
  default: false
  }
}

/// POSTs `body` to `url` and reads the whole answer, at most `ecpayBodyLimit` bytes, within `bound`. A redirect is
/// answered as its 3xx status, never followed: the body is signed for the host it was sent to.
func post(
  _ body: Data, contentType: String, to url: URL, proxies: ProxySettings, within bound: Duration
) async throws(TransportError) -> HTTPAnswer {
  let client: HTTPClient
  switch proxies.proxy(for: url) {
  case nil:
    client = directClient
  case .invalid(let reason):
    throw notSent(to: url, reason: reason)
  case .endpoint(let endpoint):
    client = await proxyClients.client(of: endpoint)
  }
  var outgoing = HTTPClientRequest(url: url.absoluteString)
  outgoing.method = .POST
  outgoing.headers.add(name: "Content-Type", value: contentType)
  // ECPay's stage hosts have left an idle kept-alive connection hanging; each request has its own.
  outgoing.headers.add(name: "Connection", value: "close")
  outgoing.body = .bytes(body)
  let request = outgoing
  let boundNanoseconds =
    bound.components.seconds * 1_000_000_000 + bound.components.attoseconds / 1_000_000_000
  return try await withDeadline(bound, url: url) {
    // AsyncHTTPClient does not look for a cancellation before it sends
    if Task.isCancelled { return .failure(.cancelled(requestHandedOver: false)) }
    let response: HTTPClientResponse
    do {
      response = try await client.execute(request, timeout: .nanoseconds(boundNanoseconds))
    } catch {
      if Task.isCancelled { return .failure(.cancelled(requestHandedOver: true)) }
      if let error = error as? HTTPClientError, [.deadlineExceeded, .readTimeout].contains(error) {
        return .failure(timedOut(url, bound: bound))
      }
      let reason = String(describing: error)
      return .failure(
        saysNothingWasSent(error)
          ? notSent(to: url, reason: reason) : noAnswer(from: url, reason: reason))
    }
    let status = Int(response.status.code)
    if let rawLength = response.headers.first(name: "content-length"),
      let declared = Int64(trimUnicodeSpace(rawLength)),
      declared > Int64(ecpayBodyLimit)
    {
      return .failure(.answerTooLarge(status: status, declaredLength: declared))
    }
    return await readAnswer(status: status, body: response.body)
  }
}

/// The answer whose head had `status`, once every chunk of `body` is read, at most `ecpayBodyLimit` bytes of them. ECPay has
/// taken the request by then, so a cancellation while a chunk is waited for says that it was handed over.
func readAnswer(
  status: Int, body: some AsyncSequence<ByteBuffer, any Error>
) async -> Result<HTTPAnswer, TransportError> {
  var answer = Data()
  do {
    for try await chunk in body {
      if answer.count + chunk.readableBytes > ecpayBodyLimit {
        return .failure(.answerTooLarge(status: status, declaredLength: nil))
      }
      answer.append(contentsOf: chunk.readableBytesView)
    }
  } catch {
    if Task.isCancelled { return .failure(.cancelled(requestHandedOver: true)) }
    return .failure(.bodyReadFailed(status: status, reason: String(describing: error)))
  }
  return .success(HTTPAnswer(status: status, body: answer))
}

/// The sockets are NIO's own on macOS as on Linux. AsyncHTTPClient's default on macOS is Network.framework: there a
/// connection to a closed port waits for it to open until the connect timeout instead of failing, a refusal does not
/// name the proxy that refused, and a proxy of the system's settings, which the client was not given, is used unless
/// turned off (Apple's header of `nw_parameters_set_prefer_no_proxy`).
private func makeClient(proxy: ProxyEndpoint?) -> HTTPClient {
  var configuration = HTTPClient.Configuration()
  // AsyncHTTPClient's default retries a refused connection until the request's deadline.
  configuration.connectionPool.retryConnectionEstablishment = false
  configuration.redirectConfiguration = .disallow
  configuration.maximumUsesPerConnection = 1
  if let proxy {
    configuration.proxy = .server(host: proxy.host, port: proxy.port)
  }
  return HTTPClient(
    eventLoopGroup: MultiThreadedEventLoopGroup.singleton, configuration: configuration)
}

// The clients live as long as the process, like `HTTPClient.shared`: an HTTPClient that is deallocated before its
// shutdown stops the program.
private let directClient = makeClient(proxy: nil)
private let proxyClients = ProxyClients()

private actor ProxyClients {
  /// One client for each proxy, none of them ever taken out: as many as the program gives values of `HTTPS_PROXY` in the
  /// environments it makes its clients with, which is one for a program that gives its process's own. No reply and no
  /// callback adds one.
  private var clients: [ProxyEndpoint: HTTPClient] = [:]

  /// The client of `endpoint`, made where there is none. Nothing in it awaits, so that two calls never make two.
  func client(of endpoint: ProxyEndpoint) -> HTTPClient {
    if let existing = clients[endpoint] { return existing }
    let created = makeClient(proxy: endpoint)
    clients[endpoint] = created
    return created
  }
}

private enum DeadlineRace: Sendable {
  case completed(Result<HTTPAnswer, TransportError>)
  case timedOut
  case sleepCancelled
}

// AsyncHTTPClient's own timeout ends once the answer's head arrives, so a body that never ends needs this one.
func withDeadline(
  _ bound: Duration, url: URL,
  operation: @escaping @Sendable () async -> Result<HTTPAnswer, TransportError>
) async throws(TransportError) -> HTTPAnswer {
  let outcome = await withTaskGroup(
    of: DeadlineRace.self, returning: Result<HTTPAnswer, TransportError>.self
  ) { group in
    group.addTask {
      .completed(await operation())
    }
    group.addTask {
      do {
        try await Task.sleep(for: bound)
        return .timedOut
      } catch {
        return .sleepCancelled
      }
    }
    var finished: Result<HTTPAnswer, TransportError>?
    var didTimeOut = false
    for await event in group {
      switch event {
      case .completed(let result):
        if !didTimeOut && finished == nil {
          finished = result
          group.cancelAll()
        }
      case .timedOut:
        if finished == nil {
          didTimeOut = true
          group.cancelAll()
        }
      case .sleepCancelled:
        break
      }
    }
    if didTimeOut {
      return .failure(timedOut(url, bound: bound))
    }
    guard let finished else {
      fatalError(
        "withDeadline: the group ended with neither the operation's result nor the bound's end, though the operation's task answers with its result however it was cancelled"
      )
    }
    return finished
  }
  return try outcome.get()
}
