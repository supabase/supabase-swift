//
//  main.swift
//
//
//  The reader as the program the spec test sync of supabase/sdk runs, see `reader` in
//  ../../spec-tests.yaml:
//
//    read-spec-tests <path of a test file>...
//
//  It prints the spec tests of each file as JSON. A file that cannot be read is named on the
//  standard error, and the exit code is then 1.
//

import Foundation
import SpecTestReader

/// The spec tests of one file, as the sync expects them.
struct ReadFile: Encodable {
  let path: String
  let tests: [FoundTest]
}

/// What the program prints.
struct Output: Encodable {
  let files: [ReadFile]
}

var files: [ReadFile] = []
var failed = false
for path in CommandLine.arguments.dropFirst() {
  do {
    let source = try String(contentsOfFile: path, encoding: .utf8)
    files.append(ReadFile(path: path, tests: try readSpecTests(in: source)))
  } catch {
    FileHandle.standardError.write(Data("\(path): \(error)\n".utf8))
    failed = true
  }
}
if failed {
  exit(1)
}

let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
print(String(decoding: try encoder.encode(Output(files: files)), as: UTF8.self))
