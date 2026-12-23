import AsyncHTTPClient
import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import Synchronization

struct HTTPAnswer: Sendable {
  var status: Int
  var body: Data
}

enum TransportError: Error {
  /// No answer came: the address refused, the name did not resolve, the connection broke, the proxy setting
  /// cannot be used, or the request's bound passed. The text names the URL and the reason.
  case unreachable(String)
  case answerTooLarge(status: Int, declaredLength: Int64?)
  case bodyReadFailed(status: Int, reason: String)
}

let ecpayBodyLimit = 1 << 20
/// What a request to ECPay is given for its answer's head and body together.
let ecpayRequestBound: Duration = .seconds(30)

private func noAnswer(_ url: URL, reason: String) -> TransportError {
  .unreachable("\(url.absoluteString) did not answer: \(reason)")
}

private func timedOut(_ url: URL, bound: Duration) -> TransportError {
  .unreachable("\(url.absoluteString) did not answer within \(bound)")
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
    throw noAnswer(url, reason: reason)
  case .endpoint(let endpoint):
    client = proxyClient(endpoint)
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
    let response: HTTPClientResponse
    do {
      response = try await client.execute(request, timeout: .nanoseconds(boundNanoseconds))
    } catch let error as HTTPClientError where error == .deadlineExceeded || error == .readTimeout {
      return .failure(timedOut(url, bound: bound))
    } catch {
      return .failure(noAnswer(url, reason: String(describing: error)))
    }
    let status = Int(response.status.code)
    if let rawLength = response.headers.first(name: "content-length"),
      let declared = Int64(trimUnicodeSpace(rawLength)),
      declared > Int64(ecpayBodyLimit)
    {
      return .failure(.answerTooLarge(status: status, declaredLength: declared))
    }
    var answer = Data()
    do {
      for try await chunk in response.body {
        if answer.count + chunk.readableBytes > ecpayBodyLimit {
          return .failure(.answerTooLarge(status: status, declaredLength: nil))
        }
        answer.append(contentsOf: chunk.readableBytesView)
      }
    } catch {
      return .failure(.bodyReadFailed(status: status, reason: String(describing: error)))
    }
    return .success(HTTPAnswer(status: status, body: answer))
  }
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
/// One client for each proxy, none of them ever taken out: as many as the program gives values of `HTTPS_PROXY` in the
/// environments it makes its clients with, which is one for a program that gives its process's own. No reply and no
/// callback adds one.
private let proxyClients = Mutex<[ProxyEndpoint: HTTPClient]>([:])

private func proxyClient(_ endpoint: ProxyEndpoint) -> HTTPClient {
  proxyClients.withLock { clients in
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
