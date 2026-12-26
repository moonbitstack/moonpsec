// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Red-tree leaf token facade pairing a `GreenToken[K]` with its absolute
/// offset and parent `SyntaxNode[K]`.
pub struct SyntaxToken[K] {
  green : GreenToken[K]
  offset : Int32
  priv parent_node : SyntaxNode[K]?
}

///|
/// Token syntax kind.
pub fn[K] SyntaxToken::kind(self : SyntaxToken[K]) -> K {
  self.green.kind
}

///|
/// Start offset of `self` in the source text.
pub fn[K] SyntaxToken::start(self : SyntaxToken[K]) -> Int32 {
  self.offset
}

///|
/// Exclusive end offset of `self` in the source text.
pub fn[K] SyntaxToken::end(self : SyntaxToken[K]) -> Int32 {
  self.offset + self.green.text.length()
}

///|
/// Exact source text of `self`.
pub fn[K] SyntaxToken::text(self : SyntaxToken[K]) -> String {
  self.green.text
}

///|
/// Parent `SyntaxNode[K]` owning `self`.
pub fn[K] SyntaxToken::parent(self : SyntaxToken[K]) -> SyntaxNode[K]? {
  self.parent_node
}

///|
pub impl[K : Eq] Eq for SyntaxToken[K] with fn equal(self, other) {
  self.green == other.green && self.offset == other.offset
}

///|
pub impl[K : Debug] Debug for SyntaxToken[K] with fn to_repr(self) {
  @debug.Repr::record(
    Map([
      ("green", @debug.Repr(self.green)),
      ("offset", @debug.Repr(self.offset)),
    ]),
  )
}

///|
/// Red-tree child element: either an interior `SyntaxNode[K]` or a leaf
/// `SyntaxToken[K]`.
pub(all) enum SyntaxElement[K] {
  Node(SyntaxNode[K])
  Token(SyntaxToken[K])
}

///|
/// Kind of the underlying node or token.
pub fn[K] SyntaxElement::kind(self : SyntaxElement[K]) -> K {
  match self {
    Node(n) => n.kind()
    Token(t) => t.kind()
  }
}

///|
/// Start offset of `self` in the source text.
pub fn[K] SyntaxElement::start(self : SyntaxElement[K]) -> Int32 {
  match self {
    Node(n) => n.start()
    Token(t) => t.start()
  }
}

///|
/// Exclusive end offset of `self` in the source text.
pub fn[K] SyntaxElement::end(self : SyntaxElement[K]) -> Int32 {
  match self {
    Node(n) => n.end()
    Token(t) => t.end()
  }
}

///|
/// Exact lossless source text covered by `self`.
pub fn[K] SyntaxElement::text(self : SyntaxElement[K]) -> String {
  match self {
    Node(n) => n.text()
    Token(t) => t.text()
  }
}

///|
pub impl[K : Eq] Eq for SyntaxElement[K] with fn equal(self, other) {
  match (self, other) {
    (Node(a), Node(b)) => a == b
    (Token(a), Token(b)) => a == b
    _ => false
  }
}

///|
pub impl[K : Debug] Debug for SyntaxElement[K] with fn to_repr(self) {
  match self {
    Node(n) => @debug.Repr::ctor("Node", [(None, @debug.Repr(n))])
    Token(t) => @debug.Repr::ctor("Token", [(None, @debug.Repr(t))])
  }
}

///|
/// Red-tree facade pairing a `GreenNode[K]` with its absolute offset and
/// optional parent link for full `rowan`-style upward/sibling navigation.
pub struct SyntaxNode[K] {
  green : GreenNode[K]
  offset : Int32
  priv parent_node : SyntaxNode[K]?
  priv child_idx : Int32
}

///|
/// Structural equality on `(green, offset)`.
pub fn[K : Eq] SyntaxNode::equal(
  self : SyntaxNode[K],
  other : SyntaxNode[K],
) -> Bool {
  self.green == other.green && self.offset == other.offset
}

///|
/// Structural inequality on `(green, offset)`.
pub fn[K : Eq] SyntaxNode::not_equal(
  self : SyntaxNode[K],
  other : SyntaxNode[K],
) -> Bool {
  !self.equal(other)
}

///|
/// Debug representation of `(green, offset)`.
pub fn[K : Debug] SyntaxNode::to_repr(self : SyntaxNode[K]) -> @debug.Repr {
  @debug.Repr::record(
    Map([
      ("green", @debug.Repr(self.green)),
      ("offset", @debug.Repr(self.offset)),
    ]),
  )
}

///|
pub impl[K : Eq] Eq for SyntaxNode[K] with fn equal(self, other) {
  SyntaxNode::equal(self, other)
}

///|
pub impl[K : Debug] Debug for SyntaxNode[K] with fn to_repr(self) {
  SyntaxNode::to_repr(self)
}

///|
/// Wraps a root `GreenNode[K]` at offset `0`.
pub fn[K] SyntaxNode::new_root(green : GreenNode[K]) -> SyntaxNode[K] {
  { green, offset: 0, parent_node: None, child_idx: -1, }
}

///|
/// Syntax kind of `self`.
pub fn[K] SyntaxNode::kind(self : SyntaxNode[K]) -> K {
  self.green.kind
}

///|
/// Absolute start offset of `self`.
pub fn[K] SyntaxNode::start(self : SyntaxNode[K]) -> Int32 {
  self.offset
}

///|
/// Exclusive end offset of `self`.
pub fn[K] SyntaxNode::end(self : SyntaxNode[K]) -> Int32 {
  self.offset + self.green.text_len
}

