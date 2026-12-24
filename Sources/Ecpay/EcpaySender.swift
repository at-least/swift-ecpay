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
    service: EcpayService, body: Data, contentType: String, to url: URL
  ) async throws(EcpayError) -> Data {
    let answer: HTTPAnswer
    do {
      answer = try await post(
        body, contentType: contentType, to: url, proxies: proxies, within: requestBound)
    } catch {
      switch error {
      case .answerTooLarge(let status, let declared):
        let limitError = EcpayError.responseTooLarge(declaredLength: declared)
        if status < 200 || status >= 300 {
          throw .httpStatusBodyReadFailed(
            service: service, status: status, reason: limitError.description)
        }
        throw limitError
      case .bodyReadFailed(let status, let reason):
        if status < 200 || status >= 300 {
          throw .httpStatusBodyReadFailed(service: service, status: status, reason: reason)
        }
        throw .bodyReadFailed(reason)
      case .unreachable(let text):
        throw .transportUnreachable(text)
      }
    }
    guard (200...299).contains(answer.status) else {
      throw .httpStatus(
        service: service, status: answer.status, body: decodeLossyUTF8(answer.body))
    }
    return answer.body
  }
}
