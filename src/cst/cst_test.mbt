// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "CstSink builds lossless Red-Green SyntaxNode with round-trip text" {
  let sink = @cst.CstSink::new()
  let ts = sink.as_sink()
  ts.start_node("Root")
  ts.start_node("Assign")
  ts.token("Ident", "x")
  ts.token("Ws", " ")
  ts.token("Eq", "=")
  ts.token("Ws", " ")
  ts.token("Int", "42")
  ts.finish_node()
  ts.finish_node()

  let root = sink.finish().unwrap()
  @test.assert_eq(root.text(), "x = 42")
  @test.assert_eq(root.start(), 0)
  @test.assert_eq(root.end(), 6)
  @test.assert_eq(root.children().length(), 1)
  @test.assert_eq(root.children()[0].kind(), "Assign")
}

///|
test "IncrementalTree reuses unaffected subtrees outside edit span" {
  fn build_pair(src : String) -> @cst.SyntaxNode[String] {
    let sink = @cst.CstSink::new()
    let ts = sink.as_sink()
    ts.start_node("File")
    let mid = src.length() / 2
    ts.start_node("Left")
    ts.token("Text", src.clamped_view(start=0, end=mid).to_owned())
    ts.finish_node()
    ts.start_node("Right")
    ts.token("Text", src.clamped_view(start=mid, end=src.length()).to_owned())
    ts.finish_node()
    ts.finish_node()
    sink.finish().unwrap()
  }

  let inc = @cst.IncrementalTree::new("aaaaabbbbb", build_pair("aaaaabbbbb"))
  let updated = inc.apply_edit(
    { start: 6, end: 10, replacement: "cccc", },
    build_pair,
  )
  @test.assert_eq(updated.text(), "aaaaabcccc")
  @test.assert_eq(inc.reused_subtrees, 1) // Left subtree [0, 5) was untouched
}

///|
test "PS16: NodeCache hash-consing, rowan navigation, and 10,000-line Wagner-Graham pointer reuse" {
  // 1. Structural hash-consing via NodeCache
  let cache : @cst.NodeCache[String] = @cst.NodeCache::new()
  let n1 = cache.intern_node("Ident", [
    @cst.GreenElement::Token(cache.intern_token("Text", "foo")),
  ])
  let n2 = cache.intern_node("Ident", [
    @cst.GreenElement::Token(cache.intern_token("Text", "foo")),
  ])
  @test.assert_eq(physical_equal(n1, n2), true)
  @test.assert_eq(cache.hits() >= 2, true)

  // 2. Full rowan navigation (parent, siblings, ancestors, token_at_offset, covering_element, _[_])
  let sink = @cst.CstSink::with_cache(cache)
  let ts = sink.as_sink()
  ts.start_node("Root")
  ts.start_node("Stmt")
  ts.token("Kw", "let")
  ts.token("Ws", " ")
  ts.token("Ident", "a")
  ts.finish_node()
  ts.start_node("Stmt")
  ts.token("Kw", "let")
  ts.token("Ws", " ")
  ts.token("Ident", "b")
  ts.finish_node()
  ts.finish_node()
  let root = sink.finish().unwrap()
  let first = root[0]
  let second = root[1]
  @test.assert_eq(first.parent().unwrap().kind(), "Root")
  @test.assert_eq(first.ancestors().length(), 2)
  @test.assert_eq(first.siblings().length(), 2)
  @test.assert_eq(first.next_sibling().unwrap().text(), "let b")
  @test.assert_eq(second.prev_sibling().unwrap().text(), "let a")
  @test.assert_eq(root.token_at_offset(4).unwrap().text(), "a")
  @test.assert_eq(root.covering_element(0, 5).text(), "let a")

  // 3. 10,000-line Wagner-Graham incremental single-char edit (>95% physical GreenNode reuse!)
  fn parse_lines(src : StringView) -> Array[@cst.GreenElement[String]] {
    let out : Array[@cst.GreenElement[String]] = []
    let mut start : Int32 = 0
    let len = src.length()
    for i in 0..<len {
      if src.unsafe_get(i) == '\n'.to_int().to_uint16() {
        let line = src.clamped_view(start~, end=i + 1).to_owned()
        out.push(
          @cst.GreenElement::Node(
            @cst.GreenNode::new("Line", [
              @cst.GreenElement::Token({ kind: "Text", text: line, }),
            ]),
          ),
        )
        start = i + 1
      }
    }
    if start < len {
      let line = src.clamped_view(start~, end=len).to_owned()
      out.push(
        @cst.GreenElement::Node(
          @cst.GreenNode::new("Line", [
            @cst.GreenElement::Token({ kind: "Text", text: line, }),
          ]),
        ),
      )
    }
    out
  }

  let sb = StringBuilder()
  for i in 0..<10000 {
    sb.write_string("let x_\{i} = 1;\n")
  }
  let big = sb.to_string()
  let initial_green = @cst.GreenNode::new("File", parse_lines(big[:]))
  let initial_root = @cst.SyntaxNode::new_root(initial_green)
  let inc = @cst.IncrementalTree::new(big, initial_root)

  // Edit 1 char inside line 5000.
  let line5000 = initial_root[5000]
  let edit_pos = line5000.start() + 4
  let dirty_len : Ref[Int32] = Ref(0)
  let updated = inc.apply_edit_span(
    { start: edit_pos, end: edit_pos + 1, replacement: "y", },
    fn(dirty) {
      dirty_len.val = dirty.length()
      parse_lines(dirty)
    },
  )
  @test.assert_eq(inc.reused_subtrees, 9999)
  @test.assert_eq(dirty_len.val < 32, true)
  @test.assert_eq(updated.text(), inc.text)
  // Physical pointer equality on untouched siblings before & after edit!
  @test.assert_eq(physical_equal(initial_root[0].green, updated[0].green), true)
  @test.assert_eq(
    physical_equal(initial_root[9999].green, updated[9999].green),
    true,
  )
  @test.assert_eq(updated[5000].text().contains("let y_5000"), true)
}

