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

///|
priv struct BracketCustom {}

///|
impl @moonpsec.CustomParser for BracketCustom with fn parse_custom(_, st) {
  match st.peek() {
    Some('<') => {
      let mut cur = st.step()
      let buf = StringBuilder()
      while cur.peek() is Some(ch) && ch != '>' {
        buf.write_char(ch)
        cur = cur.step()
      }
      match cur.peek() {
        Some('>') => @moonpsec.Reply::ok(buf.to_string(), cur.step())
        _ =>
          @moonpsec.Reply::err(
            {
              position: cur.position(),
              got: None,
              want: [@moonpsec.Item::Token('>')],
              notes: [],
            },
            consumed=true,
          )
      }
    }
    _ =>
      @moonpsec.Reply::err({
        position: st.position(),
        got: None,
        want: [@moonpsec.Item::Token('<')],
        notes: [],
      })
  }
}

///|
test "PS10: CustomParser escape hatch and moonknob ParseConfig depth/fuel Exceeded" {
  let tag = @moonpsec.Parser::custom(BracketCustom::{ })
  assert_eq(@moonpsec.run(tag, "<hello>"), Ok("hello"))

  let cfg = @moonpsec.resolve_parse_config(max_depth=256, fuel=50000, tab=4)
  assert_eq(cfg.max_depth, 256)
  assert_eq(cfg.fuel, 50000)
  assert_eq(cfg.tab, 4)

  // 10,000 nested '(' with max_depth=256 MUST cleanly raise Exceeded (zero stack overflow).
  let nested : @moonpsec.Parser[Unit] = @moonpsec.recursive(fn(self) {
    @moonpsec.between(@moonpsec.char('('), @moonpsec.char(')'), self).or(
      @moonpsec.pure(()),
    )
  })
  let deep_input = "(".repeat(10000) + ")".repeat(10000)
  let res : Result[Unit, @moonpsec.ParseError] = Ok(
    @moonpsec.run_with(nested, deep_input, max_depth=256),
  ) catch {
    e => Err(e)
  }
  match res {
    Err(e) => {
      assert_eq(e.error_class(), @moonpsec.ErrorClass::Exceeded)
      assert_true(e is @moonpsec.ParseError::Exceeded(..))
    }
    Ok(_) => abort("expected Exceeded on 10,000 nested parens")
  }

  // Low fuel cleanly triggers Exceeded.
  let many_a = @moonpsec.char('a').many()
  let fuel_res : Result[Array[Char], @moonpsec.ParseError] = Ok(
    @moonpsec.run_with(many_a, "a".repeat(200), fuel=50),
  ) catch {
    e => Err(e)
  }
  match fuel_res {
    Err(e) => assert_eq(e.error_class(), @moonpsec.ErrorClass::Exceeded)
    Ok(_) => abort("expected fuel exhaustion")
  }

  // Normal syntax error maps to ErrorClass::Refused.
  let syn_res : Result[Char, @moonpsec.ParseError] = Ok(
    @moonpsec.run_with(@moonpsec.char('a'), "z"),
  ) catch {
    e => Err(e)
  }
  match syn_res {
    Err(e) => assert_eq(e.error_class(), @moonpsec.ErrorClass::Refused)
    Ok(_) => abort("expected Refused")
  }
}

///|
test "PS11: PagedInput bounded sliding window drops prefix memory on commit" {
  let chunk_size : Int32 = 256
  let total_chunks : Int32 = 400 // 102,400 bytes streamed
  let idx : Ref[Int32] = Ref(0)
  let chunk_bytes = Bytes::make(chunk_size, b'x')
  let paged = @moonpsec.PagedInput::new(fn() {
    if idx.val < total_chunks {
      idx.val = idx.val + 1
      Some(chunk_bytes)
    } else {
      None
    }
  })
  let inp = paged.as_input()
  let mut count : Int32 = 0
  while inp.advance() is Some(b) {
    assert_eq(b, b'x')
    count = count + 1
    if count % chunk_size == 0 {
      inp.commit()
      assert_eq(paged.buffered_len(), 0)
    }
  }
  assert_eq(count, chunk_size * total_chunks)
  assert_true(paged.peak_buffered() <= chunk_size)
  assert_eq(inp.is_eof(), true)
}

///|
test "PS12: nested_delimiters, skip_then_retry_until, and 5-error run_recovering" {
  let parens = @moonpsec.nested_delimiters(
    '(',
    ')',
    @moonpsec.take_while1(fn(c) { c.is_ascii_digit() }),
    "0",
  )
  let ok_p = @moonpsec.run(parens, "(42)").unwrap()
  assert_eq(ok_p.value, "42")
  assert_eq(ok_p.refusal is None, true)

  // Unparseable inner with nested delimiters skips cleanly to matching ')'.
  let bad_p = @moonpsec.run(parens, "(bad(inner)junk)").unwrap()
  assert_eq(bad_p.value, "0")
  assert_eq(bad_p.refusal is Some(_), true)

  // skip_then_retry_until skips junk until a valid digit appears before ';'.
  let retry_num = @moonpsec.take_while1(fn(c) { c.is_ascii_digit() }).skip_then_retry_until(
    @moonpsec.char(';'),
    "0",
  )
  let r = @moonpsec.run_partial(retry_num, "???99;").unwrap()
  assert_eq(r.0.value, "99")
  assert_eq(r.0.refusal is Some(_), true)
  assert_eq(r.1.to_owned(), ";")

  // Multi-error single pass: 5 independent malformed items in one source file.
  let item = @moonpsec.nested_delimiters(
    '(',
    ')',
    @moonpsec.take_while1(fn(c) { c.is_ascii_digit() }),
    "ERR",
  ).skip(@moonpsec.char(';').optional())
  let src = "(1);(bad1);(2);(bad2);(bad3);(3);(bad4);(bad5);"
  let out = @moonpsec.run_recovering(item.many(), src)
  assert_eq(out.diagnostics.length(), 5)
  assert_eq(out.value.unwrap().length(), 8)
  for d in out.diagnostics {
    assert_eq(d.error_class(), @moonpsec.ErrorClass::Refused)
  }
}

///|
test "PS20: predict_expected and prefix-trie TokenMask" {
  let kw = @moonpsec.string("let")
    .skip(@moonpsec.char(' '))
    .then(
      @moonpsec.choice([
        @moonpsec.string("true"),
        @moonpsec.string("false"),
        @moonpsec.string("null"),
      ]),
    )
  let exp = @moonpsec.predict_expected(kw, "let ")
  assert_eq(exp.offset, 4)
  assert_eq(exp.tokens, ["false", "null", "true"])
  assert_eq(exp.accepts_eof, false)

  let vocab = ["tr", "true", "truex", "fa", "false", "null", "xyz", ""]
  let mask = @moonpsec.TokenMask::from_vocab(vocab[:])
  let allowed = mask.allowed_for(exp)
  assert_eq(allowed, [true, true, true, true, true, true, false, false])
  let ids = mask.allowed_ids(exp)
  assert_eq(ids, [0, 1, 2, 3, 4, 5])

  // Parser-exact prefix trie pruning rejects "truex" when EOF is required.
  let strict = kw.eof()
  let exact = mask.allowed_for_parser(strict, "let ")
  assert_eq(exact[0], true) // "tr" is valid prefix of "true"
  assert_eq(exact[1], true) // "true" completes
  assert_eq(exact[2], false) // "truex" rejected at 'x'
  assert_eq(exact[6], false) // "xyz" pruned immediately
}
