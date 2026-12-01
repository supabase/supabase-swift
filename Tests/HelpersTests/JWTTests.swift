import Foundation
import Helpers
import Testing

@Suite
struct JWTTests {
  @Test
  func decodeJWT() throws {
    let token =
      "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJhdWQiOiJhdXRoZW50aWNhdGVkIiwiZXhwIjoxNjQ4NjQwMDIxLCJzdWIiOiJmMzNkM2VjOS1hMmVlLTQ3YzQtODBlMS01YmQ5MTlmM2Q4YjgiLCJlbWFpbCI6InVzZXJAZXhhbXBsZS5jb20iLCJwaG9uZSI6IiIsImFwcF9tZXRhZGF0YSI6eyJwcm92aWRlciI6ImVtYWlsIiwicHJvdmlkZXJzIjpbImVtYWlsIl19LCJ1c2VyX21ldGFkYXRhIjp7fSwicm9sZSI6ImF1dGhlbnRpY2F0ZWQifQ.tLkP-QYuJnLzftsKCp8mDDQId0encgLXP-FK4GumK74"
    let jwt = JWT.decodePayload(token)
    let exp = try #require(jwt?["exp"] as? TimeInterval)
    #expect(exp == 1_648_640_021)
  }
}
