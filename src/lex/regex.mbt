// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Regular expression AST compiled to Thompson NFA -> Subset DFA -> Hopcroft
/// minimized DFA with byte equivalence class compression.
#derive(Eq, Debug)
pub(all) enum Regex {
  Empty
  Byte(Int32)
  Range(Int32, Int32)
  NotRange(Int32, Int32)
  UnicodeCat(String)
  Trailing(Regex, Regex)
  Seq(Array[Regex])
  Alt(Array[Regex])
  Star(Regex)
  Plus(Regex)
  Opt(Regex)
}

///|
pub extend Regex with Eq::{equal, not_equal}

///|
pub extend Regex with Debug::{to_repr}

///|
/// Matches the exact UTF-8 bytes of `s`.
pub fn Regex::lit(s : String) -> Regex {
  let bytes = @utf8.encode(s[:])
  let items : Array[Regex] = []
  for b in bytes {
    items.push(Byte(b.to_int()))
  }
  if items.length() == 1 {
    items[0]
  } else {
    Seq(items)
  }
}

///|
/// Matches a single byte in `[lo, hi]`.
pub fn Regex::char_range(lo : Char, hi : Char) -> Regex {
  Range(lo.to_int(), hi.to_int())
}

///|
/// Matches any single byte NOT in `[lo, hi]`.
pub fn Regex::not_range(lo : Char, hi : Char) -> Regex {
  NotRange(lo.to_int(), hi.to_int())
}

///|
/// Matches a single UTF-8 encoded Unicode character belonging to general
/// category or property `name` (e.g. `"L"`, `"Lu"`, `"Nd"`, `"XID_Start"`).
pub fn Regex::unicode_category(name : String) -> Regex {
  UnicodeCat(name)
}

///|
/// Matches `main` only when immediately followed by `lookahead`, consuming only
/// the bytes matched by `main` (Flex-style right-context lookahead `r1 / r2`).
pub fn Regex::trailing(main : Regex, lookahead : Regex) -> Regex {
  Trailing(main, lookahead)
}

///|
/// Matches one or more ASCII decimal digits `[0-9]+`.
pub fn Regex::digits() -> Regex {
  Plus(Range('0'.to_int(), '9'.to_int()))
}

///|
/// Matches an ASCII identifier `[a-zA-Z_][a-zA-Z0-9_]*`.
pub fn Regex::ident() -> Regex {
  let start = Alt([
    Range('a'.to_int(), 'z'.to_int()),
    Range('A'.to_int(), 'Z'.to_int()),
    Byte('_'.to_int()),
  ])
  let cont = Alt([start, Range('0'.to_int(), '9'.to_int())])
  Seq([start, Star(cont)])
}

///|
/// Matches one or more ASCII whitespace bytes `[ \t\n\r]+`.
pub fn Regex::whitespace() -> Regex {
  Plus(
    Alt([
      Byte(' '.to_int()),
      Byte('\t'.to_int()),
      Byte('\n'.to_int()),
      Byte('\r'.to_int()),
    ]),
  )
}

///|
/// Lexer rule in a `ModalLexer[K]`.
pub(all) struct LexRule[K] {
  kind : K
  pattern : Regex
  priority : Int32
  skip : Bool
  push_mode : String?
  pop_mode : Bool
}

///|
/// Constructs a `LexRule[K]`.
pub fn[K] LexRule::new(
  kind : K,
  pattern : Regex,
  priority~ : Int32 = 0,
  skip~ : Bool = false,
  push_mode? : String,
  pop_mode~ : Bool = false,
) -> LexRule[K] {
  { kind, pattern, priority, skip, push_mode, pop_mode, }
}

///|
/// Emitted token carrying its kind, matched lexeme, and source span.
#derive(Eq, Debug)
pub(all) struct Token[K] {
  kind : K
  text : String
  span : @psec.Span
}

///|
pub extend Token with Eq::{equal, not_equal}

///|
pub extend Token with Debug::{to_repr}

