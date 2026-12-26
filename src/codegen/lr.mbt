// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Generator translating `#psec.lr`, `#psec.prod`, and `#psec.prec` attributes
/// into compile-time Pager `LR(1)`/`IELR(1)` tables, static Tarjan-Yao
/// `CompressedTable` literals, and zero-build-cost shift-reduce drivers.
pub(all) struct LrGenerator {}

///|
/// Constructs an `LrGenerator`.
pub fn LrGenerator::new() -> LrGenerator {
  LrGenerator::{ }
}

///|
pub impl @gen.Generator for LrGenerator with fn name(_) {
  "moonpsec-lr"
}

///|
fn render_action_code(act : @lr.Action) -> @quote.Code raise {
  match act {
    Shift(s) =>
      @quote.expr("@lr.Action::Shift($s)").set("s", @quote.int(s)).render()
    Reduce(p) =>
      @quote.expr("@lr.Action::Reduce($p)").set("p", @quote.int(p)).render()
    Accept => @quote.expr("@lr.Action::Accept").render()
    Err => @quote.expr("@lr.Action::Err").render()
  }
}

///|
pub impl @gen.Generator for LrGenerator with fn generate(self, decls) {
  let _ = self
  let lr_schema = @attr.Spec::new("psec.lr")
    .required("start", @attr.Str)
    .optional("ielr", @attr.Str)
  let prod_schema = @attr.Spec::new("psec.prod")
    .required("lhs", @attr.Str)
    .required("rhs", @attr.Str)
  let prec_schema = @attr.Spec::new("psec.prec")
    .required("term", @attr.Str)
    .required("level", @attr.Str)
    .required("assoc", @attr.Str)
  let out : Array[@quote.Code] = []
  for decl in decls {
    guard decl is @gen.Decl::Struct(name~, attrs~, file~, ..) else { continue }
    let lr_attr = match @attr.find(attrs, "psec.lr") {
      Some(a) => a
      None => continue
    }
    let largs = lr_schema.bind(lr_attr, file~)
    let start = largs.str("start").unwrap()
    let use_ielr = largs.str("ielr").unwrap_or("false") == "true"
    let g = @lr.LrGrammar::new(start)
    let add_stmts : Array[@quote.Code] = []
    for pca in @attr.all(attrs, "psec.prec") {
      let pcargs = prec_schema.bind(pca, file~)
      let term = pcargs.str("term").unwrap()
      let lvl = parse_int_str(pcargs.str("level").unwrap())
      let assoc_str = pcargs.str("assoc").unwrap()
      let (assoc, assoc_code) = match assoc_str {
        "right" => (@lr.Assoc::Right, "@lr.Assoc::Right")
        "none" => (@lr.Assoc::NonAssoc, "@lr.Assoc::NonAssoc")
        _ => (@lr.Assoc::Left, "@lr.Assoc::Left")
      }
      g.set_prec(term, lvl, assoc)
      add_stmts.push(
        @quote.expr("g.set_prec($t, $lvl, " + assoc_code + ")")
        .set("t", @quote.string(term))
        .set("lvl", @quote.int(lvl))
        .render(),
      )
    }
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
      add_stmts.push(
        @quote.expr("g.add_rule($lhs, [$rhs*])")
        .set("lhs", @quote.string(lhs))
        .splice("rhs", sym_codes)
        .render(),
      )
    }
    let tbl = @lr.compile_lr(g, ielr=use_ielr)
    if !tbl.conflicts.is_empty() {
      let c = tbl.conflicts[0]
      fail("Refused: #psec.lr " + tbl.explain_conflict(c))
    }
    let ct = tbl.compressed
    let ab = ct.action_base.map(fn(x) { @quote.int(x) })
    let av : Array[@quote.Code] = []
    for a in ct.action_val {
      av.push(render_action_code(a))
    }
    let ac = ct.action_check.map(fn(x) { @quote.int(x) })
    let gb = ct.goto_base.map(fn(x) { @quote.int(x) })
    let gv = ct.goto_val.map(fn(x) { @quote.int(x) })
    let gc = ct.goto_check.map(fn(x) { @quote.int(x) })
    let tpairs : Array[@quote.Code] = []
    for k, v in ct.term_ids {
      tpairs.push(
        @quote.expr("($k, $v)")
        .set("k", @quote.string(k))
        .set("v", @quote.int(v))
        .render(),
      )
    }
    let npairs : Array[@quote.Code] = []
    for k, v in ct.nonterm_ids {
      npairs.push(
        @quote.expr("($k, $v)")
        .set("k", @quote.string(k))
        .set("v", @quote.int(v))
        .render(),
      )
    }
    let prod_meta : Array[@quote.Code] = []
    for p in tbl.productions {
      prod_meta.push(
        @quote.expr("($lhs, $len)")
        .set("lhs", @quote.string(p.lhs))
        .set("len", @quote.int(p.rhs.length()))
        .render(),
      )
    }
    let tmpl =
      #|///|
      #|/// Static Pager LR(1) table compiled from `#psec.lr`.
      #|pub fn $Target::lr_table() -> @lr.LrTable {
      #|  let g = @lr.LrGrammar::new($start)
      #|  $adds*
      #|  @lr.compile_lr(g)
      #|}
      #|
      #|///|
      #|/// Precompiled Tarjan-Yao row-displacement table (zero runtime closure).
      #|pub fn $Target::compressed_table() -> @lr.CompressedTable {
      #|  {
      #|    num_states: $ns,
      #|    num_terms: $nt,
      #|    num_nonterms: $nnt,
      #|    term_ids: Map([$tp*]),
      #|    nonterm_ids: Map([$np*]),
      #|    action_base: [$ab*],
      #|    action_val: [$av*],
      #|    action_check: [$ac*],
      #|    goto_base: [$gb*],
      #|    goto_val: [$gv*],
      #|    goto_check: [$gc*],
      #|  }
      #|}
      #|
      #|///|
      #|/// Zero-build-cost shift-reduce LR driver using the precompiled Tarjan-Yao
      #|/// table directly without invoking `@lr.compile_lr` at runtime.
      #|pub fn $Target::parse_lr(
      #|  input : @psec.Input[(String, String)],
      #|) -> @psec.ParseOutput[@cst.SyntaxNode[String]] {
      #|  let table = $Target::compressed_table()
      #|  let prods : Array[(String, Int32)] = [$pm*]
      #|  let states : Array[Int32] = [0]
      #|  let elems : Array[@cst.GreenElement[String]] = []
      #|  let diags : Array[@psec.Diagnostic] = []
      #|  let mut steps : Int32 = 0
      #|  while steps < 100000 {
      #|    steps = steps + 1
      #|    let st = states[states.length() - 1]
      #|    let (tk, tx) = match input.peek() {
      #|      Some(p) => p
      #|      None => ("$", "")
      #|    }
      #|    match table.lookup_action(st, tk) {
      #|      Shift(ns) => {
      #|        let _ = input.advance()
      #|        states.push(ns)
      #|        elems.push(@cst.GreenElement::Token({ kind: tk, text: tx }))
      #|      }
      #|      Reduce(pid) => {
      #|        let (lhs, rlen) = prods[pid]
      #|        let kids : Array[@cst.GreenElement[String]] = []
      #|        let base = elems.length() - rlen
      #|        for i in base..<elems.length() {
      #|          kids.push(elems[i])
      #|        }
      #|        for _ in 0..<rlen {
      #|          let _ = states.pop()
      #|          let _ = elems.pop()
      #|        }
      #|        let top = states[states.length() - 1]
      #|        match table.lookup_goto(top, lhs) {
      #|          Some(gst) => {
      #|            states.push(gst)
      #|            elems.push(@cst.GreenElement::Node(@cst.GreenNode::new(lhs, kids)))
      #|          }
      #|          None => {
      #|            diags.push(@psec.Diagnostic::error("missing LR goto"))
      #|            break
      #|          }
      #|        }
      #|      }
      #|      Accept => break
      #|      Err => {
      #|        diags.push(@psec.Diagnostic::error("unexpected token '\{tk}'"))
      #|        break
      #|      }
      #|    }
      #|  }
      #|  let root = match elems.last() {
      #|    Some(@cst.GreenElement::Node(n)) => Some(@cst.SyntaxNode::new_root(n))
      #|    _ => None
      #|  }
      #|  { value: root, diagnostics: diags }
      #|}
    let rendered = @quote.items(tmpl)
      .set("Target", @quote.ident(name))
      .set("start", @quote.string(start))
      .set("ns", @quote.int(ct.num_states))
      .set("nt", @quote.int(ct.num_terms))
      .set("nnt", @quote.int(ct.num_nonterms))
      .splice("tp", tpairs)
      .splice("np", npairs)
      .splice("ab", ab)
      .splice("av", av)
      .splice("ac", ac)
      .splice("gb", gb)
      .splice("gv", gv)
      .splice("gc", gc)
      .splice("pm", prod_meta)
      .splice("adds", add_stmts)
      .render()
    out.push(rendered)
  }
  @quote.join(out)
}
