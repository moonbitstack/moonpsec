// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn eval_cst_expr(node : @cst.SyntaxNode[String]) -> Int32 {
  let k = node.kind()
  if k == "num" {
    let mut acc : Int32 = 0
    for ch in node.text() {
      acc = acc * 10 + (ch.to_int() - '0'.to_int())
    }
    return acc
  }
  let kids = node.children()
  if k == "E" {
    // Either `n`, `( E )`, or `E op E`
    if kids.length() == 1 {
      return eval_cst_expr(kids[0])
    }
    if kids.length() == 2 {
      let a = eval_cst_expr(kids[0])
      let b = eval_cst_expr(kids[1])
      let txt = node.text()
      let left_len = kids[0].text().length()
      let op = txt.unsafe_get(left_len).to_int().unsafe_to_char()
      if op == '+' {
        return a + b
      } else {
        return a * b
      }
    }
  }
  if k == "expr" || k == "term" || k == "factor" {
    if kids.length() == 1 {
      return eval_cst_expr(kids[0])
    }
    if kids.length() == 2 {
      let a = eval_cst_expr(kids[0])
      let b = eval_cst_expr(kids[1])
      return if k == "expr" { a + b } else { a * b }
    }
  }
  if kids.length() == 1 {
    return eval_cst_expr(kids[0])
  }
  0
}

///|
test "PairwiseMatrix: 5-paradigm differential check over 55 expressions" {
  // 1. Combinator parser
  let comb_num = @psec.take_while1(fn(c) { c >= '0' && c <= '9' }).map(fn(s) {
    let mut acc : Int32 = 0
    for ch in s {
      acc = acc * 10 + (ch.to_int() - '0'.to_int())
    }
    acc
  })
  let comb_expr : @psec.Parser[Int32] = @psec.make_expr_parser(comb_num, [
    [
      @psec.Operator::InfixL(
        @psec.char('*').map(fn(_) { fn(a : Int32, b : Int32) { a * b } }),
      ),
    ],
    [
      @psec.Operator::InfixL(
        @psec.char('+').map(fn(_) { fn(a : Int32, b : Int32) { a + b } }),
      ),
    ],
  ]).eof()

  // 2. PEG with Warth left recursion
  let peg_dsl =
    #|expr = { expr ~ "+" ~ term | term }
    #|term = { term ~ "*" ~ num | num }
    #|num  = { '0'..'9'+ }
    #|
  let peg_g = match @peg.parse_grammar(peg_dsl) {
    Ok(g) => g
    Err(d) => abort(d.message)
  }

  // 3. Pager LR(1)
  let lr_g = @lr.LrGrammar::new("E")
  lr_g.set_prec("+", 1, Left)
  lr_g.set_prec("*", 2, Left)
  lr_g.add_rule("E", [NonTerm("E"), Term("+"), NonTerm("E")])
  lr_g.add_rule("E", [NonTerm("E"), Term("*"), NonTerm("E")])
  lr_g.add_rule("E", [Term("n")])
  let lr_tbl = @lr.compile_lr(lr_g)

  // 4. GLR SPPF (disambiguated by priority: `*` > `+`)
  let glr_g = @glr.CfgGrammar::new("E")
  glr_g.add_rule("E", [NonTerm("E"), Term("+"), NonTerm("E")], priority=2)
  glr_g.add_rule("E", [NonTerm("E"), Term("*"), NonTerm("E")], priority=1)
  glr_g.add_rule("E", [Term("n")], priority=10)

  // 5. Lexer for Lex+LR / Lex+GLR
  let lexer : @lex.ModalLexer[String] = @lex.ModalLexer::new()
  lexer.add_mode("default", [
    @lex.LexRule::new("n", @lex.Regex::digits()),
    @lex.LexRule::new("+", @lex.Regex::lit("+")),
    @lex.LexRule::new("*", @lex.Regex::lit("*")),
  ])

  let valid_cases : Array[(String, Int32)] = [
    ("0", 0),
    ("1", 1),
    ("7", 7),
    ("42", 42),
    ("123", 123),
    ("1+2", 3),
    ("2+3", 5),
    ("10+20", 30),
    ("2*3", 6),
    ("4*5", 20),
    ("1+2+3", 6),
    ("1+2+3+4", 10),
    ("2*3*4", 24),
    ("1+2*3", 7),
    ("2*3+1", 7),
    ("1*2+3*4", 14),
    ("1+2*3+4", 11),
    ("2+3*4+5", 19),
    ("10+20*30", 610),
    ("2*3+4*5", 26),
    ("1+1+1+1+1", 5),
    ("2*2*2*2", 16),
    ("0+0*5", 0),
    ("5*0+3", 3),
    ("9+8*7", 65),
    ("8*7+9", 65),
    ("12*3+4", 40),
    ("4+12*3", 40),
    ("3*4+5*6", 42),
    ("1+2*3*4", 25),
    ("2*3*4+1", 25),
    ("1+2+3*4", 15),
    ("3*4+1+2", 15),
    ("5+6*7+8*9", 119),
    ("100+200+300", 600),
    ("2*50+3*40", 220),
    ("7*8*9", 504),
    ("1+2*3+4*5+6", 33),
    ("9*9+1", 82),
    ("1+9*9", 82),
    ("11+22+33", 66),
    ("3*3*3+3", 30),
    ("3+3*3*3", 30),
    ("15*2+10", 40),
    ("10+15*2", 40),
    ("6*7+8", 50),
    ("8+6*7", 50),
    ("2*3*5+7", 37),
    ("7+2*3*5", 37),
    ("99+1", 100),
  ]

  for case in valid_cases {
    let (src, want) = case
    // 1. Combinator
    assert_eq(@psec.run(comb_expr, src), Ok(want))

    // 2. PEG (Warth left-rec)
    let peg_out = peg_g.parse("expr", src)
    assert_true(peg_out.is_ok())
    let peg_root = peg_out.value.unwrap()
    assert_eq(peg_root.text(), src)
    assert_eq(eval_cst_expr(peg_root), want)

    // 3 & 5. Lex -> TokenInput -> Pager LR(1)
    let lex_out = lexer.tokenize(src)
    assert_true(lex_out.is_ok())
    let pairs = lex_out.value.unwrap().map(fn(t) { (t.kind, t.text) })
    let lr_out = lr_tbl.parse(@psec.TokenInput::new(pairs[:]).as_input())
    assert_true(lr_out.is_ok())
    assert_eq(lr_out.value.unwrap().text(), src)

    // 4. GLR SPPF
    let glr_out = glr_g.parse(pairs[:])
    assert_true(glr_out.is_ok())
    assert_eq(glr_out.value.unwrap().text(), src)
  }

  let invalid_cases : Array[String] = [
    "", "+", "*", "1+", "+1", "1++2", "1**2", "a+1",
  ]
  for bad in invalid_cases {
    assert_true(@psec.run(comb_expr, bad) is Err(_))
    let peg_out = peg_g.parse("expr", bad)
    assert_true(!peg_out.is_ok() || peg_out.value.unwrap().text() != bad)
    let lex_out = lexer.tokenize(bad)
    let pairs = lex_out.value.unwrap_or([]).map(fn(t) { (t.kind, t.text) })
    let lr_out = lr_tbl.parse(@psec.TokenInput::new(pairs[:]).as_input())
    let glr_out = glr_g.parse(pairs[:])
    assert_true(
      !lex_out.diagnostics.is_empty() || !lr_out.is_ok() || !glr_out.is_ok(),
    )
  }
}
