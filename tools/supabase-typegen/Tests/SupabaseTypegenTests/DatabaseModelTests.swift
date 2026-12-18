//
//  DatabaseModelTests.swift
//  SupabaseTypegenTests
//
//  Created by Guilherme Souza on 08/10/26.
//

import Foundation
import Testing

@testable import SupabaseTypegen

@Suite
struct DatabaseModelTests {
  private func model(_ data: Data, schemas: [String] = []) throws -> DatabaseModel {
    try DatabaseModel(decodeGeneratorMetadata(data), schemas: schemas)
  }

  private func relation(_ model: DatabaseModel, _ schema: String, _ name: String) throws
    -> DatabaseModel.Relation
  {
    try #require(model.relations.first { $0.name == QualifiedName(schema: schema, name: name) })
  }

  @Test
  func relationsAreSortedBySchemaThenName() throws {
    let names = try model(Fixture.postgrestTypegen).relations.map(\.name)
    #expect(names == names.sorted())
    #expect(names.first == QualifiedName(schema: "inventory", name: "items"))
    #expect(names.count == 17 + 5 + 1 + 1)
  }

  @Test
  func everyCollectionIsARelationOfItsKind() throws {
    let model = try model(Fixture.postgrestTypegen)
    #expect(try relation(model, "public", "todos").kind == .table)
    #expect(
      try relation(model, "public", "todos_view").kind
        == .view(isInsertEnabled: true, isUpdateEnabled: true))
    #expect(
      try relation(model, "public", "user_todos_summary_view").kind
        == .view(isInsertEnabled: false, isUpdateEnabled: false))
    #expect(try relation(model, "public", "todos_matview").kind == .materializedView)
    #expect(try relation(model, "public", "foreign_table").kind == .foreignTable)
  }

  @Test
  func rpcFunctionsAreThoseOfTheSelectedSchemas() throws {
    let hostile = Fixture.data("hostile_metadata")
    let all = try #require(model(hostile).rpcFunctions)
    #expect(Set(all.map(\.name.schema)) == ["date", "inventory", #"my"schema"#, "public"])
    let names = all.map(\.name)
    #expect(names == names.sorted())

    let selected = try #require(model(hostile, schemas: ["public", "date"]).rpcFunctions)
    #expect(Set(selected.map(\.name.schema)) == ["date", "public"])
  }

  @Test
  func rpcOverloadsResolveTheirRelationsAndEnums() throws {
    let functions = try #require(model(Fixture.integration).rpcFunctions)
    let messageById = try #require(functions.first { $0.name.name == "message_by_id" })
    #expect(
      messageById.overloads.first?.returnRelation
        == QualifiedName(schema: "public", name: "messages"))
    #expect(messageById.overloads.first?.returnsRelationRows == true)

    let messageIds = try #require(functions.first { $0.name.name == "message_ids" })
    let statuses = try #require(messageIds.overloads.first?.arguments.first?.type)
    #expect(statuses.name == QualifiedName(schema: "public", name: "_user_status"))
    #expect(statuses.enumID != nil)
  }

  @Test
  func rpcFunctionsAreNilWhenTheDocumentPredatesThem() throws {
    let data = Fixture.integration { object in
      object["rpcFunctions"] = nil
    }
    #expect(try model(data).rpcFunctions == nil)
  }

  @Test
  func viewFlagsFallBackToIsUpdatable() throws {
    func kind(isUpdatable: Bool, isInsertEnabled: Bool?) throws -> DatabaseModel.Relation.Kind {
      let data = Fixture.integration { object in
        var view = (object["views"] as! [[String: Any]])
          .first { $0["name"] as? String == "updatable_view" }!
        view["is_updatable"] = isUpdatable
        view["is_insert_enabled"] = isInsertEnabled
        view["is_update_enabled"] = nil
        object["views"] = [view]
      }
      return try relation(model(data), "public", "updatable_view").kind
    }
    #expect(
      try kind(isUpdatable: false, isInsertEnabled: nil)
        == .view(isInsertEnabled: false, isUpdateEnabled: false))
    #expect(
      try kind(isUpdatable: true, isInsertEnabled: false)
        == .view(isInsertEnabled: false, isUpdateEnabled: true))
  }

  @Test
  func columnsAreInOrdinalOrderWithTheirMetadata() throws {
    let counters = try relation(model(Fixture.integration), "public", "counters")
    #expect(
      counters.columns == [
        .init(
          name: "id", format: "int4", typeSchema: "pg_catalog", enumID: nil, hasDefault: false,
          identityGeneration: .always, isGenerated: false, isNullable: false),
        .init(
          name: "count", format: "int4", typeSchema: "pg_catalog", enumID: nil, hasDefault: false,
          identityGeneration: nil, isGenerated: false, isNullable: false),
        .init(
          name: "doubled", format: "int4", typeSchema: "pg_catalog", enumID: nil, hasDefault: true,
          identityGeneration: nil, isGenerated: true, isNullable: true),
      ])
  }

  @Test
  func primaryKeyIsInColumnOrder() throws {
    let model = try model(Fixture.postgrestTypegen)
    #expect(try relation(model, "public", "events").primaryKey == ["id", "created_at"])
    #expect(
      try relation(model, "public", "table_with_primary_key_other_than_id").primaryKey
        == ["other_id"])
    #expect(try relation(model, "public", "empty").primaryKey == [])
    #expect(try relation(model, "public", "todos_view").primaryKey == [])
  }

  @Test
  func enumsAreKeyedByTypeIDAndResolvedPerSchema() throws {
    let model = try model(Fixture.postgrestTypegen)
    let enumNames = Set(model.enums.values.map(\.name))
    #expect(
      enumNames == [
        QualifiedName(schema: "inventory", name: "user_status"),
        QualifiedName(schema: "public", name: "meme_status"),
        QualifiedName(schema: "public", name: "mood"),
        QualifiedName(schema: "public", name: "user_status"),
      ])
    for (id, enumType) in model.enums {
      #expect(enumType.id == id)
    }

    func statusEnum(_ schema: String, _ table: String) throws -> DatabaseModel.EnumType {
      let columns = try relation(model, schema, table).columns
      let enumID = try #require(columns.first { $0.name == "status" }?.enumID)
      return try #require(model.enums[enumID])
    }
    #expect(
      try statusEnum("inventory", "users").name
        == QualifiedName(schema: "inventory", name: "user_status"))
    #expect(
      try statusEnum("public", "users").name
        == QualifiedName(schema: "public", name: "user_status"))
  }

  @Test
  func enumValuesAreInDeclarationOrder() throws {
    let model = try model(Fixture.integration)
    #expect(model.enums.values.map(\.values) == [["ONLINE", "OFFLINE"]])
  }

  @Test
  func functionsAttachToTheRelationOfTheirSingleArgument() throws {
    let model = try model(Fixture.integration)
    let channels = try relation(model, "public", "channels")
    let messages = QualifiedName(schema: "public", name: "messages")
    #expect(
      channels.functions.map(\.name.name) == ["channel_messages", "first_message", "shouted_slug"])

    let channelMessages = channels.functions[0]
    #expect(channelMessages.signature == "channels")
    #expect(channelMessages.returnsRow)
    #expect(channelMessages.returnRelation == messages)
    #expect(channelMessages.isSetReturning)
    #expect(channelMessages.rows == 1000)

    let firstMessage = channels.functions[1]
    #expect(firstMessage.returnRelation == messages)
    #expect(!firstMessage.isSetReturning)

    let shoutedSlug = channels.functions[2]
    #expect(shoutedSlug.returnType == QualifiedName(schema: "pg_catalog", name: "text"))
    #expect(!shoutedSlug.returnsRow)
    #expect(shoutedSlug.returnRelation == nil)

    let attached = model.relations.flatMap(\.functions).count
    #expect(attached == 3)
  }

  @Test
  func defaultSelectsEveryDocumentSchema() throws {
    #expect(try model(Fixture.postgrestTypegen).schemas == ["inventory", "public"])
  }

  @Test
  func schemaSelectionKeepsOnlyThoseRelations() throws {
    let model = try model(Fixture.postgrestTypegen, schemas: ["inventory"])
    #expect(model.schemas == ["inventory"])
    #expect(
      model.relations.map(\.name) == [
        QualifiedName(schema: "inventory", name: "items"),
        QualifiedName(schema: "inventory", name: "users"),
      ])
    #expect(model.enums.count == 4)
  }

  @Test(arguments: [Fixture.integration, Fixture.postgrestTypegen])
  func modelDoesNotDependOnDocumentOrder(document: Data) throws {
    var reversed = try decodeGeneratorMetadata(document)
    reversed.schemas.reverse()
    reversed.tables.reverse()
    reversed.views.reverse()
    reversed.materializedViews.reverse()
    reversed.foreignTables.reverse()
    reversed.columns.reverse()
    reversed.primaryKeys.reverse()
    reversed.functions.reverse()
    reversed.types.reverse()

    #expect(DatabaseModel(reversed) == (try model(document)))
  }

  @Test
  func hasDefaultIsTheDocumentsFieldElseANonNullDefaultValue() throws {
    func column(_ name: String, defaultValue: Any, hasDefault: Bool?) -> [String: Any] {
      var column: [String: Any] = [
        "table_id": 1, "ordinal_position": 1, "name": name, "format": "int4",
        "type_schema": "pg_catalog", "default_value": defaultValue,
        "identity_generation": NSNull(), "is_generated": false, "is_nullable": false,
      ]
      column["has_default"] = hasDefault
      return column
    }
    let data = Fixture.integration { object in
      object["tables"] = [["id": 1, "schema": "public", "name": "t"]]
      for key in ["views", "materializedViews", "foreignTables", "primaryKeys", "functions"] {
        object[key] = [Any]()
      }
      object["columns"] = [
        column("marked", defaultValue: NSNull(), hasDefault: true),
        column("unmarked", defaultValue: NSNull(), hasDefault: false),
        column("default_only", defaultValue: "0", hasDefault: nil),
        column("neither", defaultValue: NSNull(), hasDefault: nil),
        column("default_unmarked", defaultValue: "0", hasDefault: false),
      ]
    }
    let columns = try relation(model(data), "public", "t").columns
    #expect(
      Dictionary(uniqueKeysWithValues: columns.map { ($0.name, $0.hasDefault) }) == [
        "marked": true, "unmarked": false, "default_only": true, "neither": false,
        "default_unmarked": false,
      ])
  }

  @Test
  func everyColumnOfAViewThatAcceptsInsertsHasADefault() throws {
    let model = try model(Fixture.integration)
    let view = try relation(model, "public", "note_summaries")
    #expect(view.kind == .view(isInsertEnabled: true, isUpdateEnabled: false))
    #expect(view.columns.map(\.hasDefault) == [true, true, true])

    let readOnly = try relation(
      self.model(Fixture.postgrestTypegen), "public", "user_todos_summary_view")
    #expect(readOnly.columns.contains { !$0.hasDefault })
  }

  @Test
  func columnOfAnUpdateOnlyViewKeepsItsOwnDefault() throws {
    let data = Fixture.integration { object in
      object["views"] = [
        [
          "id": 1, "schema": "public", "name": "v", "is_updatable": false,
          "is_insert_enabled": false, "is_update_enabled": true, "comment": NSNull(),
        ]
      ]
      for key in ["tables", "materializedViews", "foreignTables", "primaryKeys", "functions"] {
        object[key] = [Any]()
      }
      object["columns"] = [
        [
          "table_id": 1, "ordinal_position": 1, "name": "c", "format": "int4",
          "type_schema": "pg_catalog", "default_value": NSNull(), "has_default": false,
          "identity_generation": NSNull(), "is_generated": false, "is_nullable": false,
        ]
      ]
    }
    let view = try relation(model(data), "public", "v")
    #expect(view.kind == .view(isInsertEnabled: false, isUpdateEnabled: true))
    #expect(view.columns.map(\.hasDefault) == [false])
  }
}
