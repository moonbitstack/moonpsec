// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "compile-time #psec.peg codegen emits AST constructors and ParseOutput helpers" {
  let src =
    #|#psec.peg(grammar="ident = { !\"end\" ~ ('a'..'z' | '0'..'9' | '_')+ }\npair = { ident ~ \"=\" ~ (@hex | '0'..'9'+) }", start="pair")
    #|pub struct PairGrammar {}
  let code = @gen.render(@codegen.PegGenerator::new(), [("pair.mbt", src)])
  assert_true(
    code.contains("pub fn PairGrammar::peg_grammar() -> @peg.Grammar"),
  )
  assert_true(code.contains("pub fn PairGrammar::parse_peg("))
  assert_true(code.contains("@psec.ParseOutput[@cst.SyntaxNode[String]]"))
  assert_true(code.contains("@peg.PegExpr::Custom(\"hex\")"))
  assert_true(code.contains("@peg.PegExpr::NotPred("))
  assert_true(code.contains("g.add_rule("))
  assert_true(code.contains("\"pair\""))
}

///|
test "#psec.rule attributes compose into a valid grammar and left_rec opt-in works" {
  let src =
    #|#psec.peg(start="expr", left_rec="true")
    #|#psec.rule(name="num", expr="'0'..'9'+")
    #|#psec.rule(name="expr", expr="expr ~ \"+\" ~ num | num")
    #|pub struct CalcGrammar {}
  let code = @gen.render(@codegen.PegGenerator::new(), [("calc.mbt", src)])
  assert_true(code.contains("pub fn CalcGrammar::peg_grammar()"))
  assert_true(code.contains("\"expr\""))
  assert_true(code.contains("\"num\""))
}

///|
test "static left-recursion detector refuses direct and indirect cycles by default" {
  let direct =
    #|#psec.peg(grammar="a = { a ~ \"x\" | \"x\" }", start="a")
    #|pub struct BadDirect {}
  let res1 : Result[String, Error] = Ok(
    @gen.render(@codegen.PegGenerator::new(), [("bad1.mbt", direct)]),
  ) catch {
    e => Err(e)
  }
  assert_true(res1 is Err(_))

  let indirect =
    #|#psec.peg(grammar="a = { b? ~ a | \"z\" }\nb = { \"b\"? }", start="a")
    #|pub struct BadIndirect {}
  let res2 : Result[String, Error] = Ok(
    @gen.render(@codegen.PegGenerator::new(), [("bad2.mbt", indirect)]),
  ) catch {
    e => Err(e)
  }
  assert_true(res2 is Err(_))
}

///|
test "compile-time #psec.lex generates Hopcroft-minimized DfaTable" {
  let src =
    #|#psec.lex
    #|#psec.tok(kind="NUM", pattern="[0-9]+")
    #|#psec.tok(kind="ID", pattern="[a-zA-Z_][a-zA-Z0-9_]*")
    #|pub struct MyLexer {}
  let code = @gen.render(@codegen.LexGenerator::new(), [("lex.mbt", src)])
  assert_true(code.contains("pub fn MyLexer::dfa_table() -> @lex.DfaTable"))
  assert_true(code.contains("num_states:"))
  assert_true(code.contains("\"NUM\""))
}

///|
test "compile-time #psec.lr generates Pager LR(1) table and refuses conflicts" {
  let ok_src =
    #|#psec.lr(start="S")
    #|#psec.prod(lhs="S", rhs="S '+' 'n'")
    #|#psec.prod(lhs="S", rhs="'n'")
    #|pub struct GoodLr {}
  let code = @gen.render(@codegen.LrGenerator::new(), [("good_lr.mbt", ok_src)])
  assert_true(code.contains("pub fn GoodLr::lr_table() -> @lr.LrTable"))

  let bad_src =
    #|#psec.lr(start="E")
    #|#psec.prod(lhs="E", rhs="E '+' E")
    #|#psec.prod(lhs="E", rhs="'n'")
    #|pub struct AmbigLr {}
  let res : Result[String, Error] = Ok(
    @gen.render(@codegen.LrGenerator::new(), [("bad_lr.mbt", bad_src)]),
  ) catch {
    e => Err(e)
  }
  assert_true(res is Err(_))
}

///|
test "PS18: generated #psec.{lex,peg,lr} state machines parse cleanly as valid MoonBit" {
  let lex_src =
    #|#psec.lex
    #|#psec.tok(kind="KW", pattern="let", priority="10")
    #|#psec.tok(kind="ID", pattern="[a-zA-Z_][a-zA-Z0-9_]*", priority="1")
    #|#psec.tok(kind="NUM", pattern="[0-9]+")
    #|pub struct FastLex {}
  let lex_code = @gen.render(@codegen.LexGenerator::new(), [
    ("fast_lex.mbt", lex_src),
  ])
  assert_true(lex_code.contains("pub fn FastLex::match_next("))
  @gen.verify_generated_source(lex_code, file="fast_lex.g.mbt")

  let peg_src =
    #|#psec.peg(start="expr", left_rec="true")
    #|#psec.rule(name="num", expr="'0'..'9'+")
    #|#psec.rule(name="expr", expr="expr ~ \"+\" ~ num | num")
    #|pub struct FastPeg {}
  let peg_code = @gen.render(@codegen.PegGenerator::new(), [
    ("fast_peg.mbt", peg_src),
  ])
  assert_true(peg_code.contains("pub fn FastPeg::match_peg("))
  @gen.verify_generated_source(peg_code, file="fast_peg.g.mbt")

  let lr_src =
    #|#psec.lr(start="E")
    #|#psec.prec(term="+", level="1", assoc="left")
    #|#psec.prec(term="*", level="2", assoc="left")
    #|#psec.prod(lhs="E", rhs="E '+' E")
    #|#psec.prod(lhs="E", rhs="E '*' E")
    #|#psec.prod(lhs="E", rhs="'n'")
    #|pub struct FastLr {}
  let lr_code = @gen.render(@codegen.LrGenerator::new(), [
    ("fast_lr.mbt", lr_src),
  ])
  assert_true(
    lr_code.contains("pub fn FastLr::compressed_table() -> @lr.CompressedTable"),
  )
  assert_true(lr_code.contains("pub fn FastLr::parse_lr("))
  @gen.verify_generated_source(lr_code, file="fast_lr.g.mbt")
}
