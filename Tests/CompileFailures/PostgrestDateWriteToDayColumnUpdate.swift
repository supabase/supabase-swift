//
//  PostgrestDateWriteToDayColumnUpdate.swift
//  Supabase
//
//  Created by Guilherme Souza on 07/12/26.
//

// expected-error: cannot convert value of type 'KeyPath<Task.Columns, _PostgrestColumn<Task, _PostgresDate>>' (aka 'KeyPath<Task.Columns, _PostgrestStoredColumn<Task, _PostgresDate, _PostgrestNotNull>>') to expected argument type 'KeyPath<Task.Columns, _PostgrestStoredColumn<Task, Date, _PostgrestNotNull>>'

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

// A typed update takes a day or `.serverTime` for a `date` column, never a write built from a
// `Date`, which is an instant. `$0.dueOn = …` reaches the same subscripts, but the compiler gives
// no usable diagnostic for it, so the subscript is spelled out.
func assign(_ update: inout _PostgrestUpdate<Task>) {
  update[dynamicMember: \Task.Columns.dueOn] = Date()._postgresDateWrite
}
