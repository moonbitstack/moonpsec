// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
priv struct HexRule {}

///|
impl @peg.CustomRule for HexRule with fn parse(_, input, pos) {
  let mut cur = pos
  if cur + 2 > input.length() ||
    input.unsafe_get(cur) != '0'.to_int().to_uint16() ||
    input.unsafe_get(cur + 1) != 'x'.to_int().to_uint16() {
    return None
  }
  cur += 2
  let start = cur
  while cur < input.length() {
    let c = input.unsafe_get(cur).to_int().unsafe_to_char()
    if (c >= '0' && c <= '9') ||
      (c >= 'a' && c <= 'f') ||
      (c >= 'A' && c <= 'F') {
      cur += 1
    } else {
      break
    }
  }
  if cur == start {
    None
  } else {
    Some((input.clamped_view(start=pos, end=cur).to_owned(), cur))
  }
}

///|
test "peg parse builds lossless CST and validates via ValidateSink" {
  let dsl =
    #|ident = { !"end" ~ ('a'..'z' | '0'..'9' | '_')+ }
    #|pair  = { ident ~ "=" ~ (@hex | '0'..'9'+) }
    #|
  let g = match @peg.parse_grammar(dsl) {
    Ok(g) => g
    Err(d) => abort(d.message)
  }
  g.register_custom("hex", HexRule::{ })
  let out = g.parse("pair", "mask_0=0xFF0A")
  @test.assert_eq(out.is_ok(), true)
  let root = out.value.unwrap()
  @test.assert_eq(root.text(), "mask_0=0xFF0A")
  @test.assert_eq(g.validate("pair", "mask_0=0xFF0A"), true)
  @test.assert_eq(g.validate("pair", "end=1"), false)
}

///|
test "Warth left recursion: direct and indirect seed growing" {
  let dsl =
    #|expr = { expr ~ "+" ~ num | num }
    #|num  = { '0'..'9'+ }
    #|
  let g = match @peg.parse_grammar(dsl) {
    Ok(g) => g
    Err(d) => abort(d.message)
  }
  let out = g.parse("expr", "1+2+34")
  @test.assert_eq(out.is_ok(), true)
  let root = out.value.unwrap()
  @test.assert_eq(root.text(), "1+2+34")

  // Indirect mutual left recursion: a -> b 'x' | 'y'; b -> a 'z' | 'w'
  let mutual =
    #|a = { b ~ "x" | "y" }
    #|b = { a ~ "z" | "w" }
    #|
  let mg = match @peg.parse_grammar(mutual) {
    Ok(g) => g
    Err(d) => abort(d.message)
  }
  let mout = mg.parse("a", "wxzx")
  @test.assert_eq(mout.is_ok(), true)
  @test.assert_eq(mout.value.unwrap().text(), "wxzx")
}

///|
test "Cut ^ suppresses backtracking and Atomic/Silent control CST" {
  let dsl =
    #|stmt = { "let" ~ ^ ~ _(" ") ~ @('a'..'z'+) ~ "=" ~ '0'..'9'+ | "let" ~ 'a'..'z'+ }
    #|
  let g = match @peg.parse_grammar(dsl) {
    Ok(g) => g
    Err(d) => abort(d.message)
  }
  let ok = g.parse("stmt", "let foo=42")
  @test.assert_eq(ok.is_ok(), true)
  @test.assert_eq(ok.value.unwrap().text(), "letfoo=42")

  // After "let" + ^, failing to match "=" must NOT backtrack to second alt!
  let bad = g.parse("stmt", "letfoo")
  @test.assert_eq(bad.is_ok(), false)
  @test.assert_eq(bad.diagnostics.length() > 0, true)
}

///|
test "PS14: Cut ^ prefix eviction drops memo residency >70% and ParseConfig fuel caps execution" {
  let no_cut_dsl =
    #|file = { stmt+ }
    #|stmt = { key ~ "=" ~ val ~ ";" }
    #|key  = { 'a'..'z'+ }
    #|val  = { '0'..'9'+ }
  let with_cut_dsl =
    #|file = { stmt+ }
    #|stmt = { key ~ "=" ~ ^ ~ val ~ ";" }
    #|key  = { 'a'..'z'+ }
    #|val  = { '0'..'9'+ }
  let g_no = @peg.parse_grammar(no_cut_dsl).unwrap()
  let g_cut = @peg.parse_grammar(with_cut_dsl).unwrap()
  let src = "abc=123;".repeat(60)
  let (out_no, st_no) = g_no.parse_with("file", src)
  let (out_cut, st_cut) = g_cut.parse_with("file", src)
  @test.assert_eq(out_no.is_ok(), true)
  @test.assert_eq(out_cut.is_ok(), true)
  @test.assert_eq(out_cut.value.unwrap().text(), src)
  @test.assert_eq(st_cut.memo_evictions > 0, true)
  // Residency drops well over 70% when cut evicts completed prefix buckets.
  @test.assert_eq(st_cut.memo_entries * 10 < st_no.memo_entries * 3, true)

  // Low fuel cleanly aborts with Exceeded diagnostic.
  let (low_out, _) = g_no.parse_with("file", src, fuel=25)
  @test.assert_eq(low_out.is_ok(), false)
  @test.assert_eq(
    low_out.diagnostics[0].error_class(),
    @psec.ErrorClass::Exceeded,
  )
}