///|
test "PS19: CstQuery S-expression matching, predicates, and viewport captures_in_range" {
  let sink = @cst.CstSink::new()
  let ts = sink.as_sink()
  ts.start_node("File")
  for pair in [("alpha", "1"), ("beta", "2"), ("gamma", "3")] {
    ts.start_node("Assign")
    ts.token("Ident", pair.0)
    ts.token("Eq", "=")
    ts.token("Int", pair.1)
    ts.token("Semi", ";")
    ts.finish_node()
  }
  ts.finish_node()
  let root = sink.finish().unwrap()

  let q = @cst.CstQuery::compile(
    "(Assign name: (Ident) @var (#match? @var \"^b\") val: (Int) @num)",
  ).unwrap()
  let ms = q.matches(root)
  @test.assert_eq(ms.length(), 1)
  @test.assert_eq(ms[0].captures[0].name, "var")
  @test.assert_eq(ms[0].captures[0].text, "beta")
  @test.assert_eq(ms[0].captures[1].text, "2")

  // Viewport pruning returns exact same captures in span as full-tree scan.
  let q_all = @cst.CstQuery::compile("[(Ident) (Int)] @tok").unwrap()
  let view = @psec.Span::new({ id: 0, }, 8, 15) // covers "beta=2;"
  let full_in_view = q_all
    .captures(root)
    .filter(fn(c) { c.end > view.start && c.start < view.end })
  let pruned = q_all.captures_in_range(root, view)
  @test.assert_eq(pruned.length(), full_in_view.length())
  for i in 0..<pruned.length() {
    @test.assert_eq(pruned[i].text, full_in_view[i].text)
    @test.assert_eq(pruned[i].start, full_in_view[i].start)
  }
}

///|
test "PS21: Wadler-Lindig pretty printer width compliance and FormatTrivia comment preservation" {
  let items = ["alpha", "beta", "gamma", "delta", "epsilon", "zeta"].map(fn(s) {
    @cst.Doc::text(s)
  })
  let body = @cst.Doc::join(
    items[:],
    @cst.Doc::text(",").concat(@cst.Doc::line()),
  )
  let doc = @cst.Doc::group(
    @cst.Doc::text("call(")
    .concat(
      @cst.Doc::nest(2, @cst.Doc::softline().concat(body)).concat(
        @cst.Doc::softline(),
      ),
    )
    .concat(@cst.Doc::text(")")),
  )

  fn strip_ws(s : String) -> String {
    let out = StringBuilder()
    for ch in s {
      if ch != ' ' && ch != '\n' && ch != '\r' && ch != '\t' {
        out.write_char(ch)
      }
    }
    out.to_string()
  }

  let w120 = @cst.pretty(doc, width=120)
  let w40 = @cst.pretty(doc, width=40)
  let w20 = @cst.pretty(doc, width=20)
  // Token stream invariant across widths
  @test.assert_eq(strip_ws(w120), strip_ws(w40))
  @test.assert_eq(strip_ws(w40), strip_ws(w20))
  // Flat on 120, broken on 20
  @test.assert_eq(w120.contains("\n"), false)
  @test.assert_eq(w20.contains("\n"), true)
  for line in w20.split("\n") {
    @test.assert_eq(line.length() <= 20, true)
  }

  // FormatTrivia preserves leading & trailing comments losslessly
  let sink = @cst.CstSink::new()
  let ts = sink.as_sink()
  ts.start_node("Stmt")
  ts.token("Comment", "// leading note")
  ts.token("Ws", "\n")
  ts.token("Ident", "x")
  ts.token("Ws", " ")
  ts.token("Comment", "// inline note")
  ts.finish_node()
  let stmt = sink.finish().unwrap()
  let trivia = @cst.FormatTrivia::extract(
    stmt,
    is_trivia=fn(k) { k == "Comment" || k == "Ws" },
    is_comment=fn(k) { k == "Comment" },
  )
  let formatted = @cst.pretty(trivia.wrap(@cst.Doc::text("x")), width=80)
  @test.assert_eq(formatted.contains("// leading note"), true)
  @test.assert_eq(formatted.contains("// inline note"), true)
}
