// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Generator translating `#psec.peg(grammar="...", start?="...")` and
/// `#psec.rule(name="...", expr="...")` attributes into direct inline
/// recursive-descent / Warth left-recursion `.g.mbt` state machines alongside
/// `@peg.Grammar` builders.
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
  let state : Map[String, Int32] = Map([])
  fn dfs(cur : String) -> Unit raise {
    let st = state.get(cur).unwrap_or(0)
    if st == 1 {
      fail("Refused: left-recursive PEG rule cycle involving '" + cur + "'")
    }
    if st == 2 {
      return
    }
    state[cur] = 1
    if g.rules.get(cur) is Some(expr) {
      let refs : Array[String] = []
      collect_leading_refs(expr, nullable, refs)
      for next_rule in refs {
        dfs(next_rule)
      }
    }
    state[cur] = 2
  }

  for name, _ in g.rules {
    if state.get(name).unwrap_or(0) == 0 {
      dfs(name)
    }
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
    if peg_args.str("grammar") is Some(gtext) {
      buf.write_string(gtext)
      buf.write_char('\n')
    }
    let mut first_rule : String? = None
    for ra in @attr.all(attrs, "psec.rule") {
      let rargs = rule_schema.bind(ra, file~)
      let rname = rargs.str("name").unwrap()
      let rexpr = rargs.str("expr").unwrap()
      if first_rule is None {
        first_rule = Some(rname)
      }
      buf.write_string("\{rname} = { \{rexpr} }\n")
    }
    let g = match @peg.parse_grammar(buf.to_string()) {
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
    let rule_names : Array[String] = []
    let rule_ids : Map[String, Int32] = Map([])
    let add_stmts : Array[@quote.Code] = []
    for rname, rexpr in g.rules {
      let rid = rule_names.length()
      rule_names.push(rname)
      rule_ids[rname] = rid
      let stmt = @quote.expr("g.add_rule($rname, $rexpr)")
        .set("rname", @quote.string(rname))
        .set("rexpr", render_peg_expr(rexpr))
        .render()
      add_stmts.push(stmt)
    }
    let start_id = rule_ids[start_rule]
    let rule_switch = @quote.expr(render_rule_switch(rule_names, g, rule_ids)).render()
    let tmpl =
      #|///|
      #|/// Static PEG grammar compiled from `#psec.peg`.
      #|pub fn $Target::peg_grammar() -> @peg.Grammar {
      #|  let g = @peg.Grammar::new()
      #|  $adds*
      #|  g
      #|}
      #|
      #|///|
      #|/// Direct inline recursive-descent & Warth left-recursion recognizer
      #|/// compiled from `#psec.peg` with integer `(rule_id, offset)` memo slots.
      #|pub fn $Target::match_peg(input : StringView) -> Int32? {
      #|  let n = input.length()
      #|  let memo : Array[Map[Int32, (Int32, Int32)]] = []
      #|  for _ in 0..<=n {
      #|    memo.push(Map([]))
      #|  }
      #|  fn eval_body(
      #|    rid : Int32,
      #|    pos : Int32,
      #|    call : (Int32, Int32) -> (Int32, Bool),
      #|  ) -> (Int32, Bool) {
      #|    $body_switch
      #|  }
      #|  fn call_rule(rid : Int32, pos : Int32) -> (Int32, Bool) {
      #|    match memo[pos].get(rid) {
      #|      Some((tag, end_p)) =>
      #|        if tag == 1 {
      #|          return (end_p, false)
      #|        } else if tag == 0 {
      #|          return (-1, false)
      #|        } else {
      #|          memo[pos][rid] = (3, end_p)
      #|          return (end_p, false)
      #|        }
      #|      None => ()
      #|    }
      #|    memo[pos][rid] = (2, -1)
      #|    let (first_end, first_cut) = eval_body(rid, pos, call_rule)
      #|    let involved = match memo[pos].get(rid) {
      #|      Some((tag, _)) => tag == 3
      #|      None => false
      #|    }
      #|    if !involved {
      #|      memo[pos][rid] = if first_end >= 0 { (1, first_end) } else { (0, -1) }
      #|      return (first_end, first_cut)
      #|    }
      #|    if first_end < 0 {
      #|      memo[pos][rid] = (0, -1)
      #|      return (-1, first_cut)
      #|    }
      #|    let mut best = first_end
      #|    memo[pos][rid] = (3, best)
      #|    while true {
      #|      let stale : Array[Int32] = []
      #|      for k, v in memo[pos] {
      #|        if k != rid && v.0 < 2 {
      #|          stale.push(k)
      #|        }
      #|      }
      #|      for k in stale {
      #|        let _ = memo[pos].remove(k)
      #|      }
      #|      let (next_end, _) = eval_body(rid, pos, call_rule)
      #|      if next_end > best {
      #|        best = next_end
      #|        memo[pos][rid] = (3, best)
      #|      } else {
      #|        break
      #|      }
      #|    }
      #|    memo[pos][rid] = (1, best)
      #|    (best, false)
      #|  }
      #|  let (end_pos, _) = call_rule($start_id, 0)
      #|  if end_pos >= 0 { Some(end_pos) } else { None }
      #|}
      #|
      #|///|
      #|/// Parse input using the compiled `#psec.peg` grammar.
      #|pub fn $Target::parse_peg(
      #|  input : StringView,
      #|) -> @psec.ParseOutput[@cst.SyntaxNode[String]] {
      #|  $Target::peg_grammar().parse($start, input)
      #|}
      #|
      #|///|
      #|/// Parse input with custom stateful `@peg.CustomRule` escape hatches registered.
      #|pub fn $Target::parse_peg_with(
      #|  input : StringView,
      #|  customs : Array[(String, &@peg.CustomRule)],
      #|) -> @psec.ParseOutput[@cst.SyntaxNode[String]] {
      #|  let g = $Target::peg_grammar()
      #|  for pair in customs {
      #|    let (name, rule) = pair
      #|    g.register_custom(name, rule)
      #|  }
      #|  g.parse($start, input)
      #|}
    let rendered = @quote.items(tmpl)
      .set("Target", @quote.ident(name))
      .set("start", @quote.string(start_rule))
      .set("start_id", @quote.int(start_id))
      .set("body_switch", rule_switch)
      .splice("adds", add_stmts)
      .render()
    out.push(rendered)
  }
  @quote.join(out)
}
