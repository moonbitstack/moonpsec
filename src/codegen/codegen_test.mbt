// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "compile-time #psec.peg codegen emits AST constructors and parse_peg helpers" {
  let src =
    #|#psec.peg(grammar="ident = { !\"end\" ~ ('a'..'z' | '0'..'9' | '_')+ }\npair = { ident ~ \"=\" ~ (@hex | '0'..'9'+) }", start="pair")
    #|pub struct PairGrammar {}
  let code = @gen.render(@codegen.PegGenerator::new(), [("pair.mbt", src)])
  assert_true(
    code.contains("pub fn PairGrammar::peg_grammar() -> @peg.Grammar"),
  )
  assert_true(code.contains("pub fn PairGrammar::parse_peg("))
  assert_true(code.contains("pub fn PairGrammar::parse_peg_with("))
  assert_true(code.contains("@peg.PegExpr::Custom(\"hex\")"))
  assert_true(code.contains("@peg.PegExpr::NotPred("))
  assert_true(code.contains("g.add_rule("))
  assert_true(code.contains("\"pair\""))
}

///|
test "#psec.rule attributes compose into a valid grammar" {
  let src =
    #|#psec.peg(start="expr")
    #|#psec.rule(name="num", expr="'0'..'9'+")
    #|#psec.rule(name="expr", expr="num ~ (\"+\" ~ num)*")
    #|pub struct CalcGrammar {}
  let code = @gen.render(@codegen.PegGenerator::new(), [("calc.mbt", src)])
  assert_true(code.contains("pub fn CalcGrammar::peg_grammar()"))
  assert_true(code.contains("\"expr\""))
  assert_true(code.contains("\"num\""))
}

///|
test "static left-recursion detector refuses direct and indirect cycles" {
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
test "malformed PEG grammar is refused at codegen time" {
  let bad =
    #|#psec.peg(grammar="broken = { ", start="broken")
    #|pub struct BadSyntax {}
  let res : Result[String, Error] = Ok(
    @gen.render(@codegen.PegGenerator::new(), [("bad_syntax.mbt", bad)]),
  ) catch {
    e => Err(e)
  }
  assert_true(res is Err(_))
}
