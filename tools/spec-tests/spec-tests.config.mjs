import { defineConfig } from "@supabase/sdk-spec-test-sync";
import { SwiftGenerator } from "./generator.mjs";
import { readSpecTests } from "./reader.mjs";

// What supabase-swift tells the sync of supabase/sdk. Paths are relative to this file. The options
// are the `Config` type in
// https://github.com/supabase/sdk/blob/main/packages/spec-test-sync/src/config.ts
export default defineConfig({
  // A capability gets spec tests when its status here is `implemented` or `partially_implemented`.
  // Path must be relative to the location of this config file.
  compliance: "../../sdk-compliance.yaml",
  // Responsible for generating a test file and its tests from Spec metadata.
  generator: new SwiftGenerator(),
  // Responsible for reading Which tests a Swift test file holds.
  reader: readSpecTests,
  // Where to store test files. An area left out has no spec tests yet.
  // Every area goes to the same folder: the file name holds the area.
  output: {
    auth: "../../Tests/IntegrationTests/Spec",
  },
});
