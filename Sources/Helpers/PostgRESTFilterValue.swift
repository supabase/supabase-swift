import Foundation

/// Double-quotes `raw`, backslash-escaping `\` and `"`.
private func postgrestQuoted(_ raw: String) -> String {
  let escaped = raw.replacingOccurrences(of: "\\", with: "\\\\")
    .replacingOccurrences(of: "\"", with: "\\\"")
  return "\"\(escaped)\""
}

private let postgrestReservedCharacters: Set<Character> = [",", "(", ")", "\"", "\\"]

/// Whether `value` must be double-quoted when embedded in a PostgREST filter,
/// i.e. it contains a reserved character or has surrounding whitespace.
private func postgrestFilterValueNeedsQuoting(_ value: String) -> Bool {
  value.contains(where: postgrestReservedCharacters.contains)
    || value != value.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Escapes a raw filter value for safe inclusion in a PostgREST filter such as
/// `in.(...)`. Values containing reserved characters (`,`, `(`, `)`, `"`, `\`)
/// or surrounding whitespace are double-quoted, with `\` and `"` backslash-escaped.
package func escapePostgRESTFilterValue(_ raw: String) -> String {
  guard postgrestFilterValueNeedsQuoting(raw) else { return raw }
  return postgrestQuoted(raw)
}

private let postgrestArrayLiteralReservedCharacters: Set<Character> = [
  ",", "{", "}", "\"", "\\",
]

/// Whether `element` must be double-quoted when embedded in a PostgREST array
/// literal, i.e. it is empty, equals `NULL`, contains a reserved character, or
/// has surrounding whitespace.
private func postgrestArrayLiteralElementNeedsQuoting(_ element: String) -> Bool {
  element.isEmpty
    || element.caseInsensitiveCompare("NULL") == .orderedSame
    || element.contains(where: postgrestArrayLiteralReservedCharacters.contains)
    || element != element.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Escapes a raw value for safe inclusion as an element of a PostgREST array
/// literal such as `cs.{...}`. Elements needing quoting are double-quoted, with
/// `\` and `"` backslash-escaped.
package func escapePostgRESTArrayLiteralElement(_ raw: String) -> String {
  guard postgrestArrayLiteralElementNeedsQuoting(raw) else { return raw }
  return postgrestQuoted(raw)
}

/// Escapes a raw value for safe inclusion as an element of an `in.(...)` list that the
/// server turns into a Postgres array literal verbatim. The element is quoted when it is
/// unsafe either as a filter value or as an array-literal element.
package func escapePostgRESTInListElement(_ raw: String) -> String {
  guard postgrestFilterValueNeedsQuoting(raw) || postgrestArrayLiteralElementNeedsQuoting(raw)
  else { return raw }
  return postgrestQuoted(raw)
}

/// A type that knows how to encode itself as an element of a PostgREST array
/// literal, for cases where its plain `rawValue` string is not enough to tell
/// its semantics apart from a similarly-shaped scalar. Without this, a real
/// SQL `NULL` is indistinguishable from the string `"NULL"`, and a nested array
/// literal (from a `[Element]` element) is indistinguishable from a `String`
/// element that merely looks like one (e.g. `"{a,b}"`).
///
/// Types that don't conform fall back to escaping their `rawValue` as a plain
/// scalar, which is always correct for them.
package protocol PostgrestArrayLiteralElementEncodable {
  /// This value's encoding when embedded inside a PostgREST array literal.
  var postgrestArrayLiteralElement: String { get }
}
