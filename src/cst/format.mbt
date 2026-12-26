// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Wadler-Lindig layout document algebra for optimal line-breaking pretty
/// printing of arbitrary ASTs/CSTs.
#derive(Eq, Debug)
pub(all) enum Doc {
  Nil
  Text(String)
  Line
  SoftLine
  HardLine
  Concat(Doc, Doc)
  Nest(Int32, Doc)
  Group(Doc)
  Align(Doc)
  IfFlat(Doc, Doc)
}

///|
pub extend Doc with Eq::{equal, not_equal}

///|
pub extend Doc with Debug::{to_repr}

///|
/// Empty document.
pub fn Doc::nil() -> Doc {
  Nil
}

///|
/// Atomic literal text (should not contain raw newlines).
pub fn Doc::text(s : String) -> Doc {
  if s.is_empty() {
    Nil
  } else {
    Text(s)
  }
}

///|
/// Breakable space: renders as `" "` when flat, or newline + indent when broken.
pub fn Doc::line() -> Doc {
  Line
}

///|
/// Zero-width break: renders as `""` when flat, or newline + indent when broken.
pub fn Doc::softline() -> Doc {
  SoftLine
}

///|
/// Unconditional line break; always forces enclosing groups to break.
pub fn Doc::hardline() -> Doc {
  HardLine
}

///|
/// Concatenates two layout documents.
pub fn Doc::concat(self : Doc, other : Doc) -> Doc {
  match (self, other) {
    (Nil, d) | (d, Nil) => d
    _ => Concat(self, other)
  }
}

///|
/// Increases the indentation level for breaks inside `doc` by `indent` columns.
pub fn Doc::nest(indent : Int32, doc : Doc) -> Doc {
  Nest(indent, doc)
}

///|
/// Attempts to render `doc` on a single line (flat); breaks if it exceeds width.
pub fn Doc::group(doc : Doc) -> Doc {
  Group(doc)
}

///|
/// Sets the indentation level for breaks inside `doc` to the current column.
pub fn Doc::align(doc : Doc) -> Doc {
  Align(doc)
}

///|
/// Renders `flat` when enclosing group fits on one line, `broken` otherwise.
pub fn Doc::if_flat(flat : Doc, broken : Doc) -> Doc {
  IfFlat(flat, broken)
}

///|
/// Joins `docs` with `sep` between adjacent items.
pub fn Doc::join(docs : ArrayView[Doc], sep : Doc) -> Doc {
  let mut acc = Nil
  for i in 0..<docs.length() {
    if i > 0 {
      acc = acc.concat(sep)
    }
    acc = acc.concat(docs[i])
  }
  acc
}

///|
priv enum Mode {
  Flat
  Break
}

///|
fn fits(limit : Int32, stack : Array[(Int32, Mode, Doc)]) -> Bool {
  let mut rem = limit
  let work = stack.copy()
  while rem >= 0 {
    match work.pop() {
      None => return true
      Some((indent, mode, doc)) =>
        match doc {
          Nil => ()
          Text(s) => rem = rem - s.length()
          Line =>
            match mode {
              Flat => rem = rem - 1
              Break => return true
            }
          SoftLine =>
            match mode {
              Flat => ()
              Break => return true
            }
          HardLine =>
            match mode {
              Flat => return false
              Break => return true
            }
          Concat(a, b) => {
            work.push((indent, mode, b))
            work.push((indent, mode, a))
          }
          Nest(n, d) => work.push((indent + n, mode, d))
          Align(d) => work.push((indent, mode, d))
          Group(d) => work.push((indent, Flat, d))
          IfFlat(f, b) =>
            match mode {
              Flat => work.push((indent, mode, f))
              Break => work.push((indent, mode, b))
            }
        }
    }
  }
  false
}

