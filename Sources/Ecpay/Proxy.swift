import Foundation

struct ProxyEndpoint: Hashable, Sendable {
  var host: String
  var port: Int
}

/// `HTTPS_PROXY`, `ALL_PROXY` where that is not set, and `NO_PROXY` (each also in lowercase, the uppercase name first; one
/// that is blank is not set). There is no `HTTP_PROXY`: a request goes over `http://` only to a loopback host, which is
/// never proxied.
struct ProxySettings: Sendable {
  /// The variable that names the proxy of every `https://` request that `NO_PROXY` does not name, and its value as it was set.
  let httpsProxy: (variable: String, value: String)?
  let noProxy: [String]

  init(environment: [String: String]) {
    func firstSet(_ names: [String]) -> (variable: String, value: String)? {
      for variable in names.flatMap({ [$0, $0.lowercased()] }) {
        if let value = environment[variable], !trimUnicodeSpace(value).isEmpty {
          return (variable: variable, value: value)
        }
      }
      return nil
    }
    httpsProxy = firstSet(["HTTPS_PROXY", "ALL_PROXY"])
    noProxy = (firstSet(["NO_PROXY"])?.value ?? "").utf8.split(
      separator: UInt8(ascii: ","), omittingEmptySubsequences: false
    )
    .map { trimUnicodeSpace(String(decoding: $0, as: UTF8.self)).lowercased() }
    .filter { !$0.isEmpty }
  }

  /// The proxy a request to `url` goes through, or nil for a direct connection: a loopback host and a host
  /// `NO_PROXY` names (itself, or as the parent domain) are never proxied.
  ///
  /// Throws where the variable that covers `url` is set and cannot be used: sent directly, a request would leave a network
  /// that the variable was set to keep it inside.
  func proxy(for url: URL) throws(EcpayInputError) -> ProxyEndpoint? {
    guard let scheme = url.scheme?.lowercased(), let rawHost = url.host?.lowercased() else {
      return nil
    }
    let host = withoutBrackets(rawHost)
    if isLoopbackHost(host) { return nil }
    for entry in noProxy {
      if entry == "*" { return nil }
      let domain = withoutBrackets(entry.hasPrefix(".") ? String(entry.dropFirst()) : entry)
      if domain.isEmpty { continue }
      if host == domain || host.hasSuffix(".\(domain)") {
        return nil
      }
    }
    guard scheme == "https", let httpsProxy else { return nil }
    switch parseProxy(httpsProxy.value) {
    case .success(let endpoint): return endpoint
    case .failure(let fault):
      throw EcpayInputError(
        "\(httpsProxy.variable) \(fault.reason), and nothing is sent to \(bodyExcerpt(host)) past it: write it as http://host:port with no credentials, or name the host in NO_PROXY where it needs no proxy\(httpsProxy.variable.lowercased() == "all_proxy" ? ". HTTPS_PROXY, where it is set, is read in its place" : "")"
      )
    }
  }
}

/// An IPv6 address as a name resolver takes it: without the brackets a URL writes it in, which `URL.host` and
/// `URLComponents.host` do not always take off.
private func withoutBrackets(_ host: String) -> String {
  host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host
}

/// Why the value of a proxy's variable cannot be used, as a text that follows the variable's name. It never quotes the value,
/// which may carry a password.
private struct ProxyFault: Error {
  let reason: String
  init(_ reason: String) { self.reason = reason }
}

private func parseProxy(_ raw: String) -> Result<ProxyEndpoint, ProxyFault> {
  let trimmed = trimUnicodeSpace(raw)
  let normalized: String
  if let range = trimmed.range(of: "://") {
    let scheme = trimmed[..<range.lowerBound].lowercased()
    guard scheme == "http" else {
      return .failure(ProxyFault("names a proxy by a scheme other than http://"))
    }
    normalized = trimmed
  } else {
    normalized = "http://\(trimmed)"
  }
  guard let components = URLComponents(string: normalized),
    let host = components.host.map(withoutBrackets), !host.isEmpty
  else {
    return .failure(ProxyFault("is no http://host:port"))
  }
  if components.user != nil || components.password != nil {
    return .failure(ProxyFault("has credentials for the proxy, which this package does not send"))
  }
  guard components.path.isEmpty || components.path == "/", components.query == nil,
    components.fragment == nil
  else {
    return .failure(ProxyFault("is no http://host:port"))
  }
  let port = components.port ?? 80
  guard (1...65535).contains(port) else {
    return .failure(ProxyFault("has a port outside 1 to 65535"))
  }
  return .success(ProxyEndpoint(host: host, port: port))
}

func trimUnicodeSpace(_ text: String) -> String {
  var scalars = text.unicodeScalars[...]
  while let first = scalars.first, first.properties.isWhitespace {
    scalars = scalars.dropFirst()
  }
  while let last = scalars.last, last.properties.isWhitespace {
    scalars = scalars.dropLast()
  }
  return String(scalars)
}
