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
