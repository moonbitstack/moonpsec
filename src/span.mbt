// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// A place in the text being parsed.
///
/// `at` is the offset that a [`StringView`] indexes by, in UTF-16 code units
/// from the start of the text handed to the parser. `line` and `column` start
/// at one, because that is how an editor counts and a position a reader cannot
/// find in their file is half a position.
#derive(Eq, Debug)
pub(all) struct Position {
  ///
  at : Int32
  ///
  line : Int32
  ///
  column : Int32
}

///|
/// The position at the start of any text: offset zero, line one, column one.
pub let start : Position = { at: 0, line: 1, column: 1, }

///|
/// Whether `self` stands before `other` in the text.
///
/// The offset decides; it is the only one of the three that has to move
/// forward, and comparing on it keeps two positions taken at the same place
/// comparable even when one of them came from a recovered error.
pub fn Position::before(self : Position, other : Position) -> Bool {
  self.at < other.at
}

///|
/// Renders the position the way editors and compilers do: `line:column`.
pub fn Position::to_string(self : Position) -> String {
  "\{self.line}:\{self.column}"
}

///|
/// Moves one character forward, counting a tab as a jump to the next tab stop.
///
/// Tab stops are counted the way every terminal and editor counts them: the
/// column after a tab is the next multiple of `tab` plus one, so with the
/// default width of eight, a tab at column 3 lands on column 9.
///
/// The offset grows by the code units the character occupies — two above the
/// basic plane — so that it stays an offset into the text rather than a count
/// of characters.
fn Position::advance(self : Position, ch : Char, tab : Int32) -> Position {
  let at = self.at + (if ch.to_int() > 0xFFFF { 2 } else { 1 })
  if ch == '\n' {
    { at, line: self.line + 1, column: 1, }
  } else if ch == '\t' {
    let stops = if tab <= 0 { 1 } else { tab }
    {
      at,
      line: self.line,
      column: self.column + stops - (self.column - 1) % stops,
    }
  } else {
    { at, line: self.line, column: self.column + 1, }
  }
}

///|
/// Where `offset` falls in `text`, counting from one.
///
/// A refusal made at the end of a run has only an offset; this turns it back
/// into the line and column a reader needs, once, rather than keeping a
/// position for every character of a document.
fn position_at(text : StringView, offset : Int32, tab : Int32) -> Position {
  let mut at = 0
  let mut line = 1
  let mut column = 1
  while at < offset {
    match char_at(text, at) {
      None => break
      Some(ch) => {
        let width = char_width(text, at)
        let moved = ({ at, line, column, } : Position).advance(ch, tab)
        at += width
        line = moved.line
        column = moved.column
      }
    }
  }
  { at, line, column, }
}

///|
/// Opaque file identifier inside a `SourceMap`.
#derive(Eq, Hash, Compare, Debug)
pub(all) struct FileId {
  id : Int32
}

///|
pub extend FileId with Eq::{equal, not_equal}

///|
pub extend FileId with Hash::{hash, hash_combine}

///|
pub extend FileId with Compare::{compare}

///|
pub extend FileId with Debug::{to_repr}

///|
/// Half-open byte/code-unit span `[start, end)` within `file`.
#derive(Eq, Hash, Debug)
pub(all) struct Span {
  file : FileId
  start : Int32
  end : Int32
}

///|
pub extend Span with Eq::{equal, not_equal}

///|
pub extend Span with Hash::{hash, hash_combine}

///|
pub extend Span with Debug::{to_repr}

///|
/// Creates a `Span` on `file` from `start` to `end` (clamped so `end >= start`).
pub fn Span::new(file : FileId, start : Int32, end : Int32) -> Span {
  let s = if start < 0 { 0 } else { start }
  let e = if end < s { s } else { end }
  { file, start: s, end: e, }
}

///|
/// Returns the smallest span covering both `self` and `other` (assuming same file).
pub fn Span::merge(self : Span, other : Span) -> Span {
  let start = if self.start < other.start { self.start } else { other.start }
  let end = if self.end > other.end { self.end } else { other.end }
  { file: self.file, start, end, }
}

