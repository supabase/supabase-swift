//
//  Naming.swift
//  SupabaseTypegen
//
//  Created by Guilherme Souza on 08/10/26.
//

import SwiftParser

enum Naming {
  /// Property names `@Table`'s expansion cannot take, and which it does not diagnose itself: the
  /// members it adds to the type, and `self`, which as a `Draft.init` parameter would shadow the
  /// `self` the initializer assigns through.
  static let tableMembers: Set = [
    "columns", "selectString", "relationName", "primaryKeyColumns",
    "Draft", "Columns", "CodingKeys", "Schema", "self",
  ]

  /// Names a computed member cannot take in `Columns`, which is a struct of one `let` per column
  /// plus `init()`.
  static let columnsMembers: Set = ["init", "self"]

  /// Method names a function call cannot take in the `_PostgrestFunctions` extension: the members
  /// it calls through, which a generated method of the same name would hide.
  static let rpcMembers: Set = ["call", "client", "init", "self"]

  /// Case names an enum does not take. They compile, but `Status.init` and `Status.self` name the
  /// initializer and the type itself, and `rawValue` reads as the property every case has.
  static let enumMembers: Set = ["rawValue", "init", "self"]

  /// The type names the generated file or `@Table`'s expansion refer to unqualified. A generated
  /// type with one of these names would shadow it — including the types `@Table` nests inside the
  /// struct: in `struct Draft`, the expansion's `_PostgrestColumn<Draft, …>` inside `Columns`
  /// finds the nested `Draft.Draft` first.
  static let referencedTypes: Set = [
    "Bool", "Date", "Decimal", "Double", "Int", "JSONValue", "String", "UUID",
    "Decodable", "Encodable", "Sendable", "CodingKey", "Optional", "Array",
    "Codable", "Hashable", "PostgrestFilterValue",
    "PostgREST", "PostgrestMacros", "_PostgrestSchema", "_PublicSchema", "Foundation", "Swift",
    "Type", "Self", "Any", "Protocol",
    "Draft", "Columns", "CodingKeys", "Schema",
    "_PostgrestColumn", "_PostgrestNullableColumn", "_PostgrestGeneratedColumn",
    "_PostgrestNotNull",
    "_PostgrestNullable", "_PostgrestRelation", "_PostgrestKeyedRelation",
    "_PostgrestWritableRelation",
    "_PostgrestEmbed", "_PostgrestComputedField", "_PostgrestToOneRelation",
    "_PostgrestToManyRelation",
    "_PostgresRange", "_Int4Range", "_Int8Range", "_NumRange", "_TSRange", "_TSTZRange",
    "_DateRange", "_PostgresDate", "_PostgresInterval", "_PostgresTime", "_PostgresBytes",
    "_PostgresUnmapped",
    "_PostgresDateWrite", "_PostgresDateWritable", "_PostgresDayWrite", "_PostgresDayWritable",
    "Void", "Result", "Function", "_PostgrestFunction", "_PostgrestFunctions",
    "_PostgrestFunctionQuery",
  ]

  /// What a name of a non-`public` schema starts with, so `inventory.books` becomes `inventory_books`.
  static func schemaPrefix(_ schema: String) -> String {
    schema == "public" ? "" : schema + "_"
  }

  /// `snake_case` (or any other spelling) to `lowerCamelCase`, escaped. `1st_place` becomes
  /// `_1stPlace`, `class` becomes `` `class` ``.
  /// `IN_PROGRESS` becomes `inProgress`.
  ///
  /// An acronym after the first word keeps its capitals, as in the SDK's own names: `user_id`
  /// becomes `userID` and `html_url` becomes `htmlURL`. A first word stays lowercase: `url_path`
  /// becomes `urlPath`.
  static func propertyName(_ name: String) -> String {
    let words = words(of: name)
    guard let first = words.first else { return identifier("") }
    let head = isAllCaps(first) ? first.lowercased() : lowercasedFirst(first)
    return identifier(head + words.dropFirst().map(propertyWord).joined())
  }

  private static let acronyms: [String: String] = [
    "id": "ID", "ids": "IDs", "url": "URL", "urls": "URLs", "uri": "URI", "uris": "URIs",
    "jwt": "JWT", "jwts": "JWTs", "otp": "OTP", "otps": "OTPs",
  ]

  private static func propertyWord(_ word: String) -> String {
    acronyms[word.lowercased()] ?? capitalized(word)
  }

  /// `snake_case` (or any other spelling) to `UpperCamelCase`, escaped. `ORDER_STATUS` becomes
  /// `OrderStatus`.
  static func typeName(_ name: String) -> String {
    identifier(words(of: name).map(capitalized).joined())
  }

  /// `name` as it must be spelled in source: as is when it is a valid identifier, in backticks when
  /// it is a keyword. A name that is neither, such as one that starts with a digit, is prefixed
  /// with `_`; one with no usable character at all becomes `unnamed`.
  static func identifier(_ name: String) -> String {
    // A leading digit gets `_` rather than backticks: since Swift 6.2 backticks also accept raw
    // identifiers such as `` `1st` ``, which read worse than `_1st`.
    let base = name.first?.isNumber == true ? "_" + name : name
    return [base, "`\(base)`"].first {
      !name.isEmpty && $0.isValidSwiftIdentifier(for: .variableName)
    } ?? "unnamed"
  }

  /// The words of a Postgres name: runs of letters and digits. Everything else separates them, so
  /// `user_id`, `user-id` and `user id` all give `user`, `id`.
  private static func words(of name: String) -> [String] {
    name.split { !($0.isLetter || $0.isNumber) }.map(String.init)
  }

  /// `name` without the backticks ``identifier(_:)`` may have added.
  static func unescaped(_ name: String) -> String {
    name.filter { $0 != "`" }
  }

  private static func isAllCaps(_ word: String) -> Bool {
    !word.contains(where: \.isLowercase)
  }

  /// `word` with its first letter uppercased, and the rest lowercased when it is all caps:
  /// `status` and `STATUS` both become `Status`, `userId` becomes `UserId`.
  private static func capitalized(_ word: String) -> String {
    let rest = isAllCaps(word) ? word.dropFirst().lowercased() : String(word.dropFirst())
    return word.prefix(1).uppercased() + rest
  }

  private static func lowercasedFirst(_ word: String) -> String {
    word.prefix(1).lowercased() + word.dropFirst()
  }
}
