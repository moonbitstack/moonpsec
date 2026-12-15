// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "AriadneRenderer and SarifRenderer emit multi-file diagnostics" {
  let sm = @psec.SourceMap::new()
  let f1 = sm.add("main.mbt", "let x = 1 +\nlet y = 2\n")
  let diag = @psec.Diagnostic::error("unexpected keyword `let`", code="E0101")
    .with_label(@psec.Span::new(f1, 12, 15), "expected expression")
    .with_suggestion(@psec.Span::new(f1, 11, 11), "0", "insert operand")

  let ariadne = @diag.AriadneRenderer::new(sm)
  @psec.DiagSink::emit(ariadne, diag)
  let text = ariadne.output()
  @test.assert_eq(text.contains("main.mbt:2:1"), true)
  @test.assert_eq(text.contains("^^^ expected expression"), true)

  let sarif = @diag.SarifRenderer::new(sm)
  @psec.DiagSink::emit(sarif, diag)
  let json = sarif.to_json_string()
  @test.assert_eq(json.contains("\"version\":\"2.1.0\""), true)
  @test.assert_eq(json.contains("E0101"), true)
}

///|
test "damerau_levenshtein and did_you_mean" {
  @test.assert_eq(@diag.damerau_levenshtein("fro", "for"), 1)
  @test.assert_eq(
    @diag.did_you_mean("pritn", ["print", "println", "let"][:]),
    Some("print"),
  )
}

///|
test "AriadneRenderer aligns CJK wide characters using moonucd width" {
  @test.assert_eq(@diag.display_width("中文"), 4)
  let sm = @psec.SourceMap::new()
  let f = sm.add("zh.mbt", "let 中文 = err\n")
  let diag = @psec.Diagnostic::error("unknown identifier", code="E0201").with_label(
    @psec.Span::new(f, 9, 12),
    "not found",
  )
  let ariadne = @diag.AriadneRenderer::new(sm)
  @psec.DiagSink::emit(ariadne, diag)
  let text = ariadne.output()
  // "let 中文 = " -> 4 + 4 + 3 = 11 visual columns, "err" -> 3 carets
  @test.assert_eq(text.contains("│            ^^^ not found"), true)
}
