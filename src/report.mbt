// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Diagnostic severity level (aligned with LSP / SARIF).
#derive(Eq, Debug)
pub(all) enum Severity {
  Error
  Warning
  Note
  Help
}

///|
pub extend Severity with Eq::{equal, not_equal}

///|
pub extend Severity with Debug::{to_repr}

///|
/// Decidable error classification aligned with `moonward.ErrorClass`:
/// `Refused` marks malformed input (non-retryable syntax error), while
/// `Exceeded` marks a resource bound breach (`max_depth`, `fuel`, or
/// `max_errors`).
#derive(Eq, Debug)
pub(all) enum ErrorClass {
  Refused
  Exceeded
}

///|
pub extend ErrorClass with Eq::{equal, not_equal}

///|
pub extend ErrorClass with Debug::{to_repr}

///|
/// Typed parse error raised by configured parse entry points (`run_with`,
/// `parse_with`), separating syntax refusals from resource-limit breaches.
#derive(Eq, Debug)
pub(all) suberror ParseError {
  Refused(Refused)
  Exceeded(reason~ : String, position~ : Position, limit~ : Int32)
}

///|
/// Classifies a `ParseError` into `ErrorClass::Refused` or `ErrorClass::Exceeded`.
pub fn ParseError::error_class(self : ParseError) -> ErrorClass {
  match self {
    Refused(r) => r.error_class()
    Exceeded(..) => ErrorClass::Exceeded
  }
}

///|
pub impl Show for ParseError with fn output(self, logger) {
  match self {
    Refused(r) => logger.write_string(r.to_string())
    Exceeded(reason~, position~, limit~) =>
      logger.write_string(
        "\{position.to_string()}: limit exceeded: \{reason} (limit=\{limit})",
      )
  }
}

///|
/// Highlighted source label attached to a `Diagnostic`.
#derive(Eq, Debug)
pub(all) struct DiagLabel {
  span : Span
  message : String
  primary : Bool
}

///|
pub extend DiagLabel with Eq::{equal, not_equal}

///|
pub extend DiagLabel with Debug::{to_repr}

///|
/// Machine-applicable code-fix suggestion attached to a `Diagnostic`.
#derive(Eq, Debug)
pub(all) struct Suggestion {
  span : Span
  replacement : String
  message : String
}

///|
pub extend Suggestion with Eq::{equal, not_equal}

///|
pub extend Suggestion with Debug::{to_repr}

///|
/// Structured compiler/parser diagnostic shared across all `moonpsec` engines.
#derive(Eq, Debug)
pub(all) struct Diagnostic {
  severity : Severity
  code : String
  message : String
  labels : Array[DiagLabel]
  notes : Array[String]
  suggestions : Array[Suggestion]
}

///|
pub extend Diagnostic with Eq::{equal, not_equal}

///|
pub extend Diagnostic with Debug::{to_repr}

///|
/// Creates an error diagnostic with `message`.
pub fn Diagnostic::error(
  message : String,
  code~ : String = "E0001",
) -> Diagnostic {
  { severity: Error, code, message, labels: [], notes: [], suggestions: [], }
}

///|
/// Creates an error diagnostic with `message` and auto-captured caller `SourceLoc`.
#callsite(autofill(loc))
pub fn Diagnostic::error_at(
  message : String,
  code~ : String = "E0001",
  loc~ : SourceLoc,
) -> Diagnostic {
  {
    severity: Error,
    code,
    message,
    labels: [],
    notes: ["callsite: \{loc}"],
    suggestions: [],
  }
}

///|
/// Attaches a primary or secondary source label.
pub fn Diagnostic::with_label(
  self : Diagnostic,
  span : Span,
  message : String,
  primary~ : Bool = true,
) -> Diagnostic {
  let labels = self.labels.copy()
  labels.push({ span, message, primary, })
  { ..self, labels, }
}

///|
/// Attaches an explanatory note.
pub fn Diagnostic::with_note(self : Diagnostic, note : String) -> Diagnostic {
  let notes = self.notes.copy()
  notes.push(note)
  { ..self, notes, }
}

///|
/// Attaches a fix suggestion.
pub fn Diagnostic::with_suggestion(
  self : Diagnostic,
  span : Span,
  replacement : String,
  message : String,
) -> Diagnostic {
  let suggestions = self.suggestions.copy()
  suggestions.push({ span, replacement, message, })
  { ..self, suggestions, }
}

///|
/// Classifies a `Diagnostic` into `ErrorClass::Refused` or `ErrorClass::Exceeded`.
pub fn Diagnostic::error_class(self : Diagnostic) -> ErrorClass {
  if self.code == "E0002" || self.code == "P0003" {
    return ErrorClass::Exceeded
  }
  for note in self.notes {
    if note.has_prefix("limit exceeded:") {
      return ErrorClass::Exceeded
    }
  }
  ErrorClass::Refused
}

///|
/// Sink trait for diagnostics (terminal renderer, collector, SARIF writer).
pub(open) trait DiagSink {
  fn emit(Self, Diagnostic) -> Unit
}

///|
/// In-memory diagnostic collector implementing `DiagSink`.
pub struct DiagCollector {
  diagnostics : Array[Diagnostic]
}

///|
/// Creates an empty `DiagCollector`.
pub fn DiagCollector::new() -> DiagCollector {
  { diagnostics: [], }
}

///|
pub impl DiagSink for DiagCollector with fn emit(self, diag) {
  self.diagnostics.push(diag)
}

///|
/// Returns whether any collected diagnostic has `Severity::Error`.
pub fn DiagCollector::has_errors(self : DiagCollector) -> Bool {
  for d in self.diagnostics {
    if d.severity == Error {
      return true
    }
  }
  false
}

///|
/// Unified parse result carrying an optional parsed tree/value alongside
/// recovered diagnostics.
#derive(Eq, Debug)
pub(all) struct ParseOutput[T] {
  value : T?
  diagnostics : Array[Diagnostic]
}

///|
pub extend ParseOutput with Eq::{equal, not_equal}

///|
pub extend ParseOutput with Debug::{to_repr}

///|
/// Returns `true` when parsing produced a value with zero error diagnostics.
pub fn[T] ParseOutput::is_ok(self : ParseOutput[T]) -> Bool {
  for d in self.diagnostics {
    if d.severity == Error {
      return false
    }
  }
  self.value is Some(_)
}

///|
/// Classifies a `Refused` error as `ErrorClass::Exceeded` when triggered by a
/// depth/fuel/error-count limit, or `ErrorClass::Refused` for syntax errors.
pub fn Refused::error_class(self : Refused) -> ErrorClass {
  for note in self.notes {
    if note.has_prefix("limit exceeded:") {
      return ErrorClass::Exceeded
    }
  }
  ErrorClass::Refused
}

///|
/// Converts a legacy combinator `Refused` into a structured `Diagnostic`.
pub fn Refused::to_diagnostic(self : Refused, file : FileId) -> Diagnostic {
  let pos = self.position.at
  let span = Span::new(file, pos, pos + 1)
  let code = if self.error_class() == Exceeded { "E0002" } else { "E0001" }
  let mut diag = Diagnostic::error(self.message(), code~).with_label(
    span,
    self.message(),
    primary=true,
  )
  for note in self.notes {
    diag = diag.with_note(note)
  }
  diag
}
