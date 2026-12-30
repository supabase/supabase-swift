//
//  SupabaseErrorTests.swift
//  Helpers
//
//  Created by Guilherme Souza on 14/09/26.
//

import Foundation
import HTTPTypes
import Testing

@testable import Helpers

@Suite
struct SupabaseErrorTests {
  private struct FixtureError: SupabaseError {
    var kind: String
    var message: String
    var response: HTTPErrorResponse?
    var underlyingError: (any Error)?
    var code: String?
    var description: String { formattedDescription(kind: kind, code: code) }
  }

  @Test
  func errorDescriptionDefaultsToMessage() {
    let error = FixtureError(kind: "server", message: "Row not found")

    #expect(error.errorDescription == "Row not found")
    #expect(error.localizedDescription == "Row not found")
  }

  @Test
  func descriptionWithoutResponse() {
    let error = FixtureError(
      kind: "transport", message: "The Internet connection appears to be offline.")

    #expect(
      error.description
        == "FixtureError(transport): The Internet connection appears to be offline.")
  }

  @Test
  func descriptionWithResponseAndRequestID() {
    var headers = HTTPFields()
    headers[.sbRequestID] = "req-1"
    let error = FixtureError(
      kind: "server",
      message: "Row not found",
      response: HTTPErrorResponse(status: 404, headers: headers, body: Data())
    )

    #expect(error.description == "FixtureError(server): Row not found [status 404, request req-1]")
  }

  @Test
  func descriptionWithResponseButNoRequestID() {
    let error = FixtureError(
      kind: "server",
      message: "Row not found",
      response: HTTPErrorResponse(status: 404, headers: HTTPFields(), body: Data())
    )

    #expect(error.description == "FixtureError(server): Row not found [status 404]")
  }

  @Test
  func canBeCaughtAsExistential() {
    let thrown: any Error = FixtureError(kind: "server", message: "boom")

    let caught = thrown as? any SupabaseError
    #expect(caught?.message == "boom")
  }

  @Test
  func descriptionWithCodeAppendsIt() {
    let error = FixtureError(
      kind: "server",
      message: "Row not found",
      response: HTTPErrorResponse(status: 404, headers: HTTPFields(), body: Data()),
      code: "PGRST116"
    )

    #expect(error.description == "FixtureError(server): Row not found [status 404] [code PGRST116]")
  }

  private struct OtherError: Error {}

  private static func wrapping(_ error: (any Error)?) -> FixtureError {
    FixtureError(kind: "transport", message: "failed", underlyingError: error)
  }

  private static func nsError(wrapping error: any Error) -> NSError {
    NSError(domain: "app", code: 1, userInfo: [NSUnderlyingErrorKey: error])
  }

  @Test(arguments: [
    wrapping(URLError(.notConnectedToInternet)),
    wrapping(wrapping(URLError(.cannotConnectToHost))),
    wrapping(wrapping(wrapping(wrapping(URLError(.timedOut))))),
    wrapping(nsError(wrapping: URLError(.networkConnectionLost))),
    wrapping(wrapping(nsError(wrapping: wrapping(URLError(.dnsLookupFailed))))),
    wrapping(NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)),
  ])
  private func isNetworkFailureFindsTheURLErrorAtAnyDepth(error: FixtureError) {
    #expect(error.isNetworkFailure)
  }

  @Test(arguments: [
    wrapping(nil),
    wrapping(OtherError()),
    wrapping(wrapping(OtherError())),
    wrapping(nsError(wrapping: OtherError())),
    wrapping(URLError(.cancelled)),
  ])
  private func isNetworkFailureIsFalseForOtherErrors(error: FixtureError) {
    #expect(!error.isNetworkFailure)
  }
}
