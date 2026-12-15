// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Generator translating `#psec.lex` and `#psec.tok(kind="...", pattern="...")`
/// attributes into compile-time Hopcroft-minimized `@lex.DfaTable` literals.
pub(all) struct LexGenerator {}

///|
pub fn LexGenerator::new() -> LexGenerator {
  LexGenerator::{ }
}

///|
pub impl @gen.Generator for LexGenerator with fn name(_) {
  "moonpsec-lex"
}

///|
fn parse_simple_regex(pat : String) -> @lex.Regex {
  if pat == "[0-9]+" {
    @lex.Regex::digits()
  } else if pat == "[a-zA-Z_][a-zA-Z0-9_]*" {
    @lex.Regex::ident()
  } else if pat == "\\s+" {
    @lex.Regex::whitespace()
  } else {
    @lex.Regex::lit(pat)
  }
}

///|
pub impl @gen.Generator for LexGenerator with fn generate(self, decls) {
  let _ = self
  let lex_schema = @attr.Spec::new("psec.lex")
  let tok_schema = @attr.Spec::new("psec.tok")
    .required("kind", @attr.Str)
    .required("pattern", @attr.Str)
    .optional("priority", @attr.Str)
  let out : Array[@quote.Code] = []
  for decl in decls {
    guard decl is @gen.Decl::Struct(name~, attrs~, file~, ..) else { continue }
    let lex_attr = match @attr.find(attrs, "psec.lex") {
      Some(a) => a
      None => continue
    }
    let _ = lex_schema.bind(lex_attr, file~)
    let pats : Array[(@lex.Regex, Int32)] = []
    let kinds : Array[String] = []
    for ta in @attr.all(attrs, "psec.tok") {
      let targs = tok_schema.bind(ta, file~)
      let k = targs.str("kind").unwrap()
      let pat = targs.str("pattern").unwrap()
      let prio = match targs.str("priority") {
        Some("10") => 10
        Some("5") => 5
        _ => 0
      }
      kinds.push(k)
      pats.push((parse_simple_regex(pat), prio))
    }
    let tbl = @lex.compile_dfa(pats[:])
    let bc_codes = tbl.byte_class.map(fn(x) raise {
      @quote.expr(x.to_string()).render()
    })
    let tr_codes = tbl.transitions.map(fn(x) raise {
      @quote.expr(x.to_string()).render()
    })
    let ac_codes = tbl.accept_rule.map(fn(x) raise {
      @quote.expr(x.to_string()).render()
    })
    let k_codes = kinds.map(fn(k) { @quote.string(k) })
    let tmpl =
      #|///|
      #|/// Compile-time Hopcroft-minimized DFA table from `#psec.lex`.
      #|pub fn $T::dfa_table() -> @lex.DfaTable {
      #|  {
      #|    num_states: $NS,
      #|    num_classes: $NC,
      #|    byte_class: [$BC*],
      #|    transitions: [$TR*],
      #|    accept_rule: [$AC*],
      #|    start_state: $ST,
      #|    unminimized_states: $UN,
      #|  }
      #|}
      #|
      #|///|
      #|/// Token kind table aligned with `accept_rule` indices.
      #|pub fn $T::token_kinds() -> Array[String] {
      #|  [$KS*]
      #|}
    let rendered = @quote.items(tmpl)
      .set("T", @quote.ident(name))
      .set("NS", @quote.expr(tbl.num_states.to_string()).render())
      .set("NC", @quote.expr(tbl.num_classes.to_string()).render())
      .splice("BC", bc_codes)
      .splice("TR", tr_codes)
      .splice("AC", ac_codes)
      .set("ST", @quote.expr(tbl.start_state.to_string()).render())
      .set("UN", @quote.expr(tbl.unminimized_states.to_string()).render())
      .splice("KS", k_codes)
      .render()
    out.push(rendered)
  }
  @quote.join(out)
}

///|
/// Generator translating `#psec.lr` and `#psec.prod` attributes into a
/// compile-time Pager LR(1) grammar & conflict check (failing with Menhir
/// counterexample witness on unresolved conflicts).
pub(all) struct LrGenerator {}

///|
pub fn LrGenerator::new() -> LrGenerator {
  LrGenerator::{ }
}

///|
pub impl @gen.Generator for LrGenerator with fn name(_) {
  "moonpsec-lr"
}

///|
pub impl @gen.Generator for LrGenerator with fn generate(self, decls) {
  let _ = self
  let lr_schema = @attr.Spec::new("psec.lr").required("start", @attr.Str)
  let prod_schema = @attr.Spec::new("psec.prod")
    .required("lhs", @attr.Str)
    .required("rhs", @attr.Str)
  let out : Array[@quote.Code] = []
  for decl in decls {
    guard decl is @gen.Decl::Struct(name~, attrs~, file~, ..) else { continue }
    let lr_attr = match @attr.find(attrs, "psec.lr") {
      Some(a) => a
      None => continue
    }
    let largs = lr_schema.bind(lr_attr, file~)
    let start = largs.str("start").unwrap()
    let g = @lr.LrGrammar::new(start)
    let add_stmts : Array[@quote.Code] = []
    for pa in @attr.all(attrs, "psec.prod") {
      let pargs = prod_schema.bind(pa, file~)
      let lhs = pargs.str("lhs").unwrap()
      let rhs_raw = pargs.str("rhs").unwrap()
      let syms : Array[@lr.Symbol] = []
      let sym_codes : Array[@quote.Code] = []
      for part in rhs_raw.split(" ") {
        let tok = part.to_owned()
        if !tok.is_empty() {
          if tok.has_prefix("'") && tok.has_suffix("'") && tok.length() >= 3 {
            let t = tok.clamped_view(start=1, end=tok.length() - 1).to_owned()
            syms.push(Term(t))
            sym_codes.push(
              @quote.expr("@lr.Symbol::Term($t)")
              .set("t", @quote.string(t))
              .render(),
            )
          } else {
            syms.push(NonTerm(tok))
            sym_codes.push(
              @quote.expr("@lr.Symbol::NonTerm($nt)")
              .set("nt", @quote.string(tok))
              .render(),
            )
          }
        }
      }
      g.add_rule(lhs, syms)
      let stmt = @quote.expr("g.add_rule($lhs, [$rhs*])")
        .set("lhs", @quote.string(lhs))
        .splice("rhs", sym_codes)
        .render()
      add_stmts.push(stmt)
    }
    let tbl = @lr.compile_lr(g)
    if !tbl.conflicts.is_empty() {
      let c = tbl.conflicts[0]
      let witness = c.witness_tokens.join(" ")
      fail(
        "Refused: #psec.lr \{c.kind} conflict in state \{c.state} on '\{c.lookahead}' (witness: \{witness})",
      )
    }
    let tmpl =
      #|///|
      #|/// Static Pager LR(1) table compiled from `#psec.lr`.
      #|pub fn $T::lr_table() -> @lr.LrTable {
      #|  let g = @lr.LrGrammar::new($start)
      #|  $adds*
      #|  @lr.compile_lr(g)
      #|}
    let rendered = @quote.items(tmpl)
      .set("T", @quote.ident(name))
      .set("start", @quote.string(start))
      .splice("adds", add_stmts)
      .render()
    out.push(rendered)
  }
  @quote.join(out)
}
