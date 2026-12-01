import ConcurrencyExtras
package import Foundation
import IssueReporting

/// Warns when a client is configured with an `http` or `ws` URL to a host other than this device.
///
/// Over such a URL the `apikey`, the user's access token and the session travel unencrypted, and
/// platforms without App Transport Security do not stop it. A loopback host stays quiet, so the
/// local Supabase stack at `http://127.0.0.1:54321` reports nothing. The check never throws: the
/// URL is still used as given.
package enum CleartextURL {
  private static let warnedHosts = LockIsolated<Set<String>>([])

  /// Reports once per host for a cleartext URL to a host that is not loopback.
  package static func check(_ url: URL) {
    guard shouldWarn(for: url), let scheme = url.scheme, let host = url.host else { return }
    reportIssue(
      """
      Supabase is configured with \(scheme)://\(host), which sends the API key and the user's \
      tokens unencrypted. Use https:// (or wss://) for any host other than this device.
      """
    )
  }

  /// Decides whether ``check(_:)`` reports for `url`, and records its host as reported. Split out
  /// so tests can check the decision without `reportIssue`, which fails a Swift Testing test.
  package static func shouldWarn(for url: URL) -> Bool {
    guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "ws",
      let host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty,
      !isLoopback(host)
    else { return false }
    return warnedHosts.withValue { $0.insert(host).inserted }
  }

  /// `localhost`, a `.localhost` name (RFC 6761), `127.0.0.0/8`, `::1`, or `127.0.0.0/8` mapped
  /// into IPv6. A trailing `.` on a name is ignored.
  static func isLoopback(_ host: String) -> Bool {
    var host = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    if host.hasSuffix(".") { host.removeLast() }
    if host == "localhost" || host.hasSuffix(".localhost") { return true }
    if host == "::1" || host == "0:0:0:0:0:0:0:1" { return true }
    for prefix in ["::ffff:", "0:0:0:0:0:ffff:"] where host.hasPrefix(prefix) {
      host.removeFirst(prefix.count)
    }
    let octets = host.split(separator: ".", omittingEmptySubsequences: false)
    return octets.count == 4 && octets.allSatisfy { UInt8($0) != nil } && octets[0] == "127"
  }
}

extension URL {
  /// The URL without a user name or password, for error messages and logs.
  package var removingUserInfo: URL {
    guard user != nil || password != nil,
      var components = URLComponents(url: self, resolvingAgainstBaseURL: false)
    else { return self }
    components.user = nil
    components.password = nil
    return components.url ?? self
  }
}
