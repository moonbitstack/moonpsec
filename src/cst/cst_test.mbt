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
