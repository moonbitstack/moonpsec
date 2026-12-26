// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// SARIF v2.1.0 sink implementing `@psec.DiagSink`.
pub struct SarifRenderer {
  sources : @psec.SourceMap
  tool_name : String
  priv results : Array[String]
}

///|
/// Creates a `SarifRenderer` bound to `sources` and `tool_name`.
pub fn SarifRenderer::new(
  sources : @psec.SourceMap,
  tool_name~ : String = "moonpsec",
) -> SarifRenderer {
  { sources, tool_name, results: [], }
}

///|
fn json_escape(s : String) -> String {
  let out = StringBuilder()
  out.write_char('"')
  for ch in s {
    match ch {
      '"' => out.write_string("\\\"")
      '\\' => out.write_string("\\\\")
      '\n' => out.write_string("\\n")
      '\r' => out.write_string("\\r")
      '\t' => out.write_string("\\t")
      _ => out.write_char(ch)
    }
  }
  out.write_char('"')
  out.to_string()
}

///|
fn sarif_level(sev : @psec.Severity) -> String {
  match sev {
    Error => "error"
    Warning => "warning"
    Note | Help => "note"
  }
}

///|
pub impl @psec.DiagSink for SarifRenderer with fn emit(self, diag) {
  let level = sarif_level(diag.severity)
  let loc = match diag.labels.get(0) {
    Some(lbl) =>
      match self.sources.get(lbl.span.file) {
        Some(sf) => {
          let (line, col) = sf.line_col(lbl.span.start)
          "[{\"physicalLocation\":{\"artifactLocation\":{\"uri\":\{json_escape(sf.name)}},\"region\":{\"startLine\":\{line},\"startColumn\":\{col}}}}]"
        }
        None => "[]"
      }
    None => "[]"
  }
  let entry = "{\"ruleId\":\{json_escape(diag.code)},\"level\":\{json_escape(level)},\"message\":{\"text\":\{json_escape(diag.message)}},\"locations\":\{loc}}"
  self.results.push(entry)
}

///|
/// Serializes all emitted diagnostics as a SARIF v2.1.0 JSON string.
pub fn SarifRenderer::to_json_string(self : SarifRenderer) -> String {
  let results = self.results.join(",")
  "{\"$schema\":\"https://json.schemastore.org/sarif-2.1.0.json\",\"version\":\"2.1.0\",\"runs\":[{\"tool\":{\"driver\":{\"name\":\{json_escape(self.tool_name)}}},\"results\":[\{results}]}]}"
}
