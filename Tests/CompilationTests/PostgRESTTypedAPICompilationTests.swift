#if canImport(CompilationTesting)
  import CompilationTesting
  import Testing

  /// Misuses of the typed PostgREST API that must not compile.
  struct PostgRESTTypedAPICompilationTests {
    /// A generated Draft takes a `date` column as `any _PostgresDayWritable`: a day or
    /// `.serverTime`. A `Date` is an instant, not a day.
    @Test func dateToDayColumn() async {
      await assertCompilation {
        """
        import Foundation
        @_spi(Experimental) import PostgREST

        func draft(dueOn: any _PostgresDayWritable) {}

        let forbidden: Void = draft(dueOn: Date())
        """
      } diagnostics: {
        """
        import Foundation
        @_spi(Experimental) import PostgREST

        func draft(dueOn: any _PostgresDayWritable) {}

        let forbidden: Void = draft(dueOn: Date())
                                           ˄
                                           ╰─ error: argument type 'Date' does not conform to expected type '_PostgresDayWritable'
                                           ╰─ fix-it: as! _PostgresDayWritable
        """
      }
    }

    /// A generated Draft takes a `timestamp` or `timestamptz` column as
    /// `any _PostgresDateWritable`. A `_PostgresDate` is a day, not an instant.
    @Test func dayToTimestampColumn() async {
      await assertCompilation {
        """
        @_spi(Experimental) import PostgREST

        func draft(startsAt: any _PostgresDateWritable) {}

        let forbidden: Void = draft(startsAt: _PostgresDate(year: 2026, month: 12, day: 1))
        """
      } diagnostics: {
        """
        @_spi(Experimental) import PostgREST

        func draft(startsAt: any _PostgresDateWritable) {}

        let forbidden: Void = draft(startsAt: _PostgresDate(year: 2026, month: 12, day: 1))
                                              ˄
                                              ╰─ error: argument type '_PostgresDate' does not conform to expected type '_PostgresDateWritable'
                                              ╰─ fix-it: as! _PostgresDateWritable
        """
      }
    }

    /// A typed update takes a day or `.serverTime` for a `date` column, never a write built from
    /// a `Date`. `update.dueOn = …` reaches the same subscripts, but the compiler gives no usable
    /// diagnostic for it, so the subscript is spelled out.
    @Test func dateWriteToDayColumnUpdate() async {
      await assertCompilation {
        #"""
        import Foundation
        @_spi(Experimental) import PostgREST

        struct Task: _PostgrestWritableRelation {
          static let relationName = "tasks"
          static let selectString = "*"

          var dueOn: _PostgresDate

          struct Columns: Sendable {
            let dueOn = _PostgrestColumn<Task, _PostgresDate>("due_on")
          }

          static let columns = Columns()

          struct Draft: Encodable, Sendable {}
        }

        func assign(_ update: inout _PostgrestUpdate<Task>) {
          update[dynamicMember: \Task.Columns.dueOn] = Date()._postgresDateWrite
        }
        """#
      } diagnostics: {
        #"""
        import Foundation
        @_spi(Experimental) import PostgREST

        struct Task: _PostgrestWritableRelation {
          static let relationName = "tasks"
          static let selectString = "*"

          var dueOn: _PostgresDate

          struct Columns: Sendable {
            let dueOn = _PostgrestColumn<Task, _PostgresDate>("due_on")
          }

          static let columns = Columns()

          struct Draft: Encodable, Sendable {}
        }

        func assign(_ update: inout _PostgrestUpdate<Task>) {
          update[dynamicMember: \Task.Columns.dueOn] = Date()._postgresDateWrite
                                ˄
                                ╰─ error: cannot convert value of type 'KeyPath<Task.Columns, _PostgrestColumn<Task, _PostgresDate>>' (aka 'KeyPath<Task.Columns, _PostgrestStoredColumn<Task, _PostgresDate, _PostgrestNotNull>>') to expected argument type 'KeyPath<Task.Columns, _PostgrestStoredColumn<Task, Date, _PostgrestNotNull>>'
                                ╰─ note: arguments to generic parameter 'Value' ('_PostgresDate' and 'Date') are expected to be equal
        }
        """#
      }
    }

    /// A JSON path applies only to a `json` or `jsonb` column.
    @Test func jsonPathOnNonJSONColumn() async {
      await assertCompilation {
        """
        @_spi(Experimental) import PostgREST

        struct Task: _PostgrestRelation {
          static let relationName = "tasks"
          static let selectString = "*"

          var id: Int

          struct Columns: Sendable {
            let estimate = _PostgrestColumn<Task, _PostgresInterval>("estimate")
          }

          static let columns = Columns()
        }

        let forbidden = Task.columns.estimate.jsonText("hours")
        """
      } diagnostics: {
        """
        @_spi(Experimental) import PostgREST

        struct Task: _PostgrestRelation {
          static let relationName = "tasks"
          static let selectString = "*"

          var id: Int

          struct Columns: Sendable {
            let estimate = _PostgrestColumn<Task, _PostgresInterval>("estimate")
          }

          static let columns = Columns()
        }

        let forbidden = Task.columns.estimate.jsonText("hours")
                                              ˄
                                              ╰─ error: referencing instance method 'jsonText' on '_PostgrestColumnExpression' requires the types '_PostgresInterval' and 'JSONValue' be equivalent
        """
      }
    }

    /// An `or` filter joins filters on one relation. It cannot mix the parent with an embedded
    /// relation.
    @Test func parentOrEmbeddedFilter() async {
      await assertCompilation {
        """
        @_spi(Experimental) import PostgREST

        struct Todo: _PostgrestRelation {
          static let relationName = "todos"
          static let selectString = "*"

          var id: Int

          struct Columns: Sendable {
            let isDone = _PostgrestColumn<Todo, Bool>("is_done")
          }

          static let columns = Columns()
        }

        struct Comment: _PostgrestRelation {
          static let relationName = "comments"
          static let selectString = "*"

          var id: Int

          struct Columns: Sendable {
            let approved = _PostgrestColumn<Comment, Bool>("approved")
          }

          static let columns = Columns()
        }

        let forbidden = Todo.columns.isDone.eq(false) || Comment.columns.approved.eq(true)
        """
      } diagnostics: {
        """
        @_spi(Experimental) import PostgREST

        struct Todo: _PostgrestRelation {
          static let relationName = "todos"
          static let selectString = "*"

          var id: Int

          struct Columns: Sendable {
            let isDone = _PostgrestColumn<Todo, Bool>("is_done")
          }

          static let columns = Columns()
        }

        struct Comment: _PostgrestRelation {
          static let relationName = "comments"
          static let selectString = "*"

          var id: Int

          struct Columns: Sendable {
            let approved = _PostgrestColumn<Comment, Bool>("approved")
          }

          static let columns = Columns()
        }

        let forbidden = Todo.columns.isDone.eq(false) || Comment.columns.approved.eq(true)
                                                                                  ˄
                                                                                  ╰─ error: cannot convert value of type '_PostgrestFilter<Comment>' to expected argument type '_PostgrestFilter<Todo>'
                                                                                  ╰─ note: arguments to generic parameter 'R' ('Comment' and 'Todo') are expected to be equal
        """
      }
    }

    /// A write returns rows of its own relation. It cannot return a selection declared against
    /// another relation.
    @Test func returningSelectionOfAnotherRelation() async {
      await assertCompilation {
        """
        @_spi(Experimental) import PostgREST

        struct Todo: _PostgrestWritableRelation {
          static let relationName = "todos"
          static let selectString = "*"

          var id: Int

          struct Columns: Sendable {
            let id = _PostgrestColumn<Todo, Int>("id")
          }

          static let columns = Columns()

          struct Draft: Encodable, Sendable {}
        }

        struct Comment: _PostgrestRelation {
          static let relationName = "comments"
          static let selectString = "*"

          var id: Int

          struct Columns: Sendable {}

          static let columns = Columns()
        }

        struct CommentID: _PostgrestSelection {
          typealias Source = Comment
          static let selectString = "id"

          var id: Int
        }

        func forbidden(_ client: PostgrestClient) {
          _ = client.from(Todo.self).delete().where { $0.id.eq(1) }.returning(CommentID.self)
        }
        """
      } diagnostics: {
        """
        @_spi(Experimental) import PostgREST

        struct Todo: _PostgrestWritableRelation {
          static let relationName = "todos"
          static let selectString = "*"

          var id: Int

          struct Columns: Sendable {
            let id = _PostgrestColumn<Todo, Int>("id")
          }

          static let columns = Columns()

          struct Draft: Encodable, Sendable {}
        }

        struct Comment: _PostgrestRelation {
          static let relationName = "comments"
          static let selectString = "*"

          var id: Int

          struct Columns: Sendable {}

          static let columns = Columns()
        }

        struct CommentID: _PostgrestSelection {
          typealias Source = Comment
          static let selectString = "id"

          var id: Int
        }

        func forbidden(_ client: PostgrestClient) {
          _ = client.from(Todo.self).delete().where { $0.id.eq(1) }.returning(CommentID.self)
                                                                    ˄
                                                                    ╰─ error: instance method 'returning' requires the types 'Todo' and 'CommentID.Source' (aka 'Comment') be equivalent
        }
        """
      }
    }

    /// A nullable column returns `[Value?]`. Reading it as `[Value]` would throw on a `NULL`, after
    /// the write is committed.
    @Test func returningNullableColumnAsNotNull() async {
      await assertCompilation {
        #"""
        @_spi(Experimental) import PostgREST

        struct Todo: _PostgrestWritableRelation {
          static let relationName = "todos"
          static let selectString = "*"

          var id: Int
          var note: String?

          struct Columns: Sendable {
            let id = _PostgrestColumn<Todo, Int>("id")
            let note = _PostgrestNullableColumn<Todo, String>("note")
          }

          static let columns = Columns()

          struct Draft: Encodable, Sendable {}
        }

        func forbidden(_ client: PostgrestClient) async throws {
          let _: [String] = try await client.from(Todo.self)
            .delete().where { $0.id.eq(1) }.returning(\.note).execute().value
        }
        """#
      } diagnostics: {
        #"""
        @_spi(Experimental) import PostgREST

        struct Todo: _PostgrestWritableRelation {
          static let relationName = "todos"
          static let selectString = "*"

          var id: Int
          var note: String?

          struct Columns: Sendable {
            let id = _PostgrestColumn<Todo, Int>("id")
            let note = _PostgrestNullableColumn<Todo, String>("note")
          }

          static let columns = Columns()

          struct Draft: Encodable, Sendable {}
        }

        func forbidden(_ client: PostgrestClient) async throws {
          let _: [String] = try await client.from(Todo.self)
            .delete().where { $0.id.eq(1) }.returning(\.note).execute().value
                                            ˄
                                            ╰─ error: 'returning' is unavailable: this column can be NULL, so each value is optional; after 'maybeSingle()', add '?? nil'
        }
        """#
      }
    }

    /// A `tstzrange` filter rejects a `daterange`, though both hold points in time.
    @Test func rangeFilterOnSiblingRangeType() async {
      await assertCompilation {
        """
        @_spi(Experimental) import PostgREST

        struct Booking: _PostgrestRelation {
          static let relationName = "bookings"
          static let selectString = "*"

          var id: Int

          struct Columns: Sendable {
            let stay = _PostgrestColumn<Booking, _PostgresRange<_TSTZRange>>("stay")
          }

          static let columns = Columns()
        }

        let forbidden = Booking.columns.stay.overlapsRange(
          _PostgresRange<_DateRange>("[2024-01-01,2024-02-01)"))
        """
      } diagnostics: {
        """
        @_spi(Experimental) import PostgREST

        struct Booking: _PostgrestRelation {
          static let relationName = "bookings"
          static let selectString = "*"

          var id: Int

          struct Columns: Sendable {
            let stay = _PostgrestColumn<Booking, _PostgresRange<_TSTZRange>>("stay")
          }

          static let columns = Columns()
        }

        let forbidden = Booking.columns.stay.overlapsRange(
          _PostgresRange<_DateRange>("[2024-01-01,2024-02-01)"))
          ˄
          ╰─ error: cannot convert value of type '_PostgresRange<_DateRange>' to expected argument type '_PostgresRange<_TSTZRange>'
          ╰─ note: arguments to generic parameter 'Bound' ('_DateRange' and '_TSTZRange') are expected to be equal
        """
      }
    }

    /// A `daterange` filter rejects an `int4range`.
    @Test func rangeFilterOnWrongColumn() async {
      await assertCompilation {
        """
        @_spi(Experimental) import PostgREST

        struct Booking: _PostgrestRelation {
          static let relationName = "bookings"
          static let selectString = "*"

          var id: Int

          struct Columns: Sendable {
            let stay = _PostgrestColumn<Booking, _PostgresRange<_DateRange>>("stay")
          }

          static let columns = Columns()
        }

        let forbidden = Booking.columns.stay.overlapsRange(_PostgresRange<_Int4Range>("[1,10)"))
        """
      } diagnostics: {
        """
        @_spi(Experimental) import PostgREST

        struct Booking: _PostgrestRelation {
          static let relationName = "bookings"
          static let selectString = "*"

          var id: Int

          struct Columns: Sendable {
            let stay = _PostgrestColumn<Booking, _PostgresRange<_DateRange>>("stay")
          }

          static let columns = Columns()
        }

        let forbidden = Booking.columns.stay.overlapsRange(_PostgresRange<_Int4Range>("[1,10)"))
                                                           ˄
                                                           ╰─ error: cannot convert value of type '_PostgresRange<_Int4Range>' to expected argument type '_PostgresRange<_DateRange>'
                                                           ╰─ note: arguments to generic parameter 'Bound' ('_Int4Range' and '_DateRange') are expected to be equal
        """
      }
    }
  }
#endif
