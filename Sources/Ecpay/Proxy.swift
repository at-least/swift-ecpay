import Foundation

struct ProxyEndpoint: Hashable, Sendable {
  var host: String
  var port: Int
}

enum ProxyRoute: Equatable, Sendable {
  case endpoint(ProxyEndpoint)
  /// The variable is set and cannot be used. A request it covers fails with this reason: sent directly, it would
  /// leave a network the variable was set to keep it inside.
  case invalid(String)
}

/// `HTTPS_PROXY`, `ALL_PROXY` where that is not set, and `NO_PROXY` (each also in lowercase, the uppercase name first; one
/// that is blank is not set). There is no `HTTP_PROXY`: a request goes over `http://` only to a loopback host, which is
/// never proxied.
struct ProxySettings: Equatable, Sendable {
  /// The proxy of every `https://` request that `NO_PROXY` does not name.
  var httpsProxy: ProxyRoute?
  var noProxy: [String]

  init(environment: [String: String]) {
    func firstSet(_ names: [String]) -> (variable: String, value: String)? {
      for variable in names.flatMap({ [$0, $0.lowercased()] }) {
        if let value = environment[variable], !trimUnicodeSpace(value).isEmpty {
          return (variable: variable, value: value)
        }
      }
      return nil
    }
    httpsProxy = firstSet(["HTTPS_PROXY", "ALL_PROXY"]).map {
      parseProxy($0.value, variable: $0.variable)
    }
    noProxy = (firstSet(["NO_PROXY"])?.value ?? "").utf8.split(
      separator: UInt8(ascii: ","), omittingEmptySubsequences: false
    )
    .map { trimUnicodeSpace(String(decoding: $0, as: UTF8.self)).lowercased() }
    .filter { !$0.isEmpty }
  }

  /// The proxy a request to `url` goes through, or nil for a direct connection: a loopback host and a host
  /// `NO_PROXY` names (itself, or as the parent domain) are never proxied.
  func proxy(for url: URL) -> ProxyRoute? {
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
    return scheme == "https" ? httpsProxy : nil
  }
}

/// An IPv6 address as a name resolver takes it: without the brackets a URL writes it in, which `URL.host` and
/// `URLComponents.host` do not always take off.
private func withoutBrackets(_ host: String) -> String {
  host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host
}

// The reasons name the variable that was read and never quote its value: it may carry a password.
private func parseProxy(_ raw: String, variable: String) -> ProxyRoute {
  let trimmed = trimUnicodeSpace(raw)
  let normalized: String
  if let range = trimmed.range(of: "://") {
    let scheme = trimmed[..<range.lowerBound].lowercased()
    guard scheme == "http" else {
      return .invalid("\(variable) uses an unsupported proxy scheme (only http:// is supported)")
    }
    normalized = trimmed
  } else {
    normalized = "http://\(trimmed)"
  }
  guard let components = URLComponents(string: normalized),
    let host = components.host.map(withoutBrackets), !host.isEmpty
  else {
    return .invalid("\(variable) is not a valid http://host:port proxy")
  }
  if components.user != nil || components.password != nil {
    return .invalid("\(variable) proxy authentication is not supported")
  }
  guard components.path.isEmpty || components.path == "/", components.query == nil,
    components.fragment == nil
  else {
    return .invalid("\(variable) is not a valid http://host:port proxy")
  }
  let port = components.port ?? 80
  guard (1...65535).contains(port) else {
    return .invalid("\(variable) has an out-of-range port")
  }
  return .endpoint(ProxyEndpoint(host: host, port: port))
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