///|
/// Lossless source text covered by `self`.
pub fn[K] SyntaxNode::text(self : SyntaxNode[K]) -> String {
  self.green.text()
}

///|
/// Parent `SyntaxNode[K]`, or `None` for the root node.
pub fn[K] SyntaxNode::parent(self : SyntaxNode[K]) -> SyntaxNode[K]? {
  self.parent_node
}

///|
/// Ancestor chain starting with `self` and walking upward to the root.
pub fn[K] SyntaxNode::ancestors(self : SyntaxNode[K]) -> Array[SyntaxNode[K]] {
  let out : Array[SyntaxNode[K]] = [self]
  let mut cur = self.parent_node
  while cur is Some(p) {
    out.push(p)
    cur = p.parent_node
  }
  out
}

///|
/// Returns child `SyntaxNode[K]`s with computed absolute offsets and parent links.
pub fn[K] SyntaxNode::children(self : SyntaxNode[K]) -> Array[SyntaxNode[K]] {
  let out : Array[SyntaxNode[K]] = []
  let mut cur = self.offset
  let mut node_idx : Int32 = 0
  for ch in self.green.children {
    match ch {
      Node(n) => {
        out.push({
          green: n,
          offset: cur,
          parent_node: Some(self),
          child_idx: node_idx,
        })
        node_idx = node_idx + 1
        cur = cur + n.text_len
      }
      Token(t) => cur = cur + t.text.length()
    }
  }
  out
}

///|
/// Indexed access to the `index`-th child node (`node[index]`).
#alias("_[_]")
pub fn[K] SyntaxNode::at(self : SyntaxNode[K], index : Int32) -> SyntaxNode[K] {
  self.children()[index]
}

///|
/// Iterator over direct child `SyntaxNode[K]`s.
pub fn[K] SyntaxNode::iter(self : SyntaxNode[K]) -> Iter[SyntaxNode[K]] {
  self.children().iter()
}

///|
/// All direct child elements (both nodes and tokens) in source order.
pub fn[K] SyntaxNode::elements(self : SyntaxNode[K]) -> Array[SyntaxElement[K]] {
  let out : Array[SyntaxElement[K]] = []
  let mut cur = self.offset
  let mut node_idx : Int32 = 0
  for ch in self.green.children {
    match ch {
      Node(n) => {
        out.push(
          SyntaxElement::Node({
            green: n,
            offset: cur,
            parent_node: Some(self),
            child_idx: node_idx,
          }),
        )
        node_idx = node_idx + 1
        cur = cur + n.text_len
      }
      Token(t) => {
        out.push(
          SyntaxElement::Token({
            green: t,
            offset: cur,
            parent_node: Some(self),
          }),
        )
        cur = cur + t.text.length()
      }
    }
  }
  out
}

///|
/// Sibling child nodes sharing the same parent (or `[self]` for root).
pub fn[K] SyntaxNode::siblings(self : SyntaxNode[K]) -> Array[SyntaxNode[K]] {
  match self.parent_node {
    Some(p) => p.children()
    None => [self]
  }
}

///|
/// Immediately preceding sibling node, if any.
pub fn[K] SyntaxNode::prev_sibling(self : SyntaxNode[K]) -> SyntaxNode[K]? {
  match self.parent_node {
    Some(p) if self.child_idx > 0 => Some(p.children()[self.child_idx - 1])
    _ => None
  }
}

///|
/// Immediately following sibling node, if any.
pub fn[K] SyntaxNode::next_sibling(self : SyntaxNode[K]) -> SyntaxNode[K]? {
  match self.parent_node {
    Some(p) => {
      let sibs = p.children()
      if self.child_idx >= 0 && self.child_idx + 1 < sibs.length() {
        Some(sibs[self.child_idx + 1])
      } else {
        None
      }
    }
    None => None
  }
}

///|
/// Depth-first leaf `SyntaxToken[K]`s covered by `self`.
pub fn[K] SyntaxNode::tokens(self : SyntaxNode[K]) -> Array[SyntaxToken[K]] {
  let out : Array[SyntaxToken[K]] = []
  fn collect(node : SyntaxNode[K]) -> Unit {
    for el in node.elements() {
      match el {
        Token(t) => out.push(t)
        Node(n) => collect(n)
      }
    }
  }

  collect(self)
  out
}

///|
/// Finds the leaf `SyntaxToken[K]` covering `offset` in O(depth) traversal.
pub fn[K] SyntaxNode::token_at_offset(
  self : SyntaxNode[K],
  offset : Int32,
) -> SyntaxToken[K]? {
  if offset < self.start() || offset >= self.end() {
    return None
  }
  for el in self.elements() {
    if offset >= el.start() && offset < el.end() {
      match el {
        Token(t) => return Some(t)
        Node(n) => return n.token_at_offset(offset)
      }
    }
  }
  None
}

///|
/// Finds the deepest `SyntaxElement[K]` whose `[start, end)` fully covers
/// `[span_start, span_end)`.
pub fn[K] SyntaxNode::covering_element(
  self : SyntaxNode[K],
  span_start : Int32,
  span_end : Int32,
) -> SyntaxElement[K] {
  let s = if span_start < self.start() { self.start() } else { span_start }
  let e = if span_end < s { s } else { span_end }
  for el in self.elements() {
    if el.start() <= s && e <= el.end() {
      match el {
        Token(t) => return SyntaxElement::Token(t)
        Node(n) => return n.covering_element(s, e)
      }
    }
  }
  SyntaxElement::Node(self)
}
