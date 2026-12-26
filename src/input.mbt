// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Open horizontal byte-stream trait supporting lookahead, checkpoint/restore,
/// and prefix-releasing `commit()`.
pub(open) trait InputStream {
  fn peek(Self) -> Byte?
  fn peek_at(Self, Int32) -> Byte?
  fn advance(Self) -> Byte?
  fn pos(Self) -> Int32
  fn checkpoint(Self) -> Int32
  fn restore(Self, Int32) -> Unit
  fn commit(Self) -> Unit
  fn is_eof(Self) -> Bool
}

///|
/// Concrete character-stream trait for UTF-8, UTF-16, or buffered streams.
pub(open) trait CharInput {
  fn peek(Self) -> Char?
  fn peek_at(Self, Int32) -> Char?
  fn advance(Self) -> Char?
  fn pos(Self) -> Int32
  fn checkpoint(Self) -> Int32
  fn restore(Self, Int32) -> Unit
  fn commit(Self) -> Unit
  fn is_eof(Self) -> Bool
}

///|
/// Generic horizontal input protocol shared across lexers, combinators, PEG,
/// LR, and GLR engines over arbitrary symbol types (`Char`, `Byte`, `Token`).
struct Input[Sym] {
  peek_fn : () -> Sym?
  peek_at_fn : (Int32) -> Sym?
  advance_fn : () -> Sym?
  pos_fn : () -> Int32
  checkpoint_fn : () -> Int32
  restore_fn : (Int32) -> Unit
  commit_fn : () -> Unit
  is_eof_fn : () -> Bool
}

///|
/// Constructs an `Input[Sym]` from explicit stream operations.
pub fn[Sym] Input::new(
  peek~ : () -> Sym?,
  peek_at~ : (Int32) -> Sym?,
  advance~ : () -> Sym?,
  pos~ : () -> Int32,
  checkpoint~ : () -> Int32,
  restore~ : (Int32) -> Unit,
  commit~ : () -> Unit,
  is_eof~ : () -> Bool,
) -> Input[Sym] {
  {
    peek_fn: peek,
    peek_at_fn: peek_at,
    advance_fn: advance,
    pos_fn: pos,
    checkpoint_fn: checkpoint,
    restore_fn: restore,
    commit_fn: commit,
    is_eof_fn: is_eof,
  }
}

///|
/// Adapts any `InputStream` byte stream into an erased `Input[Byte]`.
pub fn Input::from_stream(stream : &InputStream) -> Input[Byte] {
  Input::new(
    peek=fn() { stream.peek() },
    peek_at=fn(n) { stream.peek_at(n) },
    advance=fn() { stream.advance() },
    pos=fn() { stream.pos() },
    checkpoint=fn() { stream.checkpoint() },
    restore=fn(m) { stream.restore(m) },
    commit=fn() { stream.commit() },
    is_eof=fn() { stream.is_eof() },
  )
}

///|
/// Adapts any `CharInput` character stream into an erased `Input[Char]`.
pub fn Input::from_chars(stream : &CharInput) -> Input[Char] {
  Input::new(
    peek=fn() { stream.peek() },
    peek_at=fn(n) { stream.peek_at(n) },
    advance=fn() { stream.advance() },
    pos=fn() { stream.pos() },
    checkpoint=fn() { stream.checkpoint() },
    restore=fn(m) { stream.restore(m) },
    commit=fn() { stream.commit() },
    is_eof=fn() { stream.is_eof() },
  )
}

///|
/// Peeks the next symbol without advancing.
pub fn[Sym] Input::peek(self : Input[Sym]) -> Sym? {
  (self.peek_fn)()
}

///|
/// Peeks `ahead` symbols past the cursor without advancing.
pub fn[Sym] Input::peek_at(self : Input[Sym], ahead : Int32) -> Sym? {
  (self.peek_at_fn)(ahead)
}

