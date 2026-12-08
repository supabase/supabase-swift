//
//  PostgrestDateToDayColumn.swift
//  Supabase
//
//  Created by Guilherme Souza on 07/12/26.
//

// expected-error: argument type 'Date' does not conform to expected type '_PostgresDayWritable'

@_spi(Experimental) import PostgREST
import Foundation

// A generated Draft takes a `date` column as `any _PostgresDayWritable`: a day or `.serverTime`.
// A `Date` is an instant, not a day, so it does not compile there.
func draft(dueOn: any _PostgresDayWritable) {}

let forbidden: Void = draft(dueOn: Date())
