//
//  TableMacroTests.swift
//  Supabase
//
//  Created by Guilherme Souza on 21/08/26.
//

import MacroTesting
import Testing

@testable import PostgrestMacrosPlugin

/// `MacroTesting` expands the macro without its declaration, so `conformingTo:` is always empty
/// here and the recorded extensions carry no inheritance clause. `TableMacroSupportTests` asserts
/// the clause directly.
@Suite(.macros(["Table": TableMacro.self]))
struct TableMacroTests {
  @Test
  func expandsAWritableTable() {
    assertMacro {
      """
      @Table("todos")
      struct Todo {
        @PrimaryKey @Default var id: Int
        var task: String
        @Default var isDone: Bool
        @Column("due_at") var dueDate: Date?
      }
      """
    } expansion: {
      """
      struct Todo {
        @PrimaryKey @Default var id: Int
        var task: String
        @Default var isDone: Bool
        @Column("due_at") var dueDate: Date?
      }

      nonisolated extension Todo {
        static let relationName = "todos"

        typealias Schema = PostgREST._PublicSchema

        static let selectString = "*"

        nonisolated struct Columns: Sendable {
          let id = _PostgrestColumn<Todo, Int>("id")
          let task = _PostgrestColumn<Todo, String>("task")
          let isDone = _PostgrestColumn<Todo, Bool>("is_done")
          let dueDate = _PostgrestNullableColumn<Todo, Date>("due_at")

          init() {
          }
        }

        static let columns = Columns()

        static let primaryKeyColumns: [String] = ["id"]

        nonisolated enum CodingKeys: String, CodingKey {
          case id = "id"
          case task = "task"
          case isDone = "is_done"
          case dueDate = "due_at"
        }

        nonisolated struct Draft: Encodable, Sendable {
          var id: Int?
          var task: String
          var isDone: Bool?
          var dueDate: _PostgresDateWrite?

          nonisolated enum CodingKeys: String, CodingKey {
            case id = "id"
            case task = "task"
            case isDone = "is_done"
            case dueDate = "due_at"
          }

          init(id: Int? = nil, task: String, isDone: Bool? = nil, dueDate: (any _PostgresDateWritable)? = nil) {
            self.id = id
            self.task = task
            self.isDone = isDone
            self.dueDate = dueDate?._postgresDateWrite
          }
        }
      }
      """
    }
  }

  @Test
  func aDateFieldOfTheDraftAcceptsServerTime() {
    assertMacro {
      """
      @Table("events")
      struct Event {
        var startsAt: Date
        var endsAt: Foundation.Date?
        @Default var createdAt: Date
        var tags: [Date]
      }
      """
    } expansion: {
      """
      struct Event {
        var startsAt: Date
        var endsAt: Foundation.Date?
        @Default var createdAt: Date
        var tags: [Date]
      }

      nonisolated extension Event {
        static let relationName = "events"

        typealias Schema = PostgREST._PublicSchema

        static let selectString = "*"

        nonisolated struct Columns: Sendable {
          let startsAt = _PostgrestColumn<Event, Date>("starts_at")
          let endsAt = _PostgrestNullableColumn<Event, Foundation.Date>("ends_at")
          let createdAt = _PostgrestColumn<Event, Date>("created_at")
          let tags = _PostgrestColumn<Event, [Date]>("tags")

          init() {
          }
        }

        static let columns = Columns()

        nonisolated enum CodingKeys: String, CodingKey {
          case startsAt = "starts_at"
          case endsAt = "ends_at"
          case createdAt = "created_at"
          case tags = "tags"
        }

        nonisolated struct Draft: Encodable, Sendable {
          var startsAt: _PostgresDateWrite
          var endsAt: _PostgresDateWrite?
          var createdAt: _PostgresDateWrite?
          var tags: [Date]

          nonisolated enum CodingKeys: String, CodingKey {
            case startsAt = "starts_at"
            case endsAt = "ends_at"
            case createdAt = "created_at"
            case tags = "tags"
          }

          init(startsAt: any _PostgresDateWritable, endsAt: (any _PostgresDateWritable)? = nil, createdAt: (any _PostgresDateWritable)? = nil, tags: [Date]) {
            self.startsAt = startsAt._postgresDateWrite
            self.endsAt = endsAt?._postgresDateWrite
            self.createdAt = createdAt?._postgresDateWrite
            self.tags = tags
          }
        }
      }
      """
    }
  }