///|
/// Consumes and returns the next symbol.
pub fn[Sym] Input::advance(self : Input[Sym]) -> Sym? {
  (self.advance_fn)()
}

///|
/// Returns the current logical stream position.
pub fn[Sym] Input::pos(self : Input[Sym]) -> Int32 {
  (self.pos_fn)()
}

///|
/// Captures a rollback checkpoint at the current stream position.
pub fn[Sym] Input::checkpoint(self : Input[Sym]) -> Int32 {
  (self.checkpoint_fn)()
}

///|
/// Restores the stream cursor to `mark` (clamped at the last `commit`).
pub fn[Sym] Input::restore(self : Input[Sym], mark : Int32) -> Unit {
  (self.restore_fn)(mark)
}

///|
/// Commits the consumed prefix, preventing rollback before the current offset.
pub fn[Sym] Input::commit(self : Input[Sym]) -> Unit {
  (self.commit_fn)()
}

///|
/// Returns `true` when no further symbols remain.
pub fn[Sym] Input::is_eof(self : Input[Sym]) -> Bool {
  (self.is_eof_fn)()
}

///|
/// Zero-copy UTF-8 `BytesView` cursor with Angstrom-style `commit()`.
struct Utf8Input {
  bytes : BytesView
  mut offset : Int32
  mut committed : Int32
}

///|
/// Creates a `Utf8Input` cursor over `bytes`.
pub fn Utf8Input::new(bytes : BytesView) -> Utf8Input {
  { bytes, offset: 0, committed: 0, }
}

///|
fn utf8_decode_at(bytes : BytesView, off : Int32) -> (Char, Int32)? {
  let len = bytes.length()
  if off < 0 || off >= len {
    return None
  }
  let b0 = bytes[off].to_int()
  if b0 < 0x80 {
    Some((b0.unsafe_to_char(), 1))
  } else if (b0 & 0xE0) == 0xC0 && off + 1 < len {
    let cp = ((b0 & 0x1F) << 6) | (bytes[off + 1].to_int() & 0x3F)
    Some((cp.unsafe_to_char(), 2))
  } else if (b0 & 0xF0) == 0xE0 && off + 2 < len {
    let cp = ((b0 & 0x0F) << 12) |
      ((bytes[off + 1].to_int() & 0x3F) << 6) |
      (bytes[off + 2].to_int() & 0x3F)
    Some((cp.unsafe_to_char(), 3))
  } else if (b0 & 0xF8) == 0xF0 && off + 3 < len {
    let cp = ((b0 & 0x07) << 18) |
      ((bytes[off + 1].to_int() & 0x3F) << 12) |
      ((bytes[off + 2].to_int() & 0x3F) << 6) |
      (bytes[off + 3].to_int() & 0x3F)
    Some((cp.unsafe_to_char(), 4))
  } else {
    Some(('\uFFFD', 1))
  }
}

///|
pub impl CharInput for Utf8Input with fn peek(self) {
  match utf8_decode_at(self.bytes, self.offset) {
    Some((ch, _)) => Some(ch)
    None => None
  }
}

///|
pub impl CharInput for Utf8Input with fn peek_at(self, ahead) {
  if ahead < 0 {
    return None
  }
  let mut cur = self.offset
  for _ in 0..<ahead {
    match utf8_decode_at(self.bytes, cur) {
      Some((_, w)) => cur = cur + w
      None => return None
    }
  }
  match utf8_decode_at(self.bytes, cur) {
    Some((ch, _)) => Some(ch)
    None => None
  }
}

///|
pub impl CharInput for Utf8Input with fn advance(self) {
  match utf8_decode_at(self.bytes, self.offset) {
    Some((ch, w)) => {
      self.offset = self.offset + w
      Some(ch)
    }
    None => None
  }
}

///|
pub impl CharInput for Utf8Input with fn pos(self) {
  self.offset
}

///|
pub impl CharInput for Utf8Input with fn checkpoint(self) {
  self.offset
}

