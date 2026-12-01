package import Foundation

/// Puts one caller value into a URL path as exactly one segment.
///
/// A `/`, `?` or `#` in the value is percent-encoded, so the value cannot add path segments or
/// start a query. A value that is exactly `.` or `..` is fully encoded, so no URL parser folds it
/// away. The API gateway still resolves an encoded dot segment, so where a value may hold several
/// segments, refuse `.` and `..` before the request (see ``isDotSegment(_:)``).
package enum PathSegment {
  /// What stays literal inside one segment: the RFC 3986 path characters minus `+`, which some
  /// proxies decode as a space. Spelled out because `.urlPathAllowed` differs by platform:
  /// Linux's lacks `;`.
  private static let allowed = CharacterSet(
    charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~!$&'()*,;=:@")

  /// Percent-encodes `segment` for one segment of a URL path.
  package static func encode(_ segment: String) -> String {
    switch segment {
    case ".": "%2E"
    case "..": "%2E%2E"
    default: segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment
    }
  }

  /// Whether `segment` is `.` or `..`, which the gateway resolves before the service sees it.
  package static func isDotSegment(_ segment: some StringProtocol) -> Bool {
    segment == "." || segment == ".."
  }
}

extension URL {
  /// Appends `segment` as one path segment, percent-encoded by ``PathSegment/encode(_:)``.
  package func appendingPathSegment(_ segment: String) -> URL {
    guard var components = URLComponents(url: self, resolvingAgainstBaseURL: false) else {
      return self
    }
    let path = components.percentEncodedPath
    components.percentEncodedPath =
      (path.hasSuffix("/") ? path : path + "/") + PathSegment.encode(segment)
    return components.url ?? self
  }
}
