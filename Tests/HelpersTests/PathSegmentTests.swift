//
//  PathSegmentTests.swift
//  HelpersTests
//
//  Created by Guilherme Souza on 01/12/26.
//

import Foundation
import Testing

@testable import Helpers

@Suite
struct PathSegmentTests {
  @Test(arguments: [
    ("plain", "plain"),
    ("a/b", "a%2Fb"),
    ("a?b#c", "a%3Fb%23c"),
    ("100%", "100%25"),
    ("a+b", "a%2Bb"),
    ("custom:acme", "custom:acme"),
    (".", "%2E"),
    ("..", "%2E%2E"),
    ("...", "..."),
    ("é", "%C3%A9"),
  ])
  func encodesOneSegment(raw: String, encoded: String) {
    #expect(PathSegment.encode(raw) == encoded)
  }

  @Test(arguments: [
    ("https://example.com/auth/v1", "https://example.com/auth/v1/a%2Fb"),
    ("https://example.com/auth/v1/", "https://example.com/auth/v1/a%2Fb"),
    ("https://example.com", "https://example.com/a%2Fb"),
    ("https://example.com/a%20b", "https://example.com/a%20b/a%2Fb"),
  ])
  func appendsOneSegment(base: String, expected: String) throws {
    let url = try #require(URL(string: base))
    #expect(url.appendingPathSegment("a/b").absoluteString == expected)
  }
}
