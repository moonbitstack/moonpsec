// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "GLR SPPF packs ambiguous parses and disambiguates by priority" {
  let g = @glr.CfgGrammar::new("E")
  g.add_rule("E", [NonTerm("E"), Term("+"), NonTerm("E")], priority=1)
  g.add_rule("E", [Term("n")], priority=10)

  let toks : Array[(String, String)] = [
    ("n", "1"),
    ("+", "+"),
    ("n", "2"),
    ("+", "+"),
    ("n", "3"),
  ]
  let out = g.parse_forest(toks[:])
  @test.assert_eq(out.is_ok(), true)
  let forest = out.value.unwrap()
  // `1 + 2 + 3` has 2 distinct derivations: `(1+2)+3` and `1+(2+3)`.
  @test.assert_eq(forest.derivation_count(), 2)
  let cst = forest.to_cst().unwrap()
  @test.assert_eq(cst.text(), "1+2+3")
  let cst_first = forest
    .to_cst(strategy=@glr.Disambiguate::PreferFirst)
    .unwrap()
  @test.assert_eq(cst_first.text(), "1+2+3")
}

///|
test "GLR handles epsilon rules and reports diagnostics on failure" {
  let g = @glr.CfgGrammar::new("List")
  g.add_rule("List", [Term("a"), NonTerm("List")])
  g.add_rule("List", []) // epsilon

  let ok = g.parse([("a", "a"), ("a", "a")][:])
  @test.assert_eq(ok.is_ok(), true)
  @test.assert_eq(ok.value.unwrap().text(), "aa")

  let bad = g.parse([("a", "a"), ("b", "b")][:])
  @test.assert_eq(bad.is_ok(), false)
  @test.assert_eq(bad.diagnostics.length(), 1)
}

///|
test "PS17: RNGLR differential parity with Earley, right-nulled rules, ForestFilter, and bounded derivations" {
  // 1. Ambiguous expression: Catalan derivation counts C_1=1, C_2=2, C_3=5, C_4=14
  let g = @glr.CfgGrammar::new("E")
  g.add_rule("E", [NonTerm("E"), Term("+"), NonTerm("E")], priority=1)
  g.add_rule("E", [Term("n")], priority=10)
  let cases : Array[(Array[(String, String)], Int32)] = [
    ([("n", "1")], 1),
    ([("n", "1"), ("+", "+"), ("n", "2")], 1),
    ([("n", "1"), ("+", "+"), ("n", "2"), ("+", "+"), ("n", "3")], 2),
    (
      [
        ("n", "1"),
        ("+", "+"),
        ("n", "2"),
        ("+", "+"),
        ("n", "3"),
        ("+", "+"),
        ("n", "4"),
      ],
      5,
    ),
    (
      [
        ("n", "1"),
        ("+", "+"),
        ("n", "2"),
        ("+", "+"),
        ("n", "3"),
        ("+", "+"),
        ("n", "4"),
        ("+", "+"),
        ("n", "5"),
      ],
      14,
    ),
  ]
  for pair in cases {
    let (toks, want_derivs) = pair
    let earley = g.parse_forest(toks[:]).value.unwrap()
    let (rnglr_out, stats) = g.parse_rnglr_with_stats(toks[:])
    @test.assert_eq(rnglr_out.is_ok(), true)
    let rnglr = rnglr_out.value.unwrap()
    @test.assert_eq(earley.derivation_count(), want_derivs)
    @test.assert_eq(rnglr.derivation_count(), want_derivs)
    @test.assert_eq(stats.gss_nodes > 0, true)
    if want_derivs >= 5 {
      @test.assert_eq(stats.gss_merges > 0, true)
    }
    let enum_trees = rnglr.derivations(max_count=20)
    @test.assert_eq(enum_trees.length(), want_derivs)
  }

  // 2. Right-nulled grammar S -> A B; A -> 'a' | eps; B -> 'b' | eps
  let rn = @glr.CfgGrammar::new("S")
  rn.add_rule("S", [NonTerm("A"), NonTerm("B")])
  rn.add_rule("A", [Term("a")])
  rn.add_rule("A", [])
  rn.add_rule("B", [Term("b")])
  rn.add_rule("B", [])
  for input in [[], [("a", "a")], [("b", "b")], [("a", "a"), ("b", "b")]] {
    let e_out = rn.parse_forest(input[:])
    let r_out = rn.parse_rnglr(input[:])
    @test.assert_eq(e_out.is_ok(), true)
    @test.assert_eq(r_out.is_ok(), true)
    @test.assert_eq(
      e_out.value.unwrap().derivation_count(),
      r_out.value.unwrap().derivation_count(),
    )
  }

  // 3. ForestFilter: left vs right associativity + custom pruning
  let toks3 : Array[(String, String)] = [
    ("n", "1"),
    ("+", "+"),
    ("n", "2"),
    ("+", "+"),
    ("n", "3"),
  ]
  let forest = g.parse_rnglr(toks3[:]).value.unwrap()
  let left_cst = forest
    .to_cst_with(@glr.PriorityFilter::new(prefer_left=true))
    .unwrap()
  let right_cst = forest
    .to_cst_with(@glr.PriorityFilter::new(prefer_left=false))
    .unwrap()
  @test.assert_eq(left_cst.children()[0].text(), "1+2")
  @test.assert_eq(right_cst.children()[0].text(), "1")

  let pruned = forest.prune(@glr.PriorityFilter::new(prefer_left=true))
  @test.assert_eq(pruned.derivation_count(), 1)

  let reject_all = @glr.FnFilter::new(fn(_, _, _) { None })
  @test.assert_eq(forest.to_cst_with(reject_all) is None, true)
}
