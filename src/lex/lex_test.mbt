// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "Hopcroft DFA minimization and byte class compression" {
  let re = @lex.Regex::Alt([@lex.Regex::lit("ab"), @lex.Regex::lit("ac")])
  let table = @lex.compile_dfa([(re, 0)][:])
  @test.assert_eq(table.num_states <= table.unminimized_states, true)
  @test.assert_eq(table.num_classes <= 5, true)

  // `ab | cb` has separate subset states after `'a'` and `'c'` that Hopcroft merges.
  let re2 = @lex.Regex::Alt([@lex.Regex::lit("ab"), @lex.Regex::lit("cb")])
  let t2 = @lex.compile_dfa([(re2, 0)][:])
  @test.assert_eq(t2.num_states < t2.unminimized_states, true)
  @test.assert_eq(t2.match_longest(b"ab"[:], 0), Some((0, 2)))
  @test.assert_eq(t2.match_longest(b"cb"[:], 0), Some((0, 2)))
  @test.assert_eq(t2.match_longest(b"ax"[:], 0), None)
}

///|
test "ModalLexer tokenizes with mode stack, skip, and priority" {
  let lexer : @lex.ModalLexer[String] = @lex.ModalLexer::new()
  lexer.add_mode("default", [
    @lex.LexRule::new("WS", @lex.Regex::whitespace(), skip=true),
    @lex.LexRule::new("LET", @lex.Regex::lit("let"), priority=10),
    @lex.LexRule::new("ID", @lex.Regex::ident(), priority=1),
    @lex.LexRule::new("NUM", @lex.Regex::digits(), priority=1),
    @lex.LexRule::new("STR_OPEN", @lex.Regex::lit("\""), push_mode=Some("str")),
  ])
  lexer.add_mode("str", [
    @lex.LexRule::new("STR_CLOSE", @lex.Regex::lit("\""), pop_mode=true),
    @lex.LexRule::new(
      "STR_TEXT",
      @lex.Regex::Plus(@lex.Regex::char_range('a', 'z')),
    ),
  ])
  let out = lexer.tokenize("let letter = 42 \"hello\"")
  @test.assert_eq(out.diagnostics.length(), 1)
  let kinds = out.value.unwrap().map(fn(t) { (t.kind, t.text) })
  @test.assert_eq(kinds, [
    ("LET", "let"),
    ("ID", "letter"),
    ("NUM", "42"),
    ("STR_OPEN", "\""),
    ("STR_TEXT", "hello"),
    ("STR_CLOSE", "\""),
  ])
}
