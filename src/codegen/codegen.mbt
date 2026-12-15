// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Generator translating `#psec.peg(grammar="...", start?="...")` and
/// `#psec.rule(name="...", expr="...")` attributes into direct `@peg.PegExpr`
/// builders with compile-time left-recursion and syntax validation.
pub(all) struct PegGenerator {}

///|
/// Construct a `PegGenerator`.
pub fn PegGenerator::new() -> PegGenerator {
  PegGenerator::{ }
}

///|
pub impl @gen.Generator for PegGenerator with fn name(_) {
  "moonpsec"
}

///|
fn is_nullable(expr : @peg.PegExpr, nullable : Map[String, Bool]) -> Bool {
  match expr {
    Cut | Opt(_) | Star(_) | AndPred(_) | NotPred(_) => true
    Lit(s) => s.is_empty()
    Range(_, _) | Any | Custom(_) => false
    Atomic(inner) | Silent(inner) | Plus(inner) => is_nullable(inner, nullable)
    Seq(items) => {
      for item in items {
        if !is_nullable(item, nullable) {
          return false
        }
      }
      true
    }
    Choice(alts) => {
      for alt in alts {
        if is_nullable(alt, nullable) {
          return true
        }
      }
      false
    }
    Ref(name) => nullable.get(name).unwrap_or(false)
  }
}

///|
fn collect_leading_refs(
  expr : @peg.PegExpr,
  nullable : Map[String, Bool],
  out : Array[String],
) -> Unit {
  match expr {
    Lit(_) | Range(_, _) | Any | Custom(_) | Cut => ()
    Star(inner)
    | Plus(inner)
    | Opt(inner)
    | AndPred(inner)
    | NotPred(inner)
    | Atomic(inner)
    | Silent(inner) => collect_leading_refs(inner, nullable, out)
    Seq(items) =>
      for item in items {
        collect_leading_refs(item, nullable, out)
        if !is_nullable(item, nullable) {
          break
        }
      }
    Choice(alts) =>
      for alt in alts {
        collect_leading_refs(alt, nullable, out)
      }
    Ref(name) => out.push(name)
  }
}

///|
fn check_left_recursion(g : @peg.Grammar) -> Unit raise {
  let nullable : Map[String, Bool] = Map([])
  for name, _ in g.rules {
    nullable[name] = false
  }
  let mut changed = true
  while changed {
    changed = false
    for name, expr in g.rules {
      if !nullable.get(name).unwrap_or(false) && is_nullable(expr, nullable) {
        nullable[name] = true
        changed = true
      }
    }
  }
  // 0 = unvisited, 1 = visiting, 2 = done
  let state : Map[String, Int32] = Map([])
  fn dfs(
    cur : String,
    g : @peg.Grammar,
    nullable : Map[String, Bool],
    state : Map[String, Int32],
  ) -> Unit raise {
    let st = state.get(cur).unwrap_or(0)
    if st == 1 {
      fail("Refused: left-recursive PEG rule cycle involving '" + cur + "'")
    }
    if st == 2 {
      return
    }
    state[cur] = 1
    match g.rules.get(cur) {
      Some(expr) => {
        let refs : Array[String] = []
        collect_leading_refs(expr, nullable, refs)
        for next_rule in refs {
          dfs(next_rule, g, nullable, state)
        }
      }
      None => ()
    }
    state[cur] = 2
  }

  for name, _ in g.rules {
    if state.get(name).unwrap_or(0) == 0 {
      dfs(name, g, nullable, state)
    }
  }
}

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
pub impl @gen.Generator for PegGenerator with fn generate(self, decls) {
  let _ = self
  let peg_schema = @attr.Spec::new("psec.peg")
    .optional("grammar", @attr.Str)
    .optional("start", @attr.Str)
    .optional("left_rec", @attr.Str)
  let rule_schema = @attr.Spec::new("psec.rule")
    .required("name", @attr.Str)
    .required("expr", @attr.Str)
  let out : Array[@quote.Code] = []
  for decl in decls {
    guard decl is @gen.Decl::Struct(name~, attrs~, file~, ..) else { continue }
    let peg_attr = match @attr.find(attrs, "psec.peg") {
      Some(a) => a
      None => continue
    }
    let peg_args = peg_schema.bind(peg_attr, file~)
    let buf = StringBuilder()
    match peg_args.str("grammar") {
      Some(gtext) => {
        buf.write_string(gtext)
        buf.write_char('\n')
      }
      None => ()
    }
    let mut first_rule : String? = None
    for ra in @attr.all(attrs, "psec.rule") {
      let rargs = rule_schema.bind(ra, file~)
      let rname = rargs.str("name").unwrap()
      let rexpr = rargs.str("expr").unwrap()
      if first_rule is None {
        first_rule = Some(rname)
      }
      buf.write_string(rname)
      buf.write_string(" = { ")
      buf.write_string(rexpr)
      buf.write_string(" }\n")
    }
    let dsl = buf.to_string()
    let g = match @peg.parse_grammar(dsl) {
      Ok(gram) => gram
      Err(err) => fail("Refused: invalid #psec.peg grammar: " + err.message)
    }
    let allow_lr = peg_args.str("left_rec").unwrap_or("false") == "true"
    if !allow_lr {
      check_left_recursion(g)
    }
    let start_rule = match peg_args.str("start") {
      Some(s) => s
      None =>
        match first_rule {
          Some(s) => s
          None =>
            if g.rules.length() == 1 {
              let mut only = ""
              for k, _ in g.rules {
                only = k
              }
              only
            } else {
              fail(
                "Refused: #psec.peg requires start=\"...\" when multiple rules are present",
              )
            }
        }
    }
    if !g.rules.contains(start_rule) {
      fail(
        "Refused: start rule '" +
        start_rule +
        "' not found in #psec.peg grammar",
      )
    }
    let add_stmts : Array[@quote.Code] = []
    for rname, rexpr in g.rules {
      let stmt = @quote.expr("g.add_rule($rname, $rexpr)")
        .set("rname", @quote.string(rname))
        .set("rexpr", render_peg_expr(rexpr))
        .render()
      add_stmts.push(stmt)
    }
    let tmpl =
      #|///|
      #|/// Static PEG grammar compiled from `#psec.peg`.
      #|pub fn $T::peg_grammar() -> @peg.Grammar {
      #|  let g = @peg.Grammar::new()
      #|  $adds*
      #|  g
      #|}
      #|
      #|///|
      #|/// Parse input using the compiled `#psec.peg` grammar.
      #|pub fn $T::parse_peg(
      #|  input : StringView,
      #|) -> @psec.ParseOutput[@cst.SyntaxNode[String]] {
      #|  $T::peg_grammar().parse($start, input)
      #|}
      #|
      #|///|
      #|/// Parse input with custom stateful `@peg.CustomRule` escape hatches registered.
      #|pub fn $T::parse_peg_with(
      #|  input : StringView,
      #|  customs : Array[(String, &@peg.CustomRule)],
      #|) -> @psec.ParseOutput[@cst.SyntaxNode[String]] {
      #|  let g = $T::peg_grammar()
      #|  for pair in customs {
      #|    let (name, rule) = pair
      #|    g.register_custom(name, rule)
      #|  }
      #|  g.parse($start, input)
      #|}
    let rendered = @quote.items(tmpl)
      .set("T", @quote.ident(name))
      .set("start", @quote.string(start_rule))
      .splice("adds", add_stmts)
      .render()
    out.push(rendered)
  }
  @quote.join(out)
}
