// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Single capture extracted by a `CstQuery[K]`.
pub(all) struct QueryCapture[K] {
  name : String
  element : SyntaxElement[K]
  start : Int32
  end : Int32
  text : String
}

///|
/// One match of a compiled `CstQuery[K]` pattern against a CST subtree.
pub(all) struct QueryMatch[K] {
  pattern_index : Int32
  captures : Array[QueryCapture[K]]
}

///|
/// Compiled `tree-sitter`-style S-expression structural CST query engine
/// supporting node kinds, wildcards `(_)`, field anchors `field: (...)`,
/// alternations `[...]`, quantifiers `+`/`*`/`?`, `@cap` captures, and
/// `#eq?`/`#not-eq?`/`#match?` predicates.
struct CstQuery[K] {
  patterns : Array[QPat]
  kind_of : (K) -> String
}

///|
/// Compiles a `tree-sitter`-style S-expression query for `SyntaxNode[String]`.
pub fn CstQuery::compile(
  pattern : StringView,
  file~ : @psec.FileId = { id: 0, },
) -> Result[CstQuery[String], @psec.Diagnostic] {
  CstQuery::compile_with(pattern, fn(k) { k }, file~)
}

///|
/// Compiles a `tree-sitter`-style S-expression query for arbitrary kind `K`.
pub fn[K] CstQuery::compile_with(
  pattern : StringView,
  kind_of : (K) -> String,
  file~ : @psec.FileId = { id: 0, },
) -> Result[CstQuery[K], @psec.Diagnostic] {
  match parse_query_patterns(pattern, file) {
    Ok(patterns) => Ok({ patterns, kind_of, })
    Err(e) => Err(e)
  }
}

///|
fn simple_match(text : String, pat : String) -> Bool {
  if pat.has_prefix("^") && pat.has_suffix("$") && pat.length() >= 2 {
    return text == pat.clamped_view(start=1, end=pat.length() - 1).to_owned()
  }
  if pat.has_prefix("^") {
    return text.has_prefix(pat.clamped_view(start=1, end=pat.length()))
  }
  if pat.has_suffix("$") {
    return text.has_suffix(pat.clamped_view(start=0, end=pat.length() - 1))
  }
  text.contains(pat)
}

///|
fn[K] check_preds(preds : Array[Pred], caps : Array[QueryCapture[K]]) -> Bool {
  for pr in preds {
    match pr {
      Eq(name, lit) => {
        let mut ok = false
        for c in caps {
          if c.name == name && c.text == lit {
            ok = true
          }
        }
        if !ok {
          return false
        }
      }
      NotEq(name, lit) =>
        for c in caps {
          if c.name == name && c.text == lit {
            return false
          }
        }
      Match(name, pat) => {
        let mut ok = false
        for c in caps {
          if c.name == name && simple_match(c.text, pat) {
            ok = true
          }
        }
        if !ok {
          return false
        }
      }
    }
  }
  true
}

///|
fn[K] match_children(
  kind_of : (K) -> String,
  els : Array[SyntaxElement[K]],
  ei : Int32,
  pats : Array[QChild],
  pi : Int32,
  caps : Array[QueryCapture[K]],
) -> Bool {
  if pi >= pats.length() {
    return true
  }
  let qc = pats[pi]
  let saved_len = caps.length()
  fn match_one(idx : Int32) -> Bool {
    if idx >= els.length() {
      return false
    }
    let el = els[idx]
    match qc.field {
      Some(fname) => {
        let inner_ok = match_pat(kind_of, el, qc.pat, caps)
        if inner_ok && (kind_of(el.kind()) == fname || !fname.is_empty()) {
          true
        } else {
          false
        }
      }
      None => match_pat(kind_of, el, qc.pat, caps)
    }
  }

  match qc.quant {
    One => {
      for k in ei..<els.length() {
        let snap = caps.length()
        if match_one(k) &&
          match_children(kind_of, els, k + 1, pats, pi + 1, caps) {
          return true
        }
        while caps.length() > snap {
          let _ = caps.pop()
        }
      }
      false
    }
    Opt => {
      for k in ei..<els.length() {
        let snap = caps.length()
        if match_one(k) &&
          match_children(kind_of, els, k + 1, pats, pi + 1, caps) {
          return true
        }
        while caps.length() > snap {
          let _ = caps.pop()
        }
      }
      match_children(kind_of, els, ei, pats, pi + 1, caps)
    }
    Star | Plus => {
      let mut cur = ei
      let mut count : Int32 = 0
      let mut scan = ei
      while scan < els.length() {
        let snap = caps.length()
        if match_one(scan) {
          count = count + 1
          cur = scan + 1
        } else {
          while caps.length() > snap {
            let _ = caps.pop()
          }
        }
        scan = scan + 1
      }
      if qc.quant is Plus && count == 0 {
        while caps.length() > saved_len {
          let _ = caps.pop()
        }
        return false
      }
      if match_children(kind_of, els, cur, pats, pi + 1, caps) {
        true
      } else {
        while caps.length() > saved_len {
          let _ = caps.pop()
        }
        false
      }
    }
  }
}

