// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "Pager LR(1) expression grammar with precedence, associativity, and Tarjan-Yao equivalence" {
  let g = @lr.LrGrammar::new("E")
  g.set_prec("+", 1, Left)
  g.set_prec("*", 2, Left)
  g.set_prec("^", 3, Right)
  g.add_rule("E", [NonTerm("E"), Term("+"), NonTerm("E")])
  g.add_rule("E", [NonTerm("E"), Term("*"), NonTerm("E")])
  g.add_rule("E", [NonTerm("E"), Term("^"), NonTerm("E")])
  g.add_rule("E", [Term("("), NonTerm("E"), Term(")")])
  g.add_rule("E", [Term("n")])

  let tbl = @lr.compile_lr(g)
  @test.assert_eq(tbl.conflicts.length(), 0)
  @test.assert_eq(tbl.pager_states <= tbl.canonical_states, true)

  // Verify Tarjan-Yao compressed table matches raw table on every cell.
  for s in 0..<tbl.pager_states {
    for tid in 0..<tbl.term_names.length() {
      let t = tbl.term_names[tid]
      @test.assert_eq(
        tbl.compressed.lookup_action(s, t),
        tbl.raw_actions[s][tid],
      )
    }
    for nid in 0..<tbl.nonterm_names.length() {
      let nt = tbl.nonterm_names[nid]
      let want = if tbl.raw_gotos[s][nid] >= 0 {
        Some(tbl.raw_gotos[s][nid])
      } else {
        None
      }
      @test.assert_eq(tbl.compressed.lookup_goto(s, nt), want)
    }
  }

  let toks : Array[(String, String)] = [
    ("n", "1"),
    ("+", "+"),
    ("n", "2"),
    ("*", "*"),
    ("n", "3"),
  ]
  let inp = @psec.TokenInput::new(toks[:]).as_input()
  let out = tbl.parse(inp)
  @test.assert_eq(out.is_ok(), true)
  @test.assert_eq(out.value.unwrap().text(), "1+2*3")
}

///|
test "Menhir-style conflict report produces concrete witness path" {
  let g = @lr.LrGrammar::new("E")
  g.add_rule("E", [NonTerm("E"), Term("+"), NonTerm("E")])
  g.add_rule("E", [Term("n")])
  let tbl = @lr.compile_lr(g)
  @test.assert_eq(tbl.conflicts.length() > 0, true)
  @test.assert_eq(tbl.conflicts[0].kind, "Shift/Reduce")
  @test.assert_eq(tbl.conflicts[0].lookahead, "+")
  @test.assert_eq(tbl.conflicts[0].witness_tokens.length() > 0, true)
}

///|
test "LR CPCT+ recovery emits diagnostic on malformed token" {
  let g = @lr.LrGrammar::new("E")
  g.set_prec("+", 1, Left)
  g.add_rule("E", [NonTerm("E"), Term("+"), NonTerm("E")])
  g.add_rule("E", [Term("n")])
  let tbl = @lr.compile_lr(g)
  let toks : Array[(String, String)] = [
    ("n", "1"),
    ("+", "+"),
    ("@", "@"),
    ("n", "2"),
  ]
  let inp = @psec.TokenInput::new(toks[:]).as_input()
  let out = tbl.parse(inp)
  @test.assert_eq(out.diagnostics.length(), 1)
  @test.assert_eq(out.value is Some(_), true)
  @test.assert_eq(out.diagnostics[0].suggestions.length() > 0, true)
}

///|
test "PS15 & PS20: dangling-else Menhir dual derivation diagnostic, CPCT+ insert repair, and LR predict_expected/TokenMask" {
  // Dangling-else grammar produces Shift/Reduce conflict with dual derivations.
  let dg = @lr.LrGrammar::new("S")
  dg.add_rule("S", [Term("if"), Term("e"), Term("then"), NonTerm("S")])
  dg.add_rule("S", [
    Term("if"),
    Term("e"),
    Term("then"),
    NonTerm("S"),
    Term("else"),
    NonTerm("S"),
  ])
  dg.add_rule("S", [Term("a")])
  let dtbl = @lr.compile_lr(dg)
  @test.assert_eq(dtbl.conflicts.length() > 0, true)
  let c = dtbl.conflicts[0]
  @test.assert_eq(c.kind, "Shift/Reduce")
  @test.assert_eq(c.lookahead, "else")
  let explained = dtbl.explain_conflict(c)
  @test.assert_eq(explained.contains("derivation #1:"), true)
  @test.assert_eq(explained.contains("derivation #2:"), true)
  let diags = dtbl.conflict_diagnostics()
  @test.assert_eq(diags[0].code, "L1003")
  @test.assert_eq(diags[0].notes.length() >= 3, true)

  // IELR(1) compiles cleanly on unambiguous grammar.
  let g = @lr.LrGrammar::new("E")
  g.set_prec("+", 1, Left)
  g.set_prec("*", 2, Left)
  g.add_rule("E", [NonTerm("E"), Term("+"), NonTerm("E")])
  g.add_rule("E", [NonTerm("E"), Term("*"), NonTerm("E")])
  g.add_rule("E", [Term("("), NonTerm("E"), Term(")")])
  g.add_rule("E", [Term("n")])
  let tbl = @lr.compile_lr(g, ielr=true)
  @test.assert_eq(tbl.conflicts.length(), 0)

  // CPCT+ insertion repair: missing ')' in "(1 + 2"
  let missing_close : Array[(String, String)] = [
    ("(", "("),
    ("n", "1"),
    ("+", "+"),
    ("n", "2"),
  ]
  let rep_out = tbl.parse(@psec.TokenInput::new(missing_close[:]).as_input())
  @test.assert_eq(rep_out.diagnostics.length(), 1)
  @test.assert_eq(rep_out.diagnostics[0].suggestions[0].replacement, ")")
  @test.assert_eq(rep_out.value.unwrap().text(), "(1+2)")

  // LR predict_expected & TokenMask
  let exp1 = tbl.predict_expected([("n", "1"), ("+", "+")][:])
  @test.assert_eq(exp1.tokens, ["(", "n"])
  @test.assert_eq(exp1.accepts_eof, false)
  let exp2 = tbl.predict_expected([("n", "1")][:])
  @test.assert_eq(exp2.accepts_eof, true)
  let vocab = ["(", "n", "+", "*", ")", ""]
  let mask = @psec.TokenMask::from_vocab(vocab[:])
  let allow1 = tbl.token_mask([("n", "1"), ("+", "+")][:], mask)
  @test.assert_eq(allow1, [true, true, false, false, false, false])
}
