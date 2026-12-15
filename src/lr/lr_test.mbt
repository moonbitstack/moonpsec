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
}
