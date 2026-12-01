//
//  CleartextURLTests.swift
//  HelpersTests
//
//  Created by Guilherme Souza on 01/12/26.
//

import Foundation
import Testing

@testable import Helpers

@Suite
struct CleartextURLTests {
  /// Each test uses its own host, because the warning is recorded once per host for the process.
  @Test
  func cleartextURLToARemoteHostWarnsOnce() throws {
    let url = try #require(URL(string: "http://cleartext-once.example.com/rest/v1"))
    #expect(CleartextURL.shouldWarn(for: url))
    #expect(!CleartextURL.shouldWarn(for: url))
    #expect(
      !CleartextURL.shouldWarn(for: try #require(URL(string: "ws://CLEARTEXT-ONCE.example.com"))))
  }

  @Test
  func websocketCleartextURLWarns() throws {
    #expect(
      CleartextURL.shouldWarn(for: try #require(URL(string: "ws://cleartext-ws.example.com"))))
  }

  @Test(arguments: [
    "http://127.0.0.1:54321",
    "http://127.10.0.1",
    "http://localhost:54321",
    "ws://localhost/realtime/v1",
    "http://api.localhost",
    "http://[::1]:54321",
    "http://localhost.:54321",
    "http://127.0.0.1.:54321",
    "http://[0:0:0:0:0:0:0:1]",
    "http://[::ffff:127.0.0.1]",
    "https://cleartext-https.example.com",
    "wss://cleartext-wss.example.com",
  ])
  func loopbackOrEncryptedURLDoesNotWarn(url: String) throws {
    #expect(!CleartextURL.shouldWarn(for: try #require(URL(string: url))))
  }

  @Test(arguments: [
    "http://127.0.0.1.example.com", "http://1127.0.0.1", "http://localhost.example.com",
  ])
  func lookalikeOfLoopbackWarns(url: String) throws {
    #expect(CleartextURL.shouldWarn(for: try #require(URL(string: url))))
  }

  @Test
  func removingUserInfoDropsTheCredentials() throws {
    let url = try #require(URL(string: "https://user:secret@project.supabase.co/rest/v1"))
    #expect(url.removingUserInfo.absoluteString == "https://project.supabase.co/rest/v1")
  }
}
