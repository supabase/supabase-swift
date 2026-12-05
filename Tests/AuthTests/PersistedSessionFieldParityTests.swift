import Foundation
import Testing

@testable import Auth

/// A stored property that a public model gains must also be stored with the session, or the
/// value is lost on the next app launch.
@Suite
struct PersistedSessionFieldParityTests {
  /// Maps a public name to the name the stored shape keeps it under, when the two differ.
  /// Two public fields that map to one stored name would hide a field that is not stored.
  static func labels(_ value: Any, storedAs: [String: String] = [:]) -> Set<String> {
    let mapped = Mirror(reflecting: value).children.compactMap(\.label).map { storedAs[$0] ?? $0 }
    let labels = Set(mapped)
    #expect(labels.count == mapped.count, "Public fields share a stored name: \(mapped.sorted())")
    return labels
  }

  static let identity = UserIdentity(
    id: UUID(), providerUserID: "user", userID: UUID(), provider: .email, identityData: [:],
    createdAt: Date(), lastSignInAt: Date(), updatedAt: Date()
  )

  static let factor = Factor(
    id: UUID(), friendlyName: nil, factorType: .totp, status: .verified, createdAt: Date(),
    updatedAt: Date()
  )

  @Test
  func sessionFieldsAreStored() {
    let session = Session.valid
    let missing = Self.labels(session).subtracting(Self.labels(PersistedSession(session)))
    #expect(missing.isEmpty, "Session fields not stored: \(missing.sorted())")
  }

  @Test
  func userFieldsAreStored() {
    let user = Session.valid.user
    let missing = Self.labels(user, storedAs: ["audience": "aud"]).subtracting(
      Self.labels(PersistedUser(user)))
    #expect(missing.isEmpty, "User fields not stored: \(missing.sorted())")
  }

  @Test
  func identityFieldsAreStored() {
    let missing = Self.labels(
      Self.identity, storedAs: ["providerUserID": "id", "id": "identityID"]
    ).subtracting(
      Self.labels(PersistedIdentity(Self.identity)))
    #expect(missing.isEmpty, "UserIdentity fields not stored: \(missing.sorted())")
  }

  @Test
  func factorFieldsAreStored() {
    let missing = Self.labels(Self.factor).subtracting(Self.labels(PersistedFactor(Self.factor)))
    #expect(missing.isEmpty, "Factor fields not stored: \(missing.sorted())")
  }
}
