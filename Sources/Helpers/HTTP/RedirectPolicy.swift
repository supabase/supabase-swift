package import Foundation

#if canImport(FoundationNetworking)
  package import FoundationNetworking
#endif

/// What the SDK sends on a redirect that `URLSession` follows.
///
/// `URLSession` copies every request header to the redirected request: on swift-corelibs-foundation
/// both `apikey` and `Authorization` reach the new host, and on Apple platforms `apikey` does. A
/// redirect to another origin drops both, so the project's key and the user's token stay with the
/// server they were meant for. The redirect is still followed, as Go's `net/http` does.
package enum RedirectPolicy {
  /// Returns `redirect` without the credential headers when it leaves the origin of
  /// `previousURL`. A redirect from an unknown URL counts as cross-origin.
  package static func request(following redirect: URLRequest, from previousURL: URL?)
    -> URLRequest
  {
    guard let target = redirect.url.flatMap(Origin.init), target == previousURL.flatMap(Origin.init)
    else {
      return removingCredentials(from: redirect)
    }
    return redirect
  }

  private static func removingCredentials(from request: URLRequest) -> URLRequest {
    var request = request
    request.setValue(nil, forHTTPHeaderField: "apikey")
    request.setValue(nil, forHTTPHeaderField: "Authorization")
    return request
  }

  /// The scheme, host and port of a URL, compared the way RFC 6454 compares origins.
  private struct Origin: Equatable {
    let scheme: String
    let host: String
    let port: Int

    init?(_ url: URL) {
      guard let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else {
        return nil
      }
      guard let port = url.port ?? Self.defaultPorts[scheme] else { return nil }
      self.scheme = scheme
      self.host = host
      self.port = port
    }

    private static let defaultPorts = ["http": 80, "https": 443, "ws": 80, "wss": 443]
  }
}
