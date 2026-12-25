import Foundation

/// What both clients send with: the proxies of the environment a client is made with, and the bound of one request.
struct EcpaySender: Sendable {
  let proxies: ProxySettings
  /// How long one request may take, connecting through the last byte of the answer.
  var requestBound = ecpayRequestBound

  init(environment: [String: String]) {
    proxies = ProxySettings(environment: environment)
  }

  /// POSTs `body` and returns the body of a 2xx answer. Both families fail the same way: a status outside 2xx
  /// keeps its status even when its body could not be read or was over the limit.
  func send(
    call: EcpayCall, body: Data, contentType: String, to url: URL
  ) async throws(EcpayError) -> Data {
    let answer: HTTPAnswer
    do {
      answer = try await post(
        body, contentType: contentType, to: url, proxies: proxies, within: requestBound)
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
