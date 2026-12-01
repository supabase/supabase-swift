//
//  RedirectPolicyTests.swift
//  HelpersTests
//
//  Created by Guilherme Souza on 30/11/26.
//

import Foundation
import Testing

@testable import Helpers

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

@Suite
struct RedirectPolicyTests {
  private func redirect(to target: String) -> URLRequest {
    var request = URLRequest(url: URL(string: target)!)
    request.setValue("sb_publishable_key", forHTTPHeaderField: "apikey")
    request.setValue("Bearer token", forHTTPHeaderField: "Authorization")
    request.setValue("supabase-swift/3.0.0", forHTTPHeaderField: "X-Client-Info")
    return request
  }

  @Test(arguments: [
    ("https://a.supabase.co/rest/v1/t", "https://evil.example/t"),
    ("https://a.supabase.co/rest/v1/t", "https://b.supabase.co/rest/v1/t"),
    ("https://a.supabase.co/rest/v1/t", "http://a.supabase.co/rest/v1/t"),
    ("http://127.0.0.1:54321/rest/v1/t", "http://127.0.0.1:54322/rest/v1/t"),
    ("https://a.supabase.co/rest/v1/t", "https://a.supabase.co:8443/rest/v1/t"),
    ("wss://a.supabase.co/realtime/v1/websocket", "ws://a.supabase.co/realtime/v1/websocket"),
  ])
  func crossOriginRedirectRemovesTheCredentialHeaders(from: String, to: String) {
    let next = RedirectPolicy.request(following: redirect(to: to), from: URL(string: from))

    #expect(next.value(forHTTPHeaderField: "apikey") == nil)
    #expect(next.value(forHTTPHeaderField: "Authorization") == nil)
    #expect(next.value(forHTTPHeaderField: "X-Client-Info") == "supabase-swift/3.0.0")
    #expect(next.url == URL(string: to))
  }

  @Test(arguments: [
    ("https://a.supabase.co/rest/v1/t", "https://a.supabase.co/rest/v1/other"),
    ("https://a.supabase.co/rest/v1/t", "https://A.Supabase.CO/rest/v1/t"),
    ("https://a.supabase.co/rest/v1/t", "https://a.supabase.co:443/rest/v1/t"),
    ("http://localhost/rest/v1/t", "http://localhost:80/rest/v1/t"),
    ("wss://a.supabase.co/realtime/v1/websocket", "wss://a.supabase.co:443/realtime/v1/x"),
  ])
  func sameOriginRedirectKeepsTheCredentialHeaders(from: String, to: String) {
    let next = RedirectPolicy.request(following: redirect(to: to), from: URL(string: from))

    #expect(next.value(forHTTPHeaderField: "apikey") == "sb_publishable_key")
    #expect(next.value(forHTTPHeaderField: "Authorization") == "Bearer token")
  }

  @Test
  func redirectFromAnUnknownURLRemovesTheCredentialHeaders() {
    let next = RedirectPolicy.request(
      following: redirect(to: "https://a.supabase.co/rest/v1/t"), from: nil)

    #expect(next.value(forHTTPHeaderField: "apikey") == nil)
    #expect(next.value(forHTTPHeaderField: "Authorization") == nil)
  }
}
