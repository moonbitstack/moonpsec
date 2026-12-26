// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Returns whether `ch` has the Unicode `XID_Start` property.
pub fn is_xid_start(ch : Char) -> Bool {
  @moonucd.has(ch, @moonucd.Property::XidStart)
}

///|
/// Returns whether `ch` has the Unicode `XID_Continue` property.
pub fn is_xid_continue(ch : Char) -> Bool {
  @moonucd.has(ch, @moonucd.Property::XidContinue)
}

///|
/// Scans a Unicode XID identifier (`'_'` or `XID_Start`, followed by
/// `XID_Continue` characters) starting at UTF-16 code unit offset `start`.
/// Returns `(ident, end_offset)` if an identifier starts at `start`.
pub fn scan_xid_ident(src : StringView, start : Int32) -> (String, Int32)? {
  if start < 0 || start >= src.length() {
    return None
  }
  let tail = src[start:]
  let mut first = true
  let mut end_offset = start
  let buf = StringBuilder()
  for ch in tail {
    if first {
      first = false
      if ch != '_' && !is_xid_start(ch) {
        return None
      }
      buf.write_char(ch)
      end_offset = end_offset + ch.utf16_len()
    } else if is_xid_continue(ch) {
      buf.write_char(ch)
      end_offset = end_offset + ch.utf16_len()
    } else {
      break
    }
  }
  if first {
    None
  } else {
    Some((buf.to_string(), end_offset))
  }
}

///|
fn cats_for_name(name : String) -> Array[@moonucd.Category] {
  match name {
    "L" => [Lu, Ll, Lt, Lm, Lo]
    "Lu" => [Lu]
    "Ll" => [Ll]
    "Lt" => [Lt]
    "Lm" => [Lm]
    "Lo" => [Lo]
    "M" => [Mn, Mc, Me]
    "Mn" => [Mn]
    "Mc" => [Mc]
    "Me" => [Me]
    "N" => [Nd, Nl, No]
    "Nd" => [Nd]
    "Nl" => [Nl]
    "No" => [No]
    "P" => [Pc, Pd, Ps, Pe, Pi, Pf, Po]
    "Pc" => [Pc]
    "Pd" => [Pd]
    "Ps" => [Ps]
    "Pe" => [Pe]
    "Pi" => [Pi]
    "Pf" => [Pf]
    "Po" => [Po]
    "S" => [Sm, Sc, Sk, So]
    "Sm" => [Sm]
    "Sc" => [Sc]
    "Sk" => [Sk]
    "So" => [So]
    "Z" => [Zs, Zl, Zp]
    "Zs" => [Zs]
    "Zl" => [Zl]
    "Zp" => [Zp]
    "C" => [Cc, Cf, Cs, Co, Cn]
    "Cc" => [Cc]
    "Cf" => [Cf]
    "Cs" => [Cs]
    "Co" => [Co]
    "Cn" => [Cn]
    _ => []
  }
}

///|
/// Returns whether `ch` satisfies the Unicode general category or property
/// predicate `name` (e.g. `"L"`, `"Lu"`, `"Nd"`, `"P"`, `"XID_Start"`).
pub fn is_unicode_category(ch : Char, name : String) -> Bool {
  let cats = cats_for_name(name)
  if !cats.is_empty() {
    let c = @moonucd.category(ch)
    return cats.contains(c)
  }
  match @moonucd.Property::of(name[:]) {
    Some(prop) => @moonucd.has(ch, prop)
    None => false
  }
}

///|
/// Returns merged sorted Unicode scalar codepoint ranges `[(lo, hi), ...]` for
/// general category or property `name` via `@moonucd`.
pub fn unicode_category_ranges(name : String) -> Array[(Int32, Int32)] {
  let raw : Array[(Int32, Int32)] = []
  let cats = cats_for_name(name)
  if !cats.is_empty() {
    for cat in cats {
      for r in cat.ranges() {
        raw.push(r)
      }
    }
  } else {
    match @moonucd.Property::of(name[:]) {
      Some(prop) =>
        for r in prop.ranges() {
          raw.push(r)
        }
      None => return []
    }
  }
  if raw.is_empty() {
    return []
  }
  raw.sort_by(fn(a, b) {
    let c = a.0.compare(b.0)
    if c != 0 {
      c
    } else {
      a.1.compare(b.1)
    }
  })
  let merged : Array[(Int32, Int32)] = [raw[0]]
  for i in 1..<raw.length() {
    let cur = raw[i]
    let last_idx = merged.length() - 1
    let last = merged[last_idx]
    if cur.0 <= last.1 + 1 {
      let hi = if cur.1 > last.1 { cur.1 } else { last.1 }
      merged[last_idx] = (last.0, hi)
    } else {
      merged.push(cur)
    }
  }
  merged
}
