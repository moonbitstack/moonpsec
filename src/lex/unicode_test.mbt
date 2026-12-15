// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "is_xid_start and is_xid_continue cover ASCII, Greek, CJK, and digits" {
  @test.assert_eq(@lex.is_xid_start('a'), true)
  @test.assert_eq(@lex.is_xid_start('α'), true)
  @test.assert_eq(@lex.is_xid_start('汉'), true)
  @test.assert_eq(@lex.is_xid_start('0'), false)
  @test.assert_eq(@lex.is_xid_start('+'), false)
  @test.assert_eq(@lex.is_xid_continue('0'), true)
  @test.assert_eq(@lex.is_xid_continue('_'), true)
  @test.assert_eq(@lex.is_xid_continue('字'), true)
  @test.assert_eq(@lex.is_xid_continue(' '), false)
}

///|
test "scan_xid_ident scans Unicode identifiers and returns UTF-16 end offset" {
  let src = "let 变量_1 + αβ = 3"
  @test.assert_eq(@lex.scan_xid_ident(src, 0), Some(("let", 3)))
  @test.assert_eq(@lex.scan_xid_ident(src, 4), Some(("变量_1", 8)))
  @test.assert_eq(@lex.scan_xid_ident(src, 9), None)
  @test.assert_eq(@lex.scan_xid_ident(src, 11), Some(("αβ", 13)))
  @test.assert_eq(@lex.scan_xid_ident("_x9!", 0), Some(("_x9", 3)))
  @test.assert_eq(@lex.scan_xid_ident("1abc", 0), None)
}
