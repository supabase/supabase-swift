package import Foundation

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