///|
/// Renders `doc` with optimal Wadler-Lindig line breaking targeting `width`
/// columns in strict linear time.
pub fn pretty(doc : Doc, width~ : Int32 = 80) -> String {
  let out = StringBuilder()
  let mut col : Int32 = 0
  let stack : Array[(Int32, Mode, Doc)] = [(0, Break, doc)]
  while stack.pop() is Some((indent, mode, cur)) {
    match cur {
      Nil => ()
      Text(s) => {
        out.write_string(s)
        col = col + s.length()
      }
      Line =>
        match mode {
          Flat => {
            out.write_char(' ')
            col = col + 1
          }
          Break => {
            out.write_char('\n')
            let pad = if indent < 0 { 0 } else { indent }
            out.write_string(" ".repeat(pad))
            col = pad
          }
        }
      SoftLine =>
        match mode {
          Flat => ()
          Break => {
            out.write_char('\n')
            let pad = if indent < 0 { 0 } else { indent }
            out.write_string(" ".repeat(pad))
            col = pad
          }
        }
      HardLine => {
        out.write_char('\n')
        let pad = if indent < 0 { 0 } else { indent }
        out.write_string(" ".repeat(pad))
        col = pad
      }
      Concat(a, b) => {
        stack.push((indent, mode, b))
        stack.push((indent, mode, a))
      }
      Nest(n, d) => stack.push((indent + n, mode, d))
      Align(d) => stack.push((col, mode, d))
      IfFlat(f, b) =>
        match mode {
          Flat => stack.push((indent, mode, f))
          Break => stack.push((indent, mode, b))
        }
      Group(d) => {
        let probe = stack.copy()
        probe.push((indent, Flat, d))
        if fits(width - col, probe) {
          stack.push((indent, Flat, d))
        } else {
          stack.push((indent, Break, d))
        }
      }
    }
  }
  out.to_string()
}

///|
/// Extracted trivia token (comment or whitespace) preserved across formatting.
#derive(Eq, Debug)
pub(all) struct TriviaItem {
  text : String
  is_comment : Bool
  has_newline : Bool
}

///|
pub extend TriviaItem with Eq::{equal, not_equal}

///|
pub extend TriviaItem with Debug::{to_repr}

///|
/// Leading and trailing comment/trivia wrapper extracted from a `SyntaxNode[K]`
/// to guarantee lossless comment preservation during Wadler-Lindig formatting.
#derive(Eq, Debug)
pub(all) struct FormatTrivia {
  leading : Array[TriviaItem]
  trailing : Array[TriviaItem]
}

///|
pub extend FormatTrivia with Eq::{equal, not_equal}

///|
pub extend FormatTrivia with Debug::{to_repr}

///|
/// Extracts leading and trailing comment/trivia items from `node`.
pub fn[K] FormatTrivia::extract(
  node : SyntaxNode[K],
  is_trivia~ : (K) -> Bool,
  is_comment~ : (K) -> Bool,
) -> FormatTrivia {
  let toks = node.tokens()
  let leading : Array[TriviaItem] = []
  let trailing : Array[TriviaItem] = []
  let n = toks.length()
  let mut first_real = n
  for i in 0..<n {
    if !is_trivia(toks[i].kind()) {
      first_real = i
      break
    }
  }
  let mut last_real : Int32 = -1
  let mut k = n - 1
  while k >= 0 {
    if !is_trivia(toks[k].kind()) {
      last_real = k
      break
    }
    k = k - 1
  }
  for i in 0..<first_real {
    let t = toks[i]
    leading.push({
      text: t.text(),
      is_comment: is_comment(t.kind()),
      has_newline: t.text().contains("\n"),
    })
  }
  if last_real >= 0 {
    for i in (last_real + 1)..<n {
      let t = toks[i]
      trailing.push({
        text: t.text(),
        is_comment: is_comment(t.kind()),
        has_newline: t.text().contains("\n"),
      })
    }
  }
  { leading, trailing, }
}

///|
/// Wraps formatted `body` with preserved leading and trailing comments.
pub fn FormatTrivia::wrap(self : FormatTrivia, body : Doc) -> Doc {
  let mut out = Nil
  for item in self.leading {
    if item.is_comment {
      out = out.concat(Doc::text(item.text)).concat(Doc::hardline())
    }
  }
  out = out.concat(body)
  for item in self.trailing {
    if item.is_comment {
      out = out.concat(Doc::text(" ")).concat(Doc::text(item.text))
      if item.has_newline {
        out = out.concat(Doc::hardline())
      }
    }
  }
  out
}
