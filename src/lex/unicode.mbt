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
