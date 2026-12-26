// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn char_literal(c : Char) -> String {
  match c {
    '\'' => "'\\''"
    '\\' => "'\\\\'"
    '\n' => "'\\n'"
    '\r' => "'\\r'"
    '\t' => "'\\t'"
    _ => "'" + c.to_string() + "'"
  }
}

///|
fn quote_str(s : String) -> String {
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
fn render_peg_expr(expr : @peg.PegExpr) -> @quote.Code raise {
  match expr {
    Lit(s) =>
      @quote.expr("@peg.PegExpr::Lit($s)").set("s", @quote.string(s)).render()
    Range(lo, hi) =>
      @quote.expr(
        "@peg.PegExpr::Range(" +
        char_literal(lo) +
        ", " +
        char_literal(hi) +
        ")",
      ).render()
    Any => @quote.expr("@peg.PegExpr::Any").render()
    Seq(items) => {
      let rendered : Array[@quote.Code] = []
      for item in items {
        rendered.push(render_peg_expr(item))
      }
      @quote.expr("@peg.PegExpr::Seq([$items*])")
      .splice("items", rendered)
      .render()
    }
    Choice(alts) => {
      let rendered : Array[@quote.Code] = []
      for alt in alts {
        rendered.push(render_peg_expr(alt))
      }
      @quote.expr("@peg.PegExpr::Choice([$alts*])")
      .splice("alts", rendered)
      .render()
    }
    Star(inner) =>
      @quote.expr("@peg.PegExpr::Star($inner)")
      .set("inner", render_peg_expr(inner))
      .render()
    Plus(inner) =>
      @quote.expr("@peg.PegExpr::Plus($inner)")
      .set("inner", render_peg_expr(inner))
      .render()
    Opt(inner) =>
      @quote.expr("@peg.PegExpr::Opt($inner)")
      .set("inner", render_peg_expr(inner))
      .render()
    AndPred(inner) =>
      @quote.expr("@peg.PegExpr::AndPred($inner)")
      .set("inner", render_peg_expr(inner))
      .render()
    NotPred(inner) =>
      @quote.expr("@peg.PegExpr::NotPred($inner)")
      .set("inner", render_peg_expr(inner))
      .render()
    Ref(name) =>
      @quote.expr("@peg.PegExpr::Ref($name)")
      .set("name", @quote.string(name))
      .render()
    Custom(cname) =>
      @quote.expr("@peg.PegExpr::Custom($cname)")
      .set("cname", @quote.string(cname))
      .render()
    Cut => @quote.expr("@peg.PegExpr::Cut").render()
    Atomic(inner) =>
      @quote.expr("@peg.PegExpr::Atomic($inner)")
      .set("inner", render_peg_expr(inner))
      .render()
    Silent(inner) =>
      @quote.expr("@peg.PegExpr::Silent($inner)")
      .set("inner", render_peg_expr(inner))
      .render()
  }
}

///|
/// Compiles a `PegExpr` directly into inline MoonBit matcher code returning
/// `(matched_end : Int32, cut : Bool)` where `matched_end < 0` means no match,
/// invoking compiled `call_rule(rule_id, pos)` for rule references.
fn emit_inline_matcher(
  expr : @peg.PegExpr,
  rule_ids : Map[String, Int32],
  pos_var : String,
) -> String {
  match expr {
    Cut => "(\{pos_var}, true)"
    Lit(s) => {
      let n = s.length()
      if n == 0 {
        "(\{pos_var}, false)"
      } else {
        let lit = quote_str(s)
        "({ let p = \{pos_var}; let lit = \{lit}; if p + \{n} <= n { let mut ok = true; for i in 0..<\{n} { if input.unsafe_get(p + i) != lit.unsafe_get(i) { ok = false; break } }; if ok { (p + \{n}, false) } else { (-1, false) } } else { (-1, false) } })"
      }
    }
    Range(lo, hi) =>
      "({ let p = \{pos_var}; if p < n { let c = input.unsafe_get(p).to_int(); if c >= \{lo.to_int()} && c <= \{hi.to_int()} { (p + 1, false) } else { (-1, false) } } else { (-1, false) } })"
    Any =>
      "({ let p = \{pos_var}; if p < n { (p + 1, false) } else { (-1, false) } })"
    Atomic(inner) | Silent(inner) =>
      emit_inline_matcher(inner, rule_ids, pos_var)
    AndPred(inner) => {
      let sub = emit_inline_matcher(inner, rule_ids, "p")
      "({ let p = \{pos_var}; let (e, _) = \{sub}; if e >= 0 { (p, false) } else { (-1, false) } })"
    }
    NotPred(inner) => {
      let sub = emit_inline_matcher(inner, rule_ids, "p")
      "({ let p = \{pos_var}; let (e, _) = \{sub}; if e >= 0 { (-1, false) } else { (p, false) } })"
    }
    Opt(inner) => {
      let sub = emit_inline_matcher(inner, rule_ids, "p")
      "({ let p = \{pos_var}; let (e, cut) = \{sub}; if e >= 0 { (e, false) } else if cut { (-1, true) } else { (p, false) } })"
    }
    Star(inner) => {
      let sub = emit_inline_matcher(inner, rule_ids, "cur")
      "({ let mut cur = \{pos_var}; let mut hit_cut = false; while true { let (e, cut) = \{sub}; if e < 0 { if cut { hit_cut = true }; break }; if e == cur { break }; cur = e }; if hit_cut { (-1, true) } else { (cur, false) } })"
    }
    Plus(inner) => {
      let first = emit_inline_matcher(inner, rule_ids, "p")
      let loop_sub = emit_inline_matcher(inner, rule_ids, "cur")
      "({ let p = \{pos_var}; let (e0, c0) = \{first}; if e0 < 0 { (-1, c0) } else { let mut cur = e0; let mut hit_cut = false; while true { let (e, cut) = \{loop_sub}; if e < 0 { if cut { hit_cut = true }; break }; if e == cur { break }; cur = e }; if hit_cut { (-1, true) } else { (cur, false) } } })"
    }
    Seq(items) => {
      let out = StringBuilder()
      out.write_string(
        "({ let mut cur = \{pos_var}; let mut cut_seen = false; let mut ok = true;",
      )
      for item in items {
        if item is Cut {
          out.write_string(" if ok { cut_seen = true };")
        } else {
          let sub = emit_inline_matcher(item, rule_ids, "cur")
          out.write_string(
            " if ok { let (e, c) = \{sub}; if e < 0 { ok = false; cut_seen = cut_seen || c } else { cur = e } };",
          )
        }
      }
      out.write_string(" if ok { (cur, false) } else { (-1, cut_seen) } })")
      out.to_string()
    }
    Choice(alts) => {
      let out = StringBuilder()
      out.write_string(
        "({ let p = \{pos_var}; let mut res = -1; let mut cut_seen = false;",
      )
      for alt in alts {
        let sub = emit_inline_matcher(alt, rule_ids, "p")
        out.write_string(
          " if res < 0 && !cut_seen { let (e, c) = \{sub}; if e >= 0 { res = e } else if c { cut_seen = true } };",
        )
      }
      out.write_string(" (res, cut_seen) })")
      out.to_string()
    }
    Ref(rname) => {
      let rid = rule_ids.get(rname).unwrap_or(-1)
      "call(\{rid}, \{pos_var})"
    }
    Custom(_) => "(-1, false)"
  }
}

///|
fn render_rule_switch(
  rule_names : Array[String],
  g : @peg.Grammar,
  rule_ids : Map[String, Int32],
) -> String {
  let out = StringBuilder()
  out.write_string("match rid {\n")
  for i in 0..<rule_names.length() {
    let body = emit_inline_matcher(g.rules[rule_names[i]], rule_ids, "pos")
    out.write_string("      \{i} => \{body}\n")
  }
  out.write_string("      _ => (-1, false)\n    }")
  out.to_string()
}
