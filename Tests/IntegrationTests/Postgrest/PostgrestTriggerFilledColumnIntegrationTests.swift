//
//  PostgrestTriggerFilledColumnIntegrationTests.swift
//  Supabase
//
//  Created by Guilherme Souza on 07/12/26.
//

import Foundation
@_spi(Experimental) import PostgrestMacros
import Testing

@Suite(.enabled(if: ProcessInfo.processInfo.environment["INTEGRATION_TESTS"] != nil))
struct PostgrestTriggerFilledColumnIntegrationTests {
  let client = try! PostgrestClient(
    configuration: .init(
      url: URL(string: "\(DotEnv.supabaseURL)/rest/v1")!,
      headers: [.apikey: DotEnv.supabasePublishableKey]
    )
  )

  @Test
  func draftLeavesTheTriggerFilledColumnsToTheTrigger() async throws {
    let inserted = try await client.from(TriggerFilled.self)
      .insert(TriggerFilled.Draft(amount: 3)).returning().single().execute().value
    #expect(inserted.rate == 5)
    #expect(inserted.contribution == 15)

    try await client.from(TriggerFilled.self).delete().where { $0.id.eq(inserted.id) }.execute()
  }

  @Test
  func draftThatSetsATriggerFilledColumnKeepsTheSentValue() async throws {
    let inserted = try await client.from(TriggerFilled.self)
      .insert(TriggerFilled.Draft(amount: 3, contribution: 7)).returning().single().execute()
      .value
    #expect(inserted.rate == 5)
    #expect(inserted.contribution == 7)

    try await client.from(TriggerFilled.self).delete().where { $0.id.eq(inserted.id) }.execute()
  }

  @Test
  func bulkInsertMixesSentAndTriggerFilledValues() async throws {
    let inserted = try await client.from(TriggerFilled.self)
      .insert([
        TriggerFilled.Draft(amount: 2),
        TriggerFilled.Draft(amount: 2, rate: 10, contribution: 1),
      ])
      .returning().execute().value.sorted { $0.rate < $1.rate }
    #expect(inserted.map(\.rate) == [5, 10])
    #expect(inserted.map(\.contribution) == [10, 1])

    try await client.from(TriggerFilled.self).delete()
      .where { $0.id.in(inserted.map(\.id)) }.execute()
  }
}