///|
/// Zero-copy token slice carrying a `StringView` into the original source text.
#derive(Eq, Debug)
pub(all) struct TokenView[K] {
  kind : K
  text : StringView
  span : @psec.Span
}

///|
pub extend TokenView with Eq::{equal, not_equal}

///|
pub extend TokenView with Debug::{to_repr}

///|
fn encode_utf8_cp(cp : Int32) -> Array[Int32] {
  if cp <= 0x7F {
    [cp]
  } else if cp <= 0x7FF {
    [0xC0 | (cp >> 6), 0x80 | (cp & 0x3F)]
  } else if cp <= 0xFFFF {
    [0xE0 | (cp >> 12), 0x80 | ((cp >> 6) & 0x3F), 0x80 | (cp & 0x3F)]
  } else {
    [
      0xF0 | (cp >> 18),
      0x80 | ((cp >> 12) & 0x3F),
      0x80 | ((cp >> 6) & 0x3F),
      0x80 | (cp & 0x3F),
    ]
  }
}

///|
/// Splits a same-UTF-8-length byte range `[lo..hi]` into aligned byte-interval
/// sequences (`Array[(Int32, Int32)]` per sequence).
fn split_utf8_bytes(
  lo : Array[Int32],
  hi : Array[Int32],
  idx : Int32,
  prefix : Array[(Int32, Int32)],
  out : Array[Array[(Int32, Int32)]],
) -> Unit {
  let n = lo.length()
  if idx == n - 1 {
    let seq = prefix.copy()
    seq.push((lo[idx], hi[idx]))
    out.push(seq)
    return
  }
  if lo[idx] == hi[idx] {
    let next_p = prefix.copy()
    next_p.push((lo[idx], lo[idx]))
    split_utf8_bytes(lo, hi, idx + 1, next_p, out)
    return
  }
  // Head: lo[idx] followed by lo[idx+1..] .. 0xBF..0xBF
  let head_hi = lo.copy()
  for k in (idx + 1)..<n {
    head_hi[k] = 0xBF
  }
  let head_p = prefix.copy()
  head_p.push((lo[idx], lo[idx]))
  split_utf8_bytes(lo, head_hi, idx + 1, head_p, out)

  // Middle: (lo[idx]+1 .. hi[idx]-1) followed by 0x80..0xBF for remaining bytes
  if lo[idx] + 1 <= hi[idx] - 1 {
    let mid = prefix.copy()
    mid.push((lo[idx] + 1, hi[idx] - 1))
    for _ in (idx + 1)..<n {
      mid.push((0x80, 0xBF))
    }
    out.push(mid)
  }

  // Tail: hi[idx] followed by 0x80..0x80 .. hi[idx+1..]
  let tail_lo = hi.copy()
  for k in (idx + 1)..<n {
    tail_lo[k] = 0x80
  }
  let tail_p = prefix.copy()
  tail_p.push((hi[idx], hi[idx]))
  split_utf8_bytes(tail_lo, hi, idx + 1, tail_p, out)
}

///|
/// Converts Unicode scalar ranges into UTF-8 byte-interval sequences.
fn utf8_byte_sequences(
  ranges : Array[(Int32, Int32)],
) -> Array[Array[(Int32, Int32)]] {
  let out : Array[Array[(Int32, Int32)]] = []
  let bands : Array[(Int32, Int32)] = [
    (0x00, 0x7F),
    (0x80, 0x7FF),
    (0x800, 0xD7FF),
    (0xE000, 0xFFFF),
    (0x10000, 0x10FFFF),
  ]
  for r in ranges {
    for band in bands {
      let lo = if r.0 > band.0 { r.0 } else { band.0 }
      let hi = if r.1 < band.1 { r.1 } else { band.1 }
      if lo <= hi {
        split_utf8_bytes(encode_utf8_cp(lo), encode_utf8_cp(hi), 0, [], out)
      }
    }
  }
  out
}
