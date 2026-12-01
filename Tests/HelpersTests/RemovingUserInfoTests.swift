import Foundation
import Helpers
import Testing

@Suite
struct RemovingUserInfoTests {
  @Test
  func removingUserInfoDropsTheCredentials() throws {
    let url = try #require(URL(string: "https://user:secret@project.supabase.co/rest/v1"))
    #expect(url.removingUserInfo.absoluteString == "https://project.supabase.co/rest/v1")
  }

  @Test
  func aURLWithoutUserInfoStaysTheSame() throws {
    let url = try #require(URL(string: "https://project.supabase.co/rest/v1"))
    #expect(url.removingUserInfo == url)
  }
}