///|
pub impl CharInput for Utf8Input with fn restore(self, mark) {
  if mark >= self.committed && mark <= self.bytes.length() {
    self.offset = mark
  }
}

///|
pub impl CharInput for Utf8Input with fn commit(self) {
  self.committed = self.offset
}

///|
pub impl CharInput for Utf8Input with fn is_eof(self) {
  self.offset >= self.bytes.length()
}

///|
/// Adapts `self` into an erased `Input[Char]`.
pub fn Utf8Input::as_input(self : Utf8Input) -> Input[Char] {
  Input::from_chars(self)
}

///|
/// Zero-copy UTF-16 `StringView` cursor (surrogate-pair aware) with `commit()`.
struct Utf16Input {
  text : StringView
  mut offset : Int32
  mut committed : Int32
}

///|
/// Creates a `Utf16Input` cursor over `text`.
pub fn Utf16Input::new(text : StringView) -> Utf16Input {
  { text, offset: 0, committed: 0, }
}

///|
pub impl CharInput for Utf16Input with fn peek(self) {
  char_at(self.text, self.offset)
}

///|
pub impl CharInput for Utf16Input with fn peek_at(self, ahead) {
  if ahead < 0 {
    return None
  }
  let mut cur = self.offset
  for _ in 0..<ahead {
    if cur >= self.text.length() {
      return None
    }
    cur = cur + char_width(self.text, cur)
  }
  char_at(self.text, cur)
}

///|
pub impl CharInput for Utf16Input with fn advance(self) {
  match char_at(self.text, self.offset) {
    Some(ch) => {
      self.offset = self.offset + char_width(self.text, self.offset)
      Some(ch)
    }
    None => None
  }
}

///|
pub impl CharInput for Utf16Input with fn pos(self) {
  self.offset
}

///|
pub impl CharInput for Utf16Input with fn checkpoint(self) {
  self.offset
}

///|
pub impl CharInput for Utf16Input with fn restore(self, mark) {
  if mark >= self.committed && mark <= self.text.length() {
    self.offset = mark
  }
}

///|
pub impl CharInput for Utf16Input with fn commit(self) {
  self.committed = self.offset
}

///|
pub impl CharInput for Utf16Input with fn is_eof(self) {
  self.offset >= self.text.length()
}

///|
/// Adapts `self` into an erased `Input[Char]`.
pub fn Utf16Input::as_input(self : Utf16Input) -> Input[Char] {
  Input::from_chars(self)
}

///|
/// Zero-copy cursor over a pre-tokenized `ArrayView[Tok]`.
struct TokenInput[Tok] {
  tokens : ArrayView[Tok]
  mut index : Int32
  mut committed : Int32
}

///|
/// Creates a `TokenInput[Tok]` cursor over `tokens`.
pub fn[Tok] TokenInput::new(tokens : ArrayView[Tok]) -> TokenInput[Tok] {
  { tokens, index: 0, committed: 0, }
}

///|
/// Adapts `self` into an erased `Input[Tok]`.
pub fn[Tok] TokenInput::as_input(self : TokenInput[Tok]) -> Input[Tok] {
  Input::new(
    peek=fn() {
      if self.index < self.tokens.length() {
        Some(self.tokens[self.index])
      } else {
        None
      }
    },
    peek_at=fn(n) {
      let i = self.index + n
      if i >= 0 && i < self.tokens.length() {
        Some(self.tokens[i])
      } else {
        None
      }
    },
    advance=fn() {
      if self.index < self.tokens.length() {
        let tok = self.tokens[self.index]
        self.index = self.index + 1
        Some(tok)
      } else {
        None
      }
    },
    pos=fn() { self.index },
    checkpoint=fn() { self.index },
    restore=fn(m) {
      if m >= self.committed && m <= self.tokens.length() {
        self.index = m
      }
    },
    commit=fn() { self.committed = self.index },
    is_eof=fn() { self.index >= self.tokens.length() },
  )
}