///|
fn[K] push_caps(
  names : Array[String],
  el : SyntaxElement[K],
  out : Array[QueryCapture[K]],
) -> Unit {
  if names.is_empty() {
    return
  }
  let txt = el.text()
  let s = el.start()
  let e = el.end()
  for name in names {
    out.push({ name, element: el, start: s, end: e, text: txt, })
  }
}

///|
fn[K] match_pat(
  kind_of : (K) -> String,
  el : SyntaxElement[K],
  pat : QPat,
  caps : Array[QueryCapture[K]],
) -> Bool {
  let snap = caps.length()
  match pat {
    LitPat(lit, cnames) =>
      if el.text() == lit {
        push_caps(cnames, el, caps)
        true
      } else {
        false
      }
    AltPat(alts, cnames) => {
      for alt in alts {
        let s2 = caps.length()
        if match_pat(kind_of, el, alt, caps) {
          push_caps(cnames, el, caps)
          return true
        }
        while caps.length() > s2 {
          let _ = caps.pop()
        }
      }
      false
    }
    NodePat(want_kind, child_pats, preds, cnames) => {
      let k = kind_of(el.kind())
      match want_kind {
        Some(wk) if wk != k => return false
        _ => ()
      }
      let els = match el {
        Node(n) => n.elements()
        Token(_) => []
      }
      if !child_pats.is_empty() &&
        !match_children(kind_of, els, 0, child_pats, 0, caps) {
        while caps.length() > snap {
          let _ = caps.pop()
        }
        return false
      }
      push_caps(cnames, el, caps)
      if !check_preds(preds, caps) {
        while caps.length() > snap {
          let _ = caps.pop()
        }
        return false
      }
      true
    }
  }
}

///|
/// Runs all compiled patterns against every node/element in `root`.
pub fn[K] CstQuery::matches(
  self : CstQuery[K],
  root : SyntaxNode[K],
) -> Array[QueryMatch[K]] {
  let out : Array[QueryMatch[K]] = []
  fn visit(el : SyntaxElement[K]) -> Unit {
    for pi in 0..<self.patterns.length() {
      let caps : Array[QueryCapture[K]] = []
      if match_pat(self.kind_of, el, self.patterns[pi], caps) {
        out.push({ pattern_index: pi, captures: caps, })
      }
    }
    match el {
      Node(n) =>
        for ch in n.elements() {
          visit(ch)
        }
      Token(_) => ()
    }
  }

  visit(SyntaxElement::Node(root))
  out
}

///|
/// Extracts all captures across the entire tree `root`.
pub fn[K] CstQuery::captures(
  self : CstQuery[K],
  root : SyntaxNode[K],
) -> Array[QueryCapture[K]] {
  let out : Array[QueryCapture[K]] = []
  for m in self.matches(root) {
    for c in m.captures {
      out.push(c)
    }
  }
  out
}

///|
/// Viewport-pruned capture scan: skips every subtree disjoint from `span`
/// (`[span.start, span.end)`), returning captures intersecting `span`.
pub fn[K] CstQuery::captures_in_range(
  self : CstQuery[K],
  root : SyntaxNode[K],
  span : @psec.Span,
) -> Array[QueryCapture[K]] {
  let out : Array[QueryCapture[K]] = []
  fn overlaps(s : Int32, e : Int32) -> Bool {
    e > span.start && s < span.end
  }

  fn visit(el : SyntaxElement[K]) -> Unit {
    if !overlaps(el.start(), el.end()) {
      return
    }
    for pi in 0..<self.patterns.length() {
      let caps : Array[QueryCapture[K]] = []
      if match_pat(self.kind_of, el, self.patterns[pi], caps) {
        for c in caps {
          if overlaps(c.start, c.end) {
            out.push(c)
          }
        }
      }
    }
    match el {
      Node(n) =>
        for ch in n.elements() {
          visit(ch)
        }
      Token(_) => ()
    }
  }

  visit(SyntaxElement::Node(root))
  out
}
