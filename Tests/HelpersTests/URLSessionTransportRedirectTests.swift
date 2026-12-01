//
//  URLSessionTransportRedirectTests.swift
//  HelpersTests
//
//  Created by Guilherme Souza on 30/11/26.
//

import Foundation
import HTTPTypes
import TestHelpers
import Testing

@testable import Helpers

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// Real redirects between two loopback ports, so each platform's own `URLSession` redirect code
/// runs. A `URLProtocol` stub would skip the swift-corelibs-foundation path, which ignores a
/// per-request delegate on a redirect.
@Suite
final class URLSessionTransportRedirectTests: Sendable {
  let other: LoopbackHTTPServer
  let project: LoopbackHTTPServer

  init() throws {
    let other = try LoopbackHTTPServer { _ in .init(status: 200, body: Data("other".utf8)) }
    let otherURL = other.baseURL
    project = try LoopbackHTTPServer { request in
      switch request.path {
      case "/cross": .init(status: 302, headers: ["Location": "\(otherURL)/landed"])
      case "/same": .init(status: 302, headers: ["Location": "/landed"])
      default: .init(status: 200, body: Data("project".utf8))
      }
    }
    self.other = other
  }

  deinit {
    other.stop()
    project.stop()
  }

  enum Kind: String, CaseIterable, Sendable {
    case shared, configuration, session
  }

  private func makeTransport(_ kind: Kind) -> URLSessionTransport {
    switch kind {
    case .shared: URLSessionTransport()
    case .configuration: URLSessionTransport(configuration: .ephemeral)
    case .session: URLSessionTransport(session: URLSession(configuration: .ephemeral))
    }
  }

  private func get(_ path: String, with transport: URLSessionTransport) async throws -> String {
    var request = HTTPRequest(method: .get, url: project.baseURL.appendingPathComponent(path))
    request.headerFields[HTTPField.Name("apikey")!] = "sb_publishable_key"
    request.headerFields[.authorization] = "Bearer token"
    let (head, body) = try await transport.send(request, body: nil)
    #expect(head.status == .ok)
    guard let body else { return "" }
    return String(decoding: try await Data(collecting: body, upTo: 1024), as: UTF8.self)
  }

  @Test(arguments: Kind.allCases)
  func crossOriginRedirectDropsTheCredentialHeaders(kind: Kind) async throws {
    let body = try await get("cross", with: makeTransport(kind))

    #expect(body == "other")
    let landed = try #require(other.requests.last)
    #expect(landed.path == "/landed")
    #expect(landed.headers["apikey"] == nil)
    #expect(landed.headers["authorization"] == nil)
  }

  @Test(arguments: Kind.allCases)
  func sameOriginRedirectKeepsTheCredentialHeaders(kind: Kind) async throws {
    let body = try await get("same", with: makeTransport(kind))

    #expect(body == "project")
    let landed = try #require(project.requests.last)
    #expect(landed.path == "/landed")
    #expect(landed.headers["apikey"] == "sb_publishable_key")
    // Apple's URLSession drops `Authorization` on every redirect before the delegate sees the new
    // request; swift-corelibs-foundation keeps it on a same-origin hop.
    #if canImport(FoundationNetworking)
      #expect(landed.headers["authorization"] == "Bearer token")
    #endif
  }
}
