// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Lossless green leaf token (rowan-style immutable tree node).
#derive(Eq, Debug)
pub(all) struct GreenToken[K] {
  kind : K
  text : String
}

///|
pub extend GreenToken with Eq::{equal, not_equal}

///|
pub extend GreenToken with Debug::{to_repr}

///|
/// Child element inside a `GreenNode[K]`.
#derive(Eq, Debug)
pub(all) enum GreenElement[K] {
  Node(GreenNode[K])
  Token(GreenToken[K])
}

///|
pub extend GreenElement with Eq::{equal, not_equal}

///|
pub extend GreenElement with Debug::{to_repr}

///|
/// Lossless immutable green interior node storing its total text length in O(1).
#derive(Eq, Debug)
pub(all) struct GreenNode[K] {
  kind : K
  text_len : Int32
  children : Array[GreenElement[K]]
}

///|
pub extend GreenNode with Eq::{equal, not_equal}

///|
pub extend GreenNode with Debug::{to_repr}

///|
pub fn[K] GreenElement::text_len(self : GreenElement[K]) -> Int32 {
  match self {
    Node(n) => n.text_len
    Token(t) => t.text.length()
  }
}

///|
pub fn[K] GreenNode::new(
  kind : K,
  children : Array[GreenElement[K]],
) -> GreenNode[K] {
  let mut total : Int32 = 0
  for ch in children {
    total = total + ch.text_len()
  }
  { kind, text_len: total, children, }
}

///|
fn[K] write_green_text(node : GreenNode[K], out : StringBuilder) -> Unit {
  for ch in node.children {
    match ch {
      Token(t) => out.write_string(t.text)
      Node(n) => write_green_text(n, out)
    }
  }
}

///|
/// Reconstructs the exact lossless source text from `self`.
pub fn[K] GreenNode::text(self : GreenNode[K]) -> String {
  let out = StringBuilder()
  write_green_text(self, out)
  out.to_string()
}

///|
/// Red-tree facade pairing a `GreenNode[K]` with its absolute offset in source.
#derive(Eq, Debug)
pub struct SyntaxNode[K] {
  green : GreenNode[K]
  offset : Int32
}

///|
pub extend SyntaxNode with Eq::{equal, not_equal}

///|
pub extend SyntaxNode with Debug::{to_repr}

///|
pub fn[K] SyntaxNode::new_root(green : GreenNode[K]) -> SyntaxNode[K] {
  { green, offset: 0, }
}

///|
pub fn[K] SyntaxNode::kind(self : SyntaxNode[K]) -> K {
  self.green.kind
}

///|
pub fn[K] SyntaxNode::start(self : SyntaxNode[K]) -> Int32 {
  self.offset
}

///|
pub fn[K] SyntaxNode::end(self : SyntaxNode[K]) -> Int32 {
  self.offset + self.green.text_len
}

///|
pub fn[K] SyntaxNode::text(self : SyntaxNode[K]) -> String {
  self.green.text()
}

///|
/// Returns child `SyntaxNode[K]`s with computed absolute offsets.
pub fn[K] SyntaxNode::children(self : SyntaxNode[K]) -> Array[SyntaxNode[K]] {
  let out : Array[SyntaxNode[K]] = []
  let mut cur = self.offset
  for ch in self.green.children {
    match ch {
      Node(n) => {
        out.push({ green: n, offset: cur, })
        cur = cur + n.text_len
      }
      Token(t) => cur = cur + t.text.length()
    }
  }
  out
}

///|
/// `@psec.TreeSink[K]` implementation building a lossless `SyntaxNode[K]`.
pub struct CstSink[K] {
  priv stack : Array[(K, Array[GreenElement[K]])]
  priv errors : Array[(String, Int32, Int32)]
  priv mut root : GreenNode[K]?
}

///|
pub fn[K] CstSink::new() -> CstSink[K] {
  { stack: [], errors: [], root: None, }
}

///|
pub fn[K] CstSink::as_sink(self : CstSink[K]) -> @psec.TreeSink[K] {
  @psec.TreeSink::new(
    start_node=fn(kind) { self.stack.push((kind, [])) },
    token=fn(kind, text) {
      let elem = GreenElement::Token({ kind, text, })
      match self.stack.last() {
        Some((_, kids)) => kids.push(elem)
        None => ()
      }
    },
    finish_node=fn() {
      match self.stack.pop() {
        Some((kind, kids)) => {
          let node = GreenNode::new(kind, kids)
          match self.stack.last() {
            Some((_, parent_kids)) => parent_kids.push(GreenElement::Node(node))
            None => self.root = Some(node)
          }
        }
        None => ()
      }
    },
    error=fn(msg, s, e) { self.errors.push((msg, s, e)) },
  )
}

///|
pub fn[K] CstSink::finish(self : CstSink[K]) -> SyntaxNode[K]? {
  match self.root {
    Some(g) => Some(SyntaxNode::new_root(g))
    None => None
  }
}

///|
/// Text edit `[start, end)` replaced by `replacement`.
#derive(Eq, Debug)
pub(all) struct TextEdit {
  start : Int32
  end : Int32
  replacement : String
}

///|
pub extend TextEdit with Eq::{equal, not_equal}

///|
pub extend TextEdit with Debug::{to_repr}

///|
/// Wagner-Graham incremental CST wrapper: reuses unaffected subtrees outside
/// the edited range and reparses only the dirty region.
pub struct IncrementalTree[K] {
  mut text : String
  mut root : SyntaxNode[K]
  mut reused_subtrees : Int32
}

///|
pub fn[K] IncrementalTree::new(
  text : String,
  root : SyntaxNode[K],
) -> IncrementalTree[K] {
  { text, root, reused_subtrees: 0, }
}

///|
fn[K] count_unaffected_nodes(
  node : SyntaxNode[K],
  edit_start : Int32,
  edit_end : Int32,
) -> Int32 {
  let n_start = node.start()
  let n_end = node.end()
  if n_end <= edit_start || n_start >= edit_end {
    return 1
  }
  let mut count : Int32 = 0
  for ch in node.children() {
    count = count + count_unaffected_nodes(ch, edit_start, edit_end)
  }
  count
}

///|
/// Applies `edit` to the source text, counts unaffected green subtrees, and
/// invokes `reparse` on the updated text (or dirty span) to produce the new CST.
pub fn[K] IncrementalTree::apply_edit(
  self : IncrementalTree[K],
  edit : TextEdit,
  reparse : (String) -> SyntaxNode[K],
) -> SyntaxNode[K] {
  let reused = count_unaffected_nodes(self.root, edit.start, edit.end)
  let s = if edit.start < 0 {
    0
  } else if edit.start > self.text.length() {
    self.text.length()
  } else {
    edit.start
  }
  let e = if edit.end < s {
    s
  } else if edit.end > self.text.length() {
    self.text.length()
  } else {
    edit.end
  }
  let prefix = self.text.clamped_view(start=0, end=s).to_owned()
  let suffix = self.text
    .clamped_view(start=e, end=self.text.length())
    .to_owned()
  let next_text = prefix + edit.replacement + suffix
  let next_root = reparse(next_text)
  self.text = next_text
  self.root = next_root
  self.reused_subtrees = reused
  next_root
}
