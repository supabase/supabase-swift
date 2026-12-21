//
//  main.swift
//
//
//  The generator as the program the spec test sync of supabase/sdk runs, see `generator` in
//  ../../spec-tests.yaml:
//
//    generate-spec-tests < <the request of the sync>
//
//  It reads the request on the standard input and prints the test file and the stubs of each
//  capability as JSON. A request it cannot answer is explained on the standard error, and the
//  exit code is then 1.
//

import Foundation
import SpecTestGenerator

let request = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
do {
  print(try generateSpecTests(for: request))
} catch {
  FileHandle.standardError.write(Data("\(error)\n".utf8))
  exit(1)
}
