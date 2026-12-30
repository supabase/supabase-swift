//
//  PostgrestMutationTests.swift
//  Supabase
//
//  Created by Guilherme Souza on 21/08/26.
//

import Foundation
import Testing

@_spi(Experimental) @testable import PostgREST

@Suite
struct PostgrestMutationTests {
  struct Todo: _PostgrestWritableRelation, _PostgrestKeyedRelation {
    static let relationName = "todos"
    static let selectString = "*"

    var id: Int
    var task: String
    var isDone: Bool
    var note: String?

    enum CodingKeys: String, CodingKey {
      case id
      case task
      case isDone = "is_done"
      case note
    }

    struct Columns: Sendable {
      let id = _PostgrestColumn<Todo, Int>("id")
      let task = _PostgrestColumn<Todo, String>("task")
      let isDone = _PostgrestColumn<Todo, Bool>("is_done")
      let note = _PostgrestNullableColumn<Todo, String>("note")
    }

    static let columns = Columns()
    static let primaryKeyColumns = ["id"]

    struct Draft: Encodable, Sendable {
      var task: String
      var isDone: Bool?

      enum CodingKeys: String, CodingKey {
        case task
        case isDone = "is_done"
      }
    }
  }

  struct ActiveTodo: _PostgrestRelation {
    static let relationName = "active_todos"
    static let selectString = "*"

    var id: Int

    struct Columns: Sendable {
      let id = _PostgrestColumn<ActiveTodo, Int>("id")
    }

    static let columns = Columns()
  }