///|
/// Length of the span in offsets.
pub fn Span::len(self : Span) -> Int32 {
  self.end - self.start
}

///|
/// Whether the span is empty (`start == end`).
pub fn Span::is_empty(self : Span) -> Bool {
  self.start >= self.end
}

///|
/// Whether `offset` lies within `[start, end)`.
pub fn Span::contains(self : Span, offset : Int32) -> Bool {
  offset >= self.start && offset < self.end
}

///|
/// Single source file registered in a `SourceMap`, with precomputed line-start
/// offsets for O(log L) `(line, column)` lookup.
pub struct SourceFile {
  id : FileId
  name : String
  text : String
  priv line_starts : Array[Int32]
}

///|
/// Registers a file with precomputed line starts.
pub fn SourceFile::new(id : FileId, name : String, text : String) -> SourceFile {
  let line_starts : Array[Int32] = [0]
  let len = text.length()
  for i in 0..<len {
    if text.unsafe_get(i) == '\n'.to_int().to_uint16() {
      line_starts.push(i + 1)
    }
  }
  { id, name, text, line_starts, }
}

///|
/// Number of lines in the file (at least 1).
pub fn SourceFile::line_count(self : SourceFile) -> Int32 {
  self.line_starts.length()
}

///|
/// Converts an offset into 1-based `(line, column)`.
pub fn SourceFile::line_col(
  self : SourceFile,
  offset : Int32,
) -> (Int32, Int32) {
  let clamped = if offset < 0 {
    0
  } else if offset > self.text.length() {
    self.text.length()
  } else {
    offset
  }
  let mut lo : Int32 = 0
  let mut hi : Int32 = self.line_starts.length() - 1
  while lo < hi {
    let mid = (lo + hi + 1) / 2
    if self.line_starts[mid] <= clamped {
      lo = mid
    } else {
      hi = mid - 1
    }
  }
  let line_start = self.line_starts[lo]
  (lo + 1, clamped - line_start + 1)
}

///|
/// Returns the 1-based line text (without trailing `\r` or `\n`).
pub fn SourceFile::line_text(
  self : SourceFile,
  line_one_based : Int32,
) -> String {
  if line_one_based < 1 || line_one_based > self.line_starts.length() {
    return ""
  }
  let idx = line_one_based - 1
  let start = self.line_starts[idx]
  let mut end = if idx + 1 < self.line_starts.length() {
    self.line_starts[idx + 1] - 1
  } else {
    self.text.length()
  }
  if end > start && self.text.unsafe_get(end - 1) == '\r'.to_int().to_uint16() {
    end = end - 1
  }
  self.text.clamped_view(start~, end~).to_owned()
}

///|
/// Multi-file registry for diagnostics and source snippets.
struct SourceMap {
  files : Array[SourceFile]
}

///|
/// Creates an empty `SourceMap`.
pub fn SourceMap::new() -> SourceMap {
  { files: [], }
}

///|
/// Adds a source file and returns its `FileId`.
pub fn SourceMap::add(self : SourceMap, name : String, text : String) -> FileId {
  let id : FileId = { id: self.files.length(), }
  self.files.push(SourceFile::new(id, name, text))
  id
}

///|
/// Looks up a registered `SourceFile` by `FileId`.
pub fn SourceMap::get(self : SourceMap, id : FileId) -> SourceFile? {
  if id.id >= 0 && id.id < self.files.length() {
    Some(self.files[id.id])
  } else {
    None
  }
}

///|
/// Extracts the substring covered by `span`, or `""` if invalid.
pub fn SourceMap::snippet(self : SourceMap, span : Span) -> String {
  match self.get(span.file) {
    Some(f) => {
      let s = if span.start < 0 { 0 } else { span.start }
      let e = if span.end > f.text.length() {
        f.text.length()
      } else {
        span.end
      }
      if e <= s {
        ""
      } else {
        f.text.clamped_view(start=s, end=e).to_owned()
      }
    }
    None => ""
  }
}
