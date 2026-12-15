///|
#coverage.skip
fn main {
  let sm = @psec.SourceMap::new()
  let src = "1 + 2 * 3"
  let fid = sm.add("expr.calc", src)

  let lexer : @lex.ModalLexer[String] = @lex.ModalLexer::new()
  lexer.add_mode("default", [
    @lex.LexRule::new("WS", @lex.Regex::whitespace(), skip=true),
    @lex.LexRule::new("n", @lex.Regex::digits()),
    @lex.LexRule::new("+", @lex.Regex::lit("+")),
    @lex.LexRule::new("*", @lex.Regex::lit("*")),
  ])

  let lr_g = @lr.LrGrammar::new("E")
  lr_g.set_prec("+", 1, Left)
  lr_g.set_prec("*", 2, Left)
  lr_g.add_rule("E", [NonTerm("E"), Term("+"), NonTerm("E")])
  lr_g.add_rule("E", [NonTerm("E"), Term("*"), NonTerm("E")])
  lr_g.add_rule("E", [Term("n")])
  let tbl = @lr.compile_lr(lr_g)

  let lex_out = lexer.tokenize(src, file=fid)
  let pairs = lex_out.value.unwrap_or([]).map(fn(t) { (t.kind, t.text) })
  let lr_out = tbl.parse(@psec.TokenInput::new(pairs[:]).as_input(), file=fid)
  println("LR CST: \{lr_out.value.unwrap().text()}")

  let glr_g = @glr.CfgGrammar::new("E")
  glr_g.add_rule("E", [NonTerm("E"), Term("+"), NonTerm("E")], priority=2)
  glr_g.add_rule("E", [NonTerm("E"), Term("*"), NonTerm("E")], priority=1)
  glr_g.add_rule("E", [Term("n")], priority=10)
  let forest = glr_g.parse_forest(pairs[:], file=fid).value.unwrap()
  println("GLR CST: \{forest.to_cst().unwrap().text()}")

  let ariadne = @diag.AriadneRenderer::new(sm)
  let sarif = @diag.SarifRenderer::new(sm)
  let bad_out = lexer.tokenize("1 + @", file=fid)
  for d in bad_out.diagnostics {
    @psec.DiagSink::emit(ariadne, d)
    @psec.DiagSink::emit(sarif, d)
  }
  println(ariadne.output())
  println("SARIF bytes: \{sarif.to_json_string().length()}")
}