  @Test
  func readOnlyTableOmitsTheDraftShape() {
    assertMacro {
      """
      @Table("active_todos", readOnly: true)
      struct ActiveTodo {
        var id: Int
      }
      """
    } expansion: {
      """
      struct ActiveTodo {
        var id: Int
      }

      nonisolated extension ActiveTodo {
        static let relationName = "active_todos"

        typealias Schema = PostgREST._PublicSchema

        static let selectString = "*"

        nonisolated struct Columns: Sendable {
          let id = _PostgrestColumn<ActiveTodo, Int>("id")

          init() {
          }
        }

        static let columns = Columns()

        nonisolated enum CodingKeys: String, CodingKey {
          case id = "id"
        }
      }
      """
    }
  }

  @Test
  func namesWithAQuoteOrABackslashRoundTrip() {
    assertMacro {
      #"""
      @Table(#"we"ird\name"#)
      struct Weird {
        @PrimaryKey @Column(#"say "hi""#) var sayHi: String
        @Column("back\\slash") var backSlash: String
      }
      """#
    } expansion: {
      #"""
      struct Weird {
        @PrimaryKey @Column(#"say "hi""#) var sayHi: String
        @Column("back\\slash") var backSlash: String
      }

      nonisolated extension Weird {
        static let relationName = "we\"ird\\name"

        typealias Schema = PostgREST._PublicSchema

        static let selectString = "*"

        nonisolated struct Columns: Sendable {
          let sayHi = _PostgrestColumn<Weird, String>("say \"hi\"")
          let backSlash = _PostgrestColumn<Weird, String>("back\\slash")

          init() {
          }
        }

        static let columns = Columns()

        static let primaryKeyColumns: [String] = ["say \"hi\""]

        nonisolated enum CodingKeys: String, CodingKey {
          case sayHi = "say \"hi\""
          case backSlash = "back\\slash"
        }

        nonisolated struct Draft: Encodable, Sendable {
          var sayHi: String
          var backSlash: String

          nonisolated enum CodingKeys: String, CodingKey {
            case sayHi = "say \"hi\""
            case backSlash = "back\\slash"
          }

          init(sayHi: String, backSlash: String) {
            self.sayHi = sayHi
            self.backSlash = backSlash
          }
        }
      }
      """#
    }
  }

  @Test
  func aWritableTableWithNoKeyOmitsPrimaryKeyColumns() {
    assertMacro {
      """
      @Table("audit_events")
      struct AuditEvent {
        var action: String
      }
      """
    } expansion: {
      """
      struct AuditEvent {
        var action: String
      }

      nonisolated extension AuditEvent {
        static let relationName = "audit_events"

        typealias Schema = PostgREST._PublicSchema

        static let selectString = "*"

        nonisolated struct Columns: Sendable {
          let action = _PostgrestColumn<AuditEvent, String>("action")

          init() {
          }
        }

        static let columns = Columns()

        nonisolated enum CodingKeys: String, CodingKey {
          case action = "action"
        }

        nonisolated struct Draft: Encodable, Sendable {
          var action: String

          nonisolated enum CodingKeys: String, CodingKey {
            case action = "action"
          }

          init(action: String) {
            self.action = action
          }
        }
      }
      """
    }
  }

  @Test
  func propagatesTheAccessLevel() {
    assertMacro {
      """
      @Table("todos", schema: AppSchema.self)
      public struct Todo {
        @PrimaryKey var id: Int
        var task: String
      }
      """
    } expansion: {
      """
      public struct Todo {
        @PrimaryKey var id: Int
        var task: String
      }

      nonisolated extension Todo {
        public static let relationName = "todos"

        public typealias Schema = AppSchema

        public static let selectString = "*"

        public nonisolated struct Columns: Sendable {
          public let id = _PostgrestColumn<Todo, Int>("id")
          public let task = _PostgrestColumn<Todo, String>("task")

          public init() {
          }
        }

        public static let columns = Columns()

        public static let primaryKeyColumns: [String] = ["id"]

        nonisolated enum CodingKeys: String, CodingKey {
          case id = "id"
          case task = "task"
        }

        public nonisolated struct Draft: Encodable, Sendable {
          public var id: Int
          public var task: String

          nonisolated enum CodingKeys: String, CodingKey {
            case id = "id"
            case task = "task"
          }

          public init(id: Int, task: String) {
            self.id = id
            self.task = task
          }
        }
      }
      """
    }
  }

  @Test
  func skipsComputedAndStaticMembers() {
    assertMacro {
      """
      @Table("todos")
      struct Todo {
        static let table = "todos"
        var htmlURL: String
        var summary: String { htmlURL }
      }
      """
    } expansion: {
      """
      struct Todo {
        static let table = "todos"
        var htmlURL: String
        var summary: String { htmlURL }
      }

      nonisolated extension Todo {
        static let relationName = "todos"

        typealias Schema = PostgREST._PublicSchema

        static let selectString = "*"

        nonisolated struct Columns: Sendable {
          let htmlURL = _PostgrestColumn<Todo, String>("html_url")

          init() {
          }
        }

        static let columns = Columns()

        nonisolated enum CodingKeys: String, CodingKey {
          case htmlURL = "html_url"
        }

        nonisolated struct Draft: Encodable, Sendable {
          var htmlURL: String

          nonisolated enum CodingKeys: String, CodingKey {
            case htmlURL = "html_url"
          }

          init(htmlURL: String) {
            self.htmlURL = htmlURL
          }
        }
      }
      """
    }
  }
  @Test
  func coversEveryBindingInAMultiBindingDeclaration() {
    assertMacro {
      """
      @Table("todos")
      struct Todo {
        @PrimaryKey var id: Int
        var task: String, note: String
        var draft, review: String
      }
      """
    } expansion: {
      """
      struct Todo {
        @PrimaryKey var id: Int
        var task: String, note: String
        var draft, review: String
      }

      nonisolated extension Todo {
        static let relationName = "todos"

        typealias Schema = PostgREST._PublicSchema

        static let selectString = "*"

        nonisolated struct Columns: Sendable {
          let id = _PostgrestColumn<Todo, Int>("id")
          let task = _PostgrestColumn<Todo, String>("task")
          let note = _PostgrestColumn<Todo, String>("note")
          let draft = _PostgrestColumn<Todo, String>("draft")
          let review = _PostgrestColumn<Todo, String>("review")

          init() {
          }
        }

        static let columns = Columns()

        static let primaryKeyColumns: [String] = ["id"]

        nonisolated enum CodingKeys: String, CodingKey {
          case id = "id"
          case task = "task"
          case note = "note"
          case draft = "draft"
          case review = "review"
        }

        nonisolated struct Draft: Encodable, Sendable {
          var id: Int
          var task: String
          var note: String
          var draft: String
          var review: String

          nonisolated enum CodingKeys: String, CodingKey {
            case id = "id"
            case task = "task"
            case note = "note"
            case draft = "draft"
            case review = "review"
          }

          init(id: Int, task: String, note: String, draft: String, review: String) {
            self.id = id
            self.task = task
            self.note = note
            self.draft = draft
            self.review = review
          }
        }
      }
      """
    }
  }

  @Test
  func markersApplyToEveryBindingOfADeclaration() {
    assertMacro {
      """
      @Table("memberships")
      struct Membership {
        @PrimaryKey var userID: Int, teamID: Int
        @Default var isAdmin, isOwner: Bool
      }
      """
    } expansion: {
      """
      struct Membership {
        @PrimaryKey var userID: Int, teamID: Int
        @Default var isAdmin, isOwner: Bool
      }

      nonisolated extension Membership {
        static let relationName = "memberships"

        typealias Schema = PostgREST._PublicSchema

        static let selectString = "*"

        nonisolated struct Columns: Sendable {
          let userID = _PostgrestColumn<Membership, Int>("user_id")
          let teamID = _PostgrestColumn<Membership, Int>("team_id")
          let isAdmin = _PostgrestColumn<Membership, Bool>("is_admin")
          let isOwner = _PostgrestColumn<Membership, Bool>("is_owner")

          init() {
          }
        }

        static let columns = Columns()

        static let primaryKeyColumns: [String] = ["user_id", "team_id"]

        nonisolated enum CodingKeys: String, CodingKey {
          case userID = "user_id"
          case teamID = "team_id"
          case isAdmin = "is_admin"
          case isOwner = "is_owner"
        }

        nonisolated struct Draft: Encodable, Sendable {
          var userID: Int
          var teamID: Int
          var isAdmin: Bool?
          var isOwner: Bool?

          nonisolated enum CodingKeys: String, CodingKey {
            case userID = "user_id"
            case teamID = "team_id"
            case isAdmin = "is_admin"
            case isOwner = "is_owner"
          }

          init(userID: Int, teamID: Int, isAdmin: Bool? = nil, isOwner: Bool? = nil) {
            self.userID = userID
            self.teamID = teamID
            self.isAdmin = isAdmin
            self.isOwner = isOwner
          }
        }
      }
      """
    }
  }

  @Test
  func aGeneratedColumnIsReadOnly() {
    assertMacro {
      """
      @Table("counters")
      struct Counter {
        @PrimaryKey @Generated var id: Int
        var count: Int
        @Generated @Column("updated_at") var updatedAt: Date?
      }
      """
    } expansion: {
      """
      struct Counter {
        @PrimaryKey @Generated var id: Int
        var count: Int
        @Generated @Column("updated_at") var updatedAt: Date?
      }

      nonisolated extension Counter {
        static let relationName = "counters"

        typealias Schema = PostgREST._PublicSchema

        static let selectString = "*"

        nonisolated struct Columns: Sendable {
          let id = _PostgrestGeneratedColumn<Counter, Int, _PostgrestNotNull>("id")
          let count = _PostgrestColumn<Counter, Int>("count")
          let updatedAt = _PostgrestGeneratedColumn<Counter, Date, _PostgrestNullable>("updated_at")

          init() {
          }
        }

        static let columns = Columns()

        static let primaryKeyColumns: [String] = ["id"]

        nonisolated enum CodingKeys: String, CodingKey {
          case id = "id"
          case count = "count"
          case updatedAt = "updated_at"
        }

        nonisolated struct Draft: Encodable, Sendable {
          var count: Int

          nonisolated enum CodingKeys: String, CodingKey {
            case count = "count"
          }

          init(count: Int) {
            self.count = count
          }
        }
      }
      """
    }
  }

  @Test
  func includesAStoredPropertyWithObservers() {
    assertMacro {
      """
      @Table("todos")
      struct Todo {
        @PrimaryKey var id: Int
        var task: String = "" {
          didSet { print(task) }
        }
        var count: Int {
          task.count
        }
      }
      """
    } expansion: {
      """
      struct Todo {
        @PrimaryKey var id: Int
        var task: String = "" {
          didSet { print(task) }
        }
        var count: Int {
          task.count
        }
      }

      nonisolated extension Todo {
        static let relationName = "todos"

        typealias Schema = PostgREST._PublicSchema

        static let selectString = "*"

        nonisolated struct Columns: Sendable {
          let id = _PostgrestColumn<Todo, Int>("id")
          let task = _PostgrestColumn<Todo, String>("task")

          init() {
          }
        }

        static let columns = Columns()

        static let primaryKeyColumns: [String] = ["id"]

        nonisolated enum CodingKeys: String, CodingKey {
          case id = "id"
          case task = "task"
        }

        nonisolated struct Draft: Encodable, Sendable {
          var id: Int
          var task: String

          nonisolated enum CodingKeys: String, CodingKey {
            case id = "id"
            case task = "task"
          }

          init(id: Int, task: String) {
            self.id = id
            self.task = task
          }
        }
      }
      """
    }
  }

  @Test
  func draftCarriesACompoundPrimaryKey() {
    assertMacro {
      """
      @Table("user_roles")
      struct UserRole {
        @PrimaryKey var userID: UUID
        @PrimaryKey var roleID: UUID
        var grantedAt: Date
      }
      """
    } expansion: {
      """
      struct UserRole {
        @PrimaryKey var userID: UUID
        @PrimaryKey var roleID: UUID
        var grantedAt: Date
      }

      nonisolated extension UserRole {
        static let relationName = "user_roles"

        typealias Schema = PostgREST._PublicSchema

        static let selectString = "*"

        nonisolated struct Columns: Sendable {
          let userID = _PostgrestColumn<UserRole, UUID>("user_id")
          let roleID = _PostgrestColumn<UserRole, UUID>("role_id")
          let grantedAt = _PostgrestColumn<UserRole, Date>("granted_at")

          init() {
          }
        }

        static let columns = Columns()

        static let primaryKeyColumns: [String] = ["user_id", "role_id"]

        nonisolated enum CodingKeys: String, CodingKey {
          case userID = "user_id"
          case roleID = "role_id"
          case grantedAt = "granted_at"
        }

        nonisolated struct Draft: Encodable, Sendable {
          var userID: UUID
          var roleID: UUID
          var grantedAt: _PostgresDateWrite

          nonisolated enum CodingKeys: String, CodingKey {
            case userID = "user_id"
            case roleID = "role_id"
            case grantedAt = "granted_at"
          }

          init(userID: UUID, roleID: UUID, grantedAt: any _PostgresDateWritable) {
            self.userID = userID
            self.roleID = roleID
            self.grantedAt = grantedAt._postgresDateWrite
          }
        }
      }
      """
    }
  }

  @Test
  func draftOnATableThatIsNothingButACompoundKey() {
    assertMacro {
      """
      @Table("user_roles")
      struct UserRole {
        @PrimaryKey var userID: UUID
        @PrimaryKey var roleID: UUID
      }
      """
    } expansion: {
      """
      struct UserRole {
        @PrimaryKey var userID: UUID
        @PrimaryKey var roleID: UUID
      }

      nonisolated extension UserRole {
        static let relationName = "user_roles"

        typealias Schema = PostgREST._PublicSchema

        static let selectString = "*"

        nonisolated struct Columns: Sendable {
          let userID = _PostgrestColumn<UserRole, UUID>("user_id")
          let roleID = _PostgrestColumn<UserRole, UUID>("role_id")

          init() {
          }
        }

        static let columns = Columns()

        static let primaryKeyColumns: [String] = ["user_id", "role_id"]

        nonisolated enum CodingKeys: String, CodingKey {
          case userID = "user_id"
          case roleID = "role_id"
        }

        nonisolated struct Draft: Encodable, Sendable {
          var userID: UUID
          var roleID: UUID

          nonisolated enum CodingKeys: String, CodingKey {
            case userID = "user_id"
            case roleID = "role_id"
          }

          init(userID: UUID, roleID: UUID) {
            self.userID = userID
            self.roleID = roleID
          }
        }
      }
      """
    }
  }
  @Test
  func acceptsTheOptionalSpellingOfAnOptional() {
    assertMacro {
      """
      @Table("todos")
      struct Todo {
        @PrimaryKey @Default var id: Int
        var task: String
        var note: Optional<String>
        @Default var tag: Optional<String>
      }
      """
    } expansion: {
      """
      struct Todo {
        @PrimaryKey @Default var id: Int
        var task: String
        var note: Optional<String>
        @Default var tag: Optional<String>
      }

      nonisolated extension Todo {
        static let relationName = "todos"

        typealias Schema = PostgREST._PublicSchema

        static let selectString = "*"

        nonisolated struct Columns: Sendable {
          let id = _PostgrestColumn<Todo, Int>("id")
          let task = _PostgrestColumn<Todo, String>("task")
          let note = _PostgrestNullableColumn<Todo, String>("note")
          let tag = _PostgrestNullableColumn<Todo, String>("tag")

          init() {
          }
        }

        static let columns = Columns()

        static let primaryKeyColumns: [String] = ["id"]

        nonisolated enum CodingKeys: String, CodingKey {
          case id = "id"
          case task = "task"
          case note = "note"
          case tag = "tag"
        }

        nonisolated struct Draft: Encodable, Sendable {
          var id: Int?
          var task: String
          var note: Optional<String>
          var tag: Optional<String>

          nonisolated enum CodingKeys: String, CodingKey {
            case id = "id"
            case task = "task"
            case note = "note"
            case tag = "tag"
          }

          init(id: Int? = nil, task: String, note: Optional<String> = nil, tag: Optional<String> = nil) {
            self.id = id
            self.task = task
            self.note = note
            self.tag = tag
          }
        }
      }
      """
    }
  }

  @Test
  func aDayFieldOfADraftTakesADayOrServerTime() {
    assertMacro {
      """
      @Table("tasks")
      struct Task {
        var dueOn: _PostgresDate
        var doneOn: PostgREST._PostgresDate?
        var skipOn: Supabase._PostgresDate?
      }
      """
    } expansion: {
      """
      struct Task {
        var dueOn: _PostgresDate
        var doneOn: PostgREST._PostgresDate?
        var skipOn: Supabase._PostgresDate?
      }

      nonisolated extension Task {
        static let relationName = "tasks"

        typealias Schema = PostgREST._PublicSchema

        static let selectString = "*"

        nonisolated struct Columns: Sendable {
          let dueOn = _PostgrestColumn<Task, _PostgresDate>("due_on")
          let doneOn = _PostgrestNullableColumn<Task, PostgREST._PostgresDate>("done_on")
          let skipOn = _PostgrestNullableColumn<Task, Supabase._PostgresDate>("skip_on")

          init() {
          }
        }

        static let columns = Columns()

        nonisolated enum CodingKeys: String, CodingKey {
          case dueOn = "due_on"
          case doneOn = "done_on"
          case skipOn = "skip_on"
        }

        nonisolated struct Draft: Encodable, Sendable {
          var dueOn: _PostgresDayWrite
          var doneOn: _PostgresDayWrite?
          var skipOn: _PostgresDayWrite?

          nonisolated enum CodingKeys: String, CodingKey {
            case dueOn = "due_on"
            case doneOn = "done_on"
            case skipOn = "skip_on"
          }

          init(dueOn: any _PostgresDayWritable, doneOn: (any _PostgresDayWritable)? = nil, skipOn: (any _PostgresDayWritable)? = nil) {
            self.dueOn = dueOn._postgresDayWrite
            self.doneOn = doneOn?._postgresDayWrite
            self.skipOn = skipOn?._postgresDayWrite
          }
        }
      }
      """
    }
  }

  @Test
  func expandsAColumnsNamespace() {
    assertMacro {
      """
      @Table("todos")
      struct Todo {
        var id: Int
        @Column("due_at") var dueDate: Date?
      }
      """
    } expansion: {
      """
      struct Todo {
        var id: Int
        @Column("due_at") var dueDate: Date?
      }

      nonisolated extension Todo {
        static let relationName = "todos"

        typealias Schema = PostgREST._PublicSchema

        static let selectString = "*"

        nonisolated struct Columns: Sendable {
          let id = _PostgrestColumn<Todo, Int>("id")
          let dueDate = _PostgrestNullableColumn<Todo, Date>("due_at")

          init() {
          }
        }

        static let columns = Columns()

        nonisolated enum CodingKeys: String, CodingKey {
          case id = "id"
          case dueDate = "due_at"
        }

        nonisolated struct Draft: Encodable, Sendable {
          var id: Int
          var dueDate: _PostgresDateWrite?

          nonisolated enum CodingKeys: String, CodingKey {
            case id = "id"
            case dueDate = "due_at"
          }

          init(id: Int, dueDate: (any _PostgresDateWritable)? = nil) {
            self.id = id
            self.dueDate = dueDate?._postgresDateWrite
          }
        }
      }
      """
    }
  }
}
