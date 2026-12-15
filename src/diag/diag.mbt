// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Terminal visual column width of `text` using Unicode East Asian Width rules.
pub fn display_width(text : StringView) -> Int32 {
  @width.text_width(text)
}

///|
/// Terminal renderer implementing `@psec.DiagSink` (Ariadne-style multi-file,
/// multi-span source snippets, optional ANSI colors, and fix suggestions).
pub struct AriadneRenderer {
  sources : @psec.SourceMap
  color : Bool
  rendered : Array[String]
}

///|
pub fn AriadneRenderer::new(
  sources : @psec.SourceMap,
  color~ : Bool = false,
) -> AriadneRenderer {
  { sources, color, rendered: [], }
}

///|
fn ansi(enabled : Bool, code : String, text : String) -> String {
  if enabled {
    "\u001b[\{code}m\{text}\u001b[0m"
  } else {
    text
  }
}

///|
fn severity_tag(sev : @psec.Severity, color : Bool) -> String {
  match sev {
    Error => ansi(color, "31;1", "error")
    Warning => ansi(color, "33;1", "warning")
    Note => ansi(color, "36;1", "note")
    Help => ansi(color, "32;1", "help")
  }
}

///|
/// Renders one `Diagnostic` to a multi-line string.
pub fn AriadneRenderer::render_one(
  self : AriadneRenderer,
  diag : @psec.Diagnostic,
) -> String {
  let out = StringBuilder()
  let tag = severity_tag(diag.severity, self.color)
  out.write_string("\{tag}[\{diag.code}]: \{diag.message}\n")
  for lbl in diag.labels {
    match self.sources.get(lbl.span.file) {
      Some(sf) => {
        let (line, col) = sf.line_col(lbl.span.start)
        let line_str = sf.line_text(line)
        let line_num = line.to_string()
        let pad = " ".repeat(line_num.length() + 1)
        let len = if lbl.span.len() <= 0 { 1 } else { lbl.span.len() }
        let raw_prefix = if col - 1 < 0 { 0 } else { col - 1 }
        let prefix_len = if raw_prefix > line_str.length() {
          line_str.length()
        } else {
          raw_prefix
        }
        let raw_end = prefix_len + len
        let span_end = if raw_end > line_str.length() {
          line_str.length()
        } else {
          raw_end
        }
        let indent_w = @width.text_width(line_str[:prefix_len]).to_int()
        let indent = if indent_w < 0 { 0 } else { indent_w }
        let caret_w = @width.text_width(line_str[prefix_len:span_end]).to_int()
        let visual_len = if lbl.span.len() <= 0 || caret_w <= 0 {
          1
        } else {
          caret_w
        }
        let caret_char = if lbl.primary { "^" } else { "-" }
        let carets = caret_char.repeat(visual_len)
        out.write_string("\{pad}╭─[\{sf.name}:\{line}:\{col}]\n")
        out.write_string("\{pad}│\n")
        out.write_string("\{line_num} │ \{line_str}\n")
        out.write_string("\{pad}│ ")
        out.write_string(" ".repeat(indent))
        out.write_string(
          ansi(self.color, if lbl.primary { "31" } else { "34" }, carets),
        )
        if !lbl.message.is_empty() {
          out.write_string(" \{lbl.message}")
        }
        out.write_string("\n")
        out.write_string("\{pad}───╯\n")
      }
      None => ()
    }
  }
  for note in diag.notes {
    out.write_string("  = note: \{note}\n")
  }
  for sug in diag.suggestions {
    out.write_string("  = help: \{sug.message} (`\{sug.replacement}`)\n")
  }
  out.to_string()
}

///|
pub impl @psec.DiagSink for AriadneRenderer with fn emit(self, diag) {
  self.rendered.push(self.render_one(diag))
}

///|
pub fn AriadneRenderer::output(self : AriadneRenderer) -> String {
  self.rendered.join("\n")
}

///|
/// Computes the optimal string alignment (restricted Damerau-Levenshtein)
/// distance between two strings for "did you mean ...?" suggestions.
pub fn damerau_levenshtein(a : StringView, b : StringView) -> Int32 {
  let m = a.length()
  let n = b.length()
  if m == 0 {
    return n
  }
  if n == 0 {
    return m
  }
  let cols = n + 1
  let dp = Array::make((m + 1) * cols, 0)
  for i in 0..<=m {
    dp[i * cols] = i
  }
  for j in 0..<=n {
    dp[j] = j
  }
  for i in 1..<=m {
    for j in 1..<=n {
      let cost = if a.unsafe_get(i - 1) == b.unsafe_get(j - 1) { 0 } else { 1 }
      let del = dp[(i - 1) * cols + j] + 1
      let ins = dp[i * cols + (j - 1)] + 1
      let sub = dp[(i - 1) * cols + (j - 1)] + cost
      let mut best = if del < ins { del } else { ins }
      if sub < best {
        best = sub
      }
      if i > 1 &&
        j > 1 &&
        a.unsafe_get(i - 1) == b.unsafe_get(j - 2) &&
        a.unsafe_get(i - 2) == b.unsafe_get(j - 1) {
        let trans = dp[(i - 2) * cols + (j - 2)] + 1
        if trans < best {
          best = trans
        }
      }
      dp[i * cols + j] = best
    }
  }
  dp[m * cols + n]
}

///|
/// Returns the closest candidate within `max_dist` (default 2), or `None`.
pub fn did_you_mean(
  unknown : StringView,
  candidates : ArrayView[String],
  max_dist~ : Int32 = 2,
) -> String? {
  let mut best : String? = None
  let mut best_d = max_dist + 1
  for cand in candidates {
    let d = damerau_levenshtein(unknown, cand[:])
    if d < best_d {
      best_d = d
      best = Some(cand)
    }
  }
  best
}

///|
/// SARIF v2.1.0 sink implementing `@psec.DiagSink`.
pub struct SarifRenderer {
  sources : @psec.SourceMap
  tool_name : String
  priv results : Array[String]
}

///|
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
