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
/// Creates an `AriadneRenderer` bound to `sources`.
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
/// Returns all emitted diagnostics joined by newlines.
pub fn AriadneRenderer::output(self : AriadneRenderer) -> String {
  self.rendered.join("\n")
}
