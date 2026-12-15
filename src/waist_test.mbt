// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "SourceMap, Span, and Input commit/restore" {
  let sm = @moonpsec.SourceMap::new()
  let f = sm.add("a.txt", "alpha\nbeta\ngamma")
  let sf = sm.get(f).unwrap()
  assert_eq(sf.line_col(0), (1, 1))
  assert_eq(sf.line_col(6), (2, 1))
  assert_eq(sf.line_col(11), (3, 1))
  let sp = @moonpsec.Span::new(f, 6, 10)
  assert_eq(sm.snippet(sp), "beta")

  let u8 = @moonpsec.Utf8Input::new(b"ab"[:]).as_input()
  assert_eq(u8.advance(), Some('a'))
  u8.commit()
  let mk = u8.checkpoint()
  assert_eq(u8.advance(), Some('b'))
  u8.restore(mk)
  assert_eq(u8.peek(), Some('b'))
  u8.restore(0) // clamped: cannot rollback before committed offset 1
  assert_eq(u8.pos(), 1)

  let u16 = @moonpsec.Utf16Input::new("xy").as_input()
  assert_eq(u16.advance(), Some('x'))
  assert_eq(u16.peek(), Some('y'))
}

///|
test "ValidateSink and AstSink share the same event protocol" {
  let val : @moonpsec.ValidateSink[String] = @moonpsec.ValidateSink::new()
  let vs = val.as_sink()
  vs.start_node("Add")
  vs.token("Int", "2")
  vs.token("Int", "3")
  vs.finish_node()
  assert_eq(val.is_valid(), true)
  assert_eq(val.node_count, 1)
  assert_eq(val.token_count, 2)

  let ast : @moonpsec.AstSink[String, Int32] = @moonpsec.AstSink::new(
    on_token=fn(_k, t) { if t == "2" { 2 } else if t == "3" { 3 } else { 0 } },
    on_node=fn(_k, kids) { kids[0] + kids[1] },
  )
  let asink = ast.as_sink()
  asink.start_node("Add")
  asink.token("Int", "2")
  asink.token("Int", "3")
  asink.finish_node()
  assert_eq(ast.finish(), Some(5))
}

///|
test "CtxParser TypeScope, IndentLayout, DynamicOpTable, and cpct_recover" {
  let ts = @moonpsec.TypeScope::new().define_type("MyInt")
  assert_eq(ts.is_type("MyInt"), true)
  let ts2 = ts.push_scope().define_type("LocalT")
  assert_eq(ts2.is_type("LocalT"), true)
  assert_eq(ts2.pop_scope().is_type("LocalT"), false)

  let lay = @moonpsec.IndentLayout::new(base=1)
    .push(5)
    .unwrap()
    .push(9)
    .unwrap()
  let (popped, dedents) = lay.pop_to(1).unwrap()
  assert_eq(dedents, 2)
  assert_eq(popped.current(), 1)

  let dyn_ops : @moonpsec.DynamicOpTable[Int32] = @moonpsec.DynamicOpTable::new()
  dyn_ops.register(
    1,
    @moonpsec.Operator::InfixL(
      @moonpsec.char('+').map(fn(_) { fn(a : Int32, b : Int32) { a + b } }),
    ),
  )
  dyn_ops.register(
    2,
    @moonpsec.Operator::InfixL(
      @moonpsec.char('*').map(fn(_) { fn(a : Int32, b : Int32) { a * b } }),
    ),
  )
  let num = @moonpsec.digit.map(fn(c) { c.to_int() - '0'.to_int() })
  let expr = dyn_ops.build(num)
  assert_eq(@moonpsec.run(expr, "1+2*3"), Ok(7))

  let repairs = @moonpsec.cpct_recover(["bad", ";"][:], [";"][:])
  assert_eq(repairs[0].cost, 1)
}
