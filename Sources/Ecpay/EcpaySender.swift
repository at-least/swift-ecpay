import Foundation

/// What both clients send with: the base URL of the client, the proxy of that URL's host, and the bound of one request. The
/// first two are read once, as the client is made, and what is wrong with either is thrown there.
struct EcpaySender: Sendable {
  let base: URL
  /// Nil for a direct connection. Every request goes to an action under `base`, so that it is the proxy of each.
  let proxy: ProxyEndpoint?
  /// How long one request may take, connecting through the last byte of the answer.
  var requestBound = ecpayRequestBound

  init(url: String, environment: [String: String]) throws(EcpayInputError) {
    base = try ensureEcpayHTTPS(url)
    proxy = try ProxySettings(environment: environment).proxy(for: base)
  }

  /// The URL of `action` under `base`: the one rule every endpoint is made by, so the checkout form and the calls of one
  /// client go to one root.
  func url(of action: String) -> URL { base.appending(path: action) }

  /// POSTs `body` to `action` under `base` and returns the body of a 2xx answer. Both families fail the same way: a status
  /// outside 2xx keeps its status even when its body could not be read or was over the limit.
  func send(
    call: EcpayCall, action: String, body: Data, contentType: String
  ) async throws(EcpayError) -> Data {
    let answer: HTTPAnswer
    do {
      answer = try await post(
        body, contentType: contentType, to: url(of: action), proxy: proxy, within: requestBound)
    } catch {
      switch error {
      case .answerTooLarge(let status, let declared):
        if status < 200 || status >= 300 {
          throw .httpStatus(
            call: call, status: status,
            body: .unread(reason: "it is \(overTheLimit(declared))"))
        }
        throw .responseTooLarge(call: call, declaredLength: declared)
      case .bodyReadFailed(let status, let reason):
        if status < 200 || status >= 300 {
          throw .httpStatus(call: call, status: status, body: .unread(reason: reason))
        }
        throw .bodyReadFailed(call: call, reason)
      case .notSent(let text): throw .notSent(call: call, text)
      case .noAnswer(let text): throw .noAnswer(call: call, text)
      case .cancelled(let requestHandedOver):
        throw .cancelled(call: call, requestHandedOver: requestHandedOver)
      }
    }
    guard (200...299).contains(answer.status) else {
      throw .httpStatus(
        call: call, status: answer.status, body: .text(decodeLossyUTF8(answer.body)))
    }
    return answer.body
  }
}
