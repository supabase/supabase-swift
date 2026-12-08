//
//  PostgrestDayToTimestampColumn.swift
//  Supabase
//
//  Created by Guilherme Souza on 07/12/26.
//

// expected-error: argument type '_PostgresDate' does not conform to expected type '_PostgresDateWritable'

@_spi(Experimental) import PostgREST

// A generated Draft takes a `timestamp` or `timestamptz` column as `any _PostgresDateWritable`. A
// `_PostgresDate` is a day, not an instant, so it does not compile there.
func draft(startsAt: any _PostgresDateWritable) {}

let forbidden: Void = draft(startsAt: _PostgresDate(year: 2026, month: 12, day: 1))