  @Test
  func insertSendsTheDraftShape() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self)
      .insert(Todo.Draft(task: "buy milk", isDone: nil)).execute()
    #expect(capture.httpMethod == "POST")
    #expect(capture.bodyString?.contains("\"task\":\"buy milk\"") == true)
    #expect(capture.bodyString?.contains("\"id\"") == false)
  }

  @Test
  func preferHeaderIsUnambiguousWhenReturningRows() async throws {
    let capture = try QueryCapture(body: #"[{"id":1,"task":"buy milk","is_done":false}]"#)
    _ = try await capture.client.from(Todo.self)
      .insert(Todo.Draft(task: "buy milk", isDone: nil)).returning().execute()
    let prefer = capture.header("Prefer") ?? ""
    #expect(prefer.contains("return=representation"))
    #expect(prefer.contains("return=minimal") == false)
  }

  @Test
  func insertWithNoOptionsLeavesTheReturnPreferenceToTheServer() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self).insert(Todo.Draft(task: "buy milk")).execute()
    #expect(capture.header("Prefer") == nil)
  }

  @Test
  func updateWithNoOptionsLeavesTheReturnPreferenceToTheServer() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self)
      .update { $0.task = "done" }.where { $0.id.eq(1) }.execute()
    #expect(capture.header("Prefer") == nil)
  }

  @Test
  func deleteWithNoOptionsLeavesTheReturnPreferenceToTheServer() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self).delete().where { $0.id.eq(1) }.execute()
    #expect(capture.header("Prefer") == nil)
  }

  @Test
  func upsertWithNoOptionsSendsOnlyTheResolution() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self).upsert(Todo.Draft(task: "a")).execute()
    #expect(capture.header("Prefer") == "resolution=merge-duplicates")
    #expect(capture.query?.contains("on_conflict") != true)
  }

  @Test
  func upsertReturningAsksForTheRows() async throws {
    let capture = try QueryCapture(body: #"[{"id":1,"task":"a","is_done":false}]"#)
    _ = try await capture.client.from(Todo.self)
      .upsert(Todo.Draft(task: "a")).returning().execute()
    #expect(capture.header("Prefer") == "resolution=merge-duplicates,return=representation")
  }

  @Test
  func updateScopesByFilter() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self)
      .update { $0.task = "done" }.where { $0.id.eq(1) }.execute()
    #expect(capture.query?.contains("id=eq.1") == true)
  }

  @Test
  func updateSendsAnExplicitNullForAnAssignedNil() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self)
      .update { $0.note = nil }.where { $0.id.eq(1) }.execute()
    #expect(capture.bodyString == #"{"note":null}"#)
  }

  @Test
  func updateOmitsAColumnItNeverNames() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self)
      .update { $0.task = "done" }.where { $0.id.eq(1) }.execute()
    #expect(capture.bodyString == #"{"task":"done"}"#)
  }

  @Test
  func anUpdateBuiltAheadOfTimeCanBeHandedToTheSource() async throws {
    let update = _PostgrestUpdate<Todo> { $0.note = nil }
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self).update(update).where { $0.id.eq(1) }.execute()
    #expect(capture.bodyString == #"{"note":null}"#)
  }

  @Test
  func deleteScopesByFilter() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self).delete().where { $0.id.eq(1) }.execute()
    #expect(capture.query?.contains("id=eq.1") == true)
  }

  @Test
  func eachWriteStartsInThePhaseThatDecidesWhatItOffers() throws {
    let source = try QueryCapture().client.from(Todo.self)
    let draft = Todo.Draft(task: "buy milk")

    let insert = try source.insert(draft)
    let upsert = try source.upsert(draft)
    let update = try source.update { $0.task = "done" }
    let delete = source.delete()

    #expect(type(of: insert) == _PostgrestMutation<Todo, _PostgrestInsertPhase>.self)
    #expect(
      type(of: try source.insert([draft])) == _PostgrestMutation<Todo, _PostgrestInsertPhase>.self)
    #expect(type(of: upsert) == _PostgrestMutation<Todo, _PostgrestInsertPhase>.self)
    #expect(type(of: update) == _PostgrestMutation<Todo, _PostgrestUnscopedPhase>.self)
    #expect(type(of: delete) == _PostgrestMutation<Todo, _PostgrestUnscopedPhase>.self)

    #expect(!(insert as Any is any _PostgrestFilterableRequest))
    #expect(!(upsert as Any is any _PostgrestFilterableRequest))
    #expect(!(delete as Any is any _PostgrestFilterableRequest))

    let scoped = delete.where { $0.id.eq(1) }
    #expect(type(of: scoped) == _PostgrestMutation<Todo, _PostgrestScopedPhase>.self)
    #expect(type(of: delete.all()) == _PostgrestMutation<Todo, _PostgrestScopedPhase>.self)
    #expect(scoped as Any is any _PostgrestFilterableRequest)
  }

  @Test
  func deleteAllRendersNoFilter() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self).delete().all().execute()
    #expect(capture.httpMethod == "DELETE")
    #expect(capture.query == nil)
  }

  @Test
  func updateAllRendersNoFilter() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self).update { $0.isDone = true }.all().execute()
    #expect(capture.httpMethod == "PATCH")
    #expect(capture.query == nil)
    #expect(capture.bodyString == #"{"is_done":true}"#)
  }

  @Test
  func aScopedMutationAcceptsMoreFilters() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self).delete()
      .where { $0.id.eq(1) }
      .where { $0.isDone.eq(true) }
      .execute()
    #expect(capture.query?.contains("id=eq.1") == true)
    #expect(capture.query?.contains("is_done=eq.true") == true)
  }

  @Test
  func aScopedMutationCanReturnTheRows() async throws {
    let capture = try QueryCapture(body: #"[{"id":1,"task":"done","is_done":false}]"#)
    let rows = try await capture.client.from(Todo.self)
      .update { $0.task = "done" }.where { $0.id.eq(1) }.returning().execute().value
    #expect(rows.map(\.task) == ["done"])
    #expect(capture.query?.contains("id=eq.1") == true)
  }

  struct TodoID: _PostgrestSelection, Equatable {
    typealias Source = Todo
    static let selectString = "id"

    var id: Int
  }

  @Test
  func returningASelectionAsksForOnlyItsColumns() async throws {
    let capture = try QueryCapture(body: #"[{"id":1}]"#)
    let rows = try await capture.client.from(Todo.self)
      .update { $0.task = "done" }.where { $0.id.eq(1) }.returning(TodoID.self).execute().value
    #expect(rows == [TodoID(id: 1)])
    #expect(capture.query?.contains("select=id") == true)
    #expect(capture.query?.contains("id=eq.1") == true)
    #expect(capture.header("Prefer") == "return=representation")
  }

  @Test
  func returningASelectionKeepsTheUpsertResolution() async throws {
    let capture = try QueryCapture(body: #"[{"id":1}]"#)
    _ = try await capture.client.from(Todo.self)
      .upsert(Todo.Draft(task: "a")).returning(TodoID.self).execute()
    #expect(capture.header("Prefer") == "resolution=merge-duplicates,return=representation")
    #expect(capture.query?.contains("select=id") == true)
  }

  @Test
  func returningASelectionDecodesAWriteThatMatchedNoRowAsEmpty() async throws {
    let capture = try QueryCapture(body: "[]")
    let rows = try await capture.client.from(Todo.self)
      .delete().where { $0.id.eq(1) }.returning(TodoID.self).execute().value
    #expect(rows.isEmpty)
  }

  @Test
  func returningAColumnAsksForOnlyThatColumnAndDecodesItsValues() async throws {
    let capture = try QueryCapture(body: #"[{"value":1},{"value":2}]"#)
    let ids = try await capture.client.from(Todo.self)
      .update { $0.isDone = true }.where { $0.isDone.eq(false) }.returning(\.id).execute().value
    #expect(ids == [1, 2])
    #expect(capture.query?.contains("select=value:id") == true)
    #expect(capture.header("Prefer") == "return=representation")
  }

  @Test
  func returningANullableColumnDecodesNullAndAStrippedNullAsNil() async throws {
    let capture = try QueryCapture(body: #"[{"value":null},{"value":"x"},{}]"#)
    let notes = try await capture.client.from(Todo.self)
      .delete().all().returning(\.note).stripNulls().execute().value
    #expect(notes == [nil, "x", nil])
  }

  @Test
  func returningAColumnThenSingleDecodesOneValue() async throws {
    let capture = try QueryCapture(body: #"{"value":1}"#)
    let id = try await capture.client.from(Todo.self)
      .insert(Todo.Draft(task: "a")).returning(\.id).single().execute().value
    #expect(id == 1)
    #expect(capture.header("Accept") == "application/vnd.pgrst.object+json")
  }

  @Test(arguments: [(#"[{"value":1}]"#, 1), ("[]", nil)] as [(String, Int?)])
  func returningAColumnThenMaybeSingleDecodesAtMostOneValue(body: String, id: Int?) async throws {
    let capture = try QueryCapture(body: body)
    let value = try await capture.client.from(Todo.self)
      .update { $0.task = "a" }.where { $0.id.eq(1) }.returning(\.id).maybeSingle().execute()
      .value
    #expect(value == id)
  }

  @Test(arguments: [#"[{"value":null}]"#, "[]"])
  func returningANullableColumnThenMaybeSingleFlattensToNil(body: String) async throws {
    let capture = try QueryCapture(body: body)
    let note: String? =
      try await capture.client.from(Todo.self)
      .update { $0.task = "a" }.where { $0.id.eq(1) }.returning(\.note).maybeSingle().execute()
      .value ?? nil
    #expect(note == nil)
  }

  @Test
  func returningDecodesRows() async throws {
    let capture = try QueryCapture(body: #"[{"id":1,"task":"buy milk","is_done":false}]"#)
    let rows = try await capture.client.from(Todo.self)
      .insert(Todo.Draft(task: "buy milk", isDone: nil)).returning().execute().value
    #expect(rows.first?.task == "buy milk")
  }

  @Test
  func singleRowInsertSendsAnObjectAndNoColumnsParameter() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self)
      .insert(Todo.Draft(task: "buy milk", isDone: nil)).execute()
    #expect(capture.bodyString?.hasPrefix("{") == true)
    #expect(capture.query?.contains("columns") != true)
  }

  @Test
  func bulkInsertSendsEveryRowInOneRequest() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self)
      .insert([Todo.Draft(task: "a", isDone: false), Todo.Draft(task: "b", isDone: false)])
      .execute()
    #expect(capture.httpMethod == "POST")
    #expect(capture.bodyString?.contains("\"task\":\"a\"") == true)
    #expect(capture.bodyString?.contains("\"task\":\"b\"") == true)
    #expect(capture.bodyString?.hasPrefix("[") == true)
  }

  @Test
  func bulkInsertNamesTheUnionOfColumnsAcrossRaggedRows() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self)
      .insert([Todo.Draft(task: "a", isDone: nil), Todo.Draft(task: "b", isDone: true)])
      .execute()
    #expect(capture.query?.contains(#"columns="is_done","task""#) == true)
  }

  @Test
  func bulkInsertOfAnEmptyCollectionWritesNothingRatherThanFailing() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self).insert([Todo.Draft]()).execute()
    #expect(capture.bodyString == "[]")
    #expect(capture.query?.contains("columns") != true)
  }

  @Test
  func bulkInsertTakesAnyCollection() async throws {
    let rows = [Todo.Draft(task: "a"), Todo.Draft(task: "b"), Todo.Draft(task: "c")]
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self).insert(rows[1...]).execute()
    #expect(capture.bodyString?.contains("\"task\":\"a\"") == false)
    #expect(capture.bodyString?.contains("\"task\":\"c\"") == true)
  }

  @Test
  func bulkInsertCanReturnTheRows() async throws {
    let capture = try QueryCapture(
      body: #"[{"id":1,"task":"a","is_done":false},{"id":2,"task":"b","is_done":false}]"#
    )
    let rows = try await capture.client.from(Todo.self)
      .insert([Todo.Draft(task: "a"), Todo.Draft(task: "b")]).returning().execute().value
    #expect(rows.map(\.task) == ["a", "b"])
  }

  @Test
  func bulkUpsertLeavesThePrimaryKeyConflictTargetToTheServer() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self)
      .upsert([Todo.Draft(task: "a"), Todo.Draft(task: "b")]).execute()
    #expect(capture.query?.contains("on_conflict") != true)
    #expect(capture.bodyString?.hasPrefix("[") == true)
  }

  @Test
  func bulkUpsertTakesAnExplicitConflictTarget() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self)
      .upsert([Todo.Draft(task: "a"), Todo.Draft(task: "b")], onConflict: \.task).execute()
    #expect(capture.query?.contains("on_conflict=task") == true)
  }

  @Test
  func bulkUpsertTakesAConflictTargetSpanningSeveralColumns() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self)
      .upsert([Todo.Draft(task: "a")], onConflict: \.id, \.task).execute()
    #expect(capture.query?.contains("on_conflict=id,task") == true)
  }

  @Test
  func bulkUpsertNamesTheUnionOfColumnsAcrossRaggedRows() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self)
      .upsert([Todo.Draft(task: "a", isDone: nil), Todo.Draft(task: "b", isDone: true)])
      .execute()
    #expect(capture.query?.contains(#"columns="is_done","task""#) == true)
  }

  @Test
  func bulkUpsertOfAnEmptyCollectionWritesNothingRatherThanFailing() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self).upsert([Todo.Draft]()).execute()
    #expect(capture.bodyString == "[]")
    #expect(capture.query?.contains("columns") != true)
  }

  static let raggedRows = [Todo.Draft(task: "a", isDone: true), Todo.Draft(task: "b")]

  @Test
  func singleRowInsertSendsNoMissingPreference() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self).insert(Todo.Draft(task: "a")).execute()
    #expect(capture.header("Prefer") == nil)
  }

  @Test
  func singleRowUpsertSendsNoMissingPreference() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self).upsert(Todo.Draft(task: "a")).execute()
    #expect(capture.header("Prefer") == "resolution=merge-duplicates")
  }

  @Test(arguments: [nil, true] as [Bool?])
  func bulkInsertLeavesMissingColumnsToTheServerUnlessAsked(defaultToNull: Bool?) async throws {
    let capture = try QueryCapture()
    let source = capture.client.from(Todo.self)
    if let defaultToNull {
      _ = try await source.insert(Self.raggedRows, defaultToNull: defaultToNull).execute()
    } else {
      _ = try await source.insert(Self.raggedRows).execute()
    }
    #expect(capture.header("Prefer") == nil)
  }

  @Test
  func bulkInsertWithoutDefaultToNullAsksForColumnDefaults() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self)
      .insert(Self.raggedRows, defaultToNull: false).execute()
    #expect(capture.header("Prefer") == "missing=default")
    #expect(capture.query?.contains(#"columns="is_done","task""#) == true)
  }

  @Test
  func bulkInsertMissingPreferenceComposesWithReturningAndCount() async throws {
    let capture = try QueryCapture(body: #"[{"id":1,"task":"a","is_done":true}]"#)
    _ = try await capture.client.from(Todo.self)
      .insert(Self.raggedRows, defaultToNull: false).returning().execute(count: .exact)
    let prefer = capture.header("Prefer") ?? ""
    #expect(prefer.contains("missing=default"))
    #expect(prefer.contains("return=representation"))
    #expect(prefer.contains("count=exact"))
  }

  @Test(arguments: [nil, true] as [Bool?])
  func bulkUpsertLeavesMissingColumnsToTheServerUnlessAsked(defaultToNull: Bool?) async throws {
    let capture = try QueryCapture()
    let source = capture.client.from(Todo.self)
    if let defaultToNull {
      _ = try await source.upsert(Self.raggedRows, defaultToNull: defaultToNull).execute()
    } else {
      _ = try await source.upsert(Self.raggedRows).execute()
    }
    #expect(capture.header("Prefer") == "resolution=merge-duplicates")
  }

  @Test
  func bulkUpsertWithoutDefaultToNullAsksForColumnDefaults() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self)
      .upsert(Self.raggedRows, resolution: .ignoreDuplicates, defaultToNull: false).execute()
    #expect(capture.header("Prefer") == "resolution=ignore-duplicates,missing=default")
  }

  @Test
  func bulkUpsertOnAConflictTargetTakesDefaultToNull() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self)
      .upsert(Self.raggedRows, onConflict: \.task, defaultToNull: false).execute()
    #expect(capture.header("Prefer") == "resolution=merge-duplicates,missing=default")
    #expect(capture.query?.contains("on_conflict=task") == true)
  }

  @Test
  func bulkUpsertOnAConflictTargetLeavesMissingColumnsToTheServerByDefault() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self)
      .upsert(Self.raggedRows, onConflict: \.task).execute()
    #expect(capture.header("Prefer") == "resolution=merge-duplicates")
  }

  @Test
  func maxAffectedComposesWithReturning() async throws {
    let capture = try QueryCapture(body: #"[{"id":1,"task":"done","is_done":true}]"#)
    _ = try await capture.client.from(Todo.self)
      .update { $0.isDone = true }.where { $0.id.eq(1) }
      .maxAffected(5)
      .returning()
      .execute()
    let prefer = capture.header("Prefer") ?? ""
    #expect(prefer.contains("handling=strict"))
    #expect(prefer.contains("max-affected=5"))
    #expect(prefer.contains("return=representation"))
  }

  @Test
  func maxAffectedCalledTwiceReplacesItsOwnValueOnly() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self)
      .update { $0.isDone = true }.where { $0.id.eq(1) }
      .maxAffected(1)
      .maxAffected(5)
      .execute()
    let prefer = capture.header("Prefer") ?? ""
    #expect(prefer.contains("max-affected=5"))
    #expect(prefer.contains("max-affected=1") == false)
    #expect(prefer.contains("handling=strict"))
  }

  @Test
  func maxAffectedOnDelete() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self)
      .delete().where { $0.id.eq(1) }
      .maxAffected(1)
      .execute()
    let prefer = capture.header("Prefer") ?? ""
    #expect(prefer.contains("handling=strict"))
    #expect(prefer.contains("max-affected=1"))
  }

  @Test
  func dryRunSendsTxRollback() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Todo.self)
      .delete().where { $0.id.eq(1) }
      .dryRun()
      .execute()
    #expect(capture.header("Prefer") == "tx=rollback")
  }

  @Test
  func dryRunComposesWithReturningAndMaxAffected() async throws {
    let capture = try QueryCapture(body: #"[{"id":1,"task":"done","is_done":true}]"#)
    _ = try await capture.client.from(Todo.self)
      .update { $0.isDone = true }.where { $0.id.eq(1) }
      .maxAffected(5)
      .dryRun()
      .returning()
      .execute()
    let prefer = capture.header("Prefer") ?? ""
    #expect(prefer.contains("handling=strict"))
    #expect(prefer.contains("max-affected=5"))
    #expect(prefer.contains("tx=rollback"))
    #expect(prefer.contains("return=representation"))
  }
}
