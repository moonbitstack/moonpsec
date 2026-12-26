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
/// Byte/code-unit length covered by `self` in O(1).
pub fn[K] GreenElement::text_len(self : GreenElement[K]) -> Int32 {
  match self {
    Node(n) => n.text_len
    Token(t) => t.text.length()
  }
}

///|
/// Constructs an immutable `GreenNode[K]` with precomputed `text_len`.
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
/// Structural hash-consing flyweight cache sharing identical `GreenNode[K]`
/// and `GreenToken[K]` allocations across parses and incremental edits.
struct NodeCache[K] {
  tokens : Map[Int32, Array[GreenToken[K]]]
  nodes : Map[Int32, Array[GreenNode[K]]]
  mut hit_count : Int32
  mut miss_count : Int32
  mut stored_nodes : Int32
  mut stored_tokens : Int32
}

///|
/// Creates an empty structural hash-consing `NodeCache[K]`.
pub fn[K] NodeCache::new() -> NodeCache[K] {
  {
    tokens: Map([]),
    nodes: Map([]),
    hit_count: 0,
    miss_count: 0,
    stored_nodes: 0,
    stored_tokens: 0,
  }
}

///|
fn[K : Hash] hash_token(kind : K, text : String) -> Int32 {
  let h = Hasher()
  Hash::hash_combine(kind, h)
  Hash::hash_combine(text, h)
  h.finalize()
}

///|
fn[K : Hash] hash_element(el : GreenElement[K], h : Hasher) -> Unit {
  match el {
    Token(t) => {
      h.combine_int(1)
      Hash::hash_combine(t.kind, h)
      Hash::hash_combine(t.text, h)
    }
    Node(n) => {
      h.combine_int(2)
      Hash::hash_combine(n.kind, h)
      h.combine_int(n.text_len)
      h.combine_int(n.children.length())
      for ch in n.children {
        match ch {
          Token(t) => {
            Hash::hash_combine(t.kind, h)
            Hash::hash_combine(t.text, h)
          }
          Node(sub) => {
            Hash::hash_combine(sub.kind, h)
            h.combine_int(sub.text_len)
          }
        }
      }
    }
  }
}

///|
fn[K : Hash] hash_node(
  kind : K,
  text_len : Int32,
  children : Array[GreenElement[K]],
) -> Int32 {
  let h = Hasher()
  Hash::hash_combine(kind, h)
  h.combine_int(text_len)
  h.combine_int(children.length())
  for ch in children {
    hash_element(ch, h)
  }
  h.finalize()
}

///|
/// Interns a `GreenToken[K]`, returning a shared pointer on cache hit.
pub fn[K : Eq + Hash] NodeCache::intern_token(
  self : NodeCache[K],
  kind : K,
  text : String,
) -> GreenToken[K] {
  let key = hash_token(kind, text)
  match self.tokens.get(key) {
    Some(bucket) =>
      for tok in bucket {
        if tok.kind == kind && tok.text == text {
          self.hit_count = self.hit_count + 1
          return tok
        }
      }
    None => ()
  }
  self.miss_count = self.miss_count + 1
  self.stored_tokens = self.stored_tokens + 1
  let fresh : GreenToken[K] = { kind, text, }
  match self.tokens.get(key) {
    Some(bucket) => bucket.push(fresh)
    None => self.tokens[key] = [fresh]
  }
  fresh
}

///|
/// Interns a `GreenNode[K]`, returning a shared pointer on cache hit.
pub fn[K : Eq + Hash] NodeCache::intern_node(
  self : NodeCache[K],
  kind : K,
  children : Array[GreenElement[K]],
) -> GreenNode[K] {
  let probe = GreenNode::new(kind, children)
  let key = hash_node(kind, probe.text_len, children)
  match self.nodes.get(key) {
    Some(bucket) =>
      for existing in bucket {
        if existing == probe {
          self.hit_count = self.hit_count + 1
          return existing
        }
      }
    None => ()
  }
  self.miss_count = self.miss_count + 1
  self.stored_nodes = self.stored_nodes + 1
  match self.nodes.get(key) {
    Some(bucket) => bucket.push(probe)
    None => self.nodes[key] = [probe]
  }
  probe
}

///|
/// Number of cache hits served by `self`.
pub fn[K] NodeCache::hits(self : NodeCache[K]) -> Int32 {
  self.hit_count
}

///|
/// Number of cache misses recorded by `self`.
pub fn[K] NodeCache::misses(self : NodeCache[K]) -> Int32 {
  self.miss_count
}

///|
/// Total distinct `GreenNode[K]` + `GreenToken[K]` entries held in `self`.
pub fn[K] NodeCache::size(self : NodeCache[K]) -> Int32 {
  self.stored_nodes + self.stored_tokens
}

///|
/// `@psec.TreeSink[K]` implementation building a lossless `SyntaxNode[K]`.
struct CstSink[K] {
  stack : Array[(K, Array[GreenElement[K]])]
  errors : Array[(String, Int32, Int32)]
  mut root : GreenNode[K]?
  intern_tok : ((K, String) -> GreenToken[K])?
  intern_nd : ((K, Array[GreenElement[K]]) -> GreenNode[K])?
}

///|
/// Creates a `CstSink[K]` without hash-consing.
pub fn[K] CstSink::new() -> CstSink[K] {
  { stack: [], errors: [], root: None, intern_tok: None, intern_nd: None, }
}

///|
/// Creates a `CstSink[K]` that structurally hash-conses every token and node
/// through `cache`.
pub fn[K : Eq + Hash] CstSink::with_cache(cache : NodeCache[K]) -> CstSink[K] {
  {
    stack: [],
    errors: [],
    root: None,
    intern_tok: Some(fn(k, t) { cache.intern_token(k, t) }),
    intern_nd: Some(fn(k, kids) { cache.intern_node(k, kids) }),
  }
}

///|
/// Adapts `self` into the horizontal `@psec.TreeSink[K]` protocol.
pub fn[K] CstSink::as_sink(self : CstSink[K]) -> @psec.TreeSink[K] {
  @psec.TreeSink::new(
    start_node=fn(kind) { self.stack.push((kind, [])) },
    token=fn(kind, text) {
      let tok : GreenToken[K] = match self.intern_tok {
        Some(f) => f(kind, text)
        None => { kind, text, }
      }
      match self.stack.last() {
        Some((_, kids)) => kids.push(GreenElement::Token(tok))
        None => ()
      }
    },
    finish_node=fn() {
      match self.stack.pop() {
        Some((kind, kids)) => {
          let node = match self.intern_nd {
            Some(f) => f(kind, kids)
            None => GreenNode::new(kind, kids)
          }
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
/// Finishes building and returns the root `SyntaxNode[K]`, if any.
pub fn[K] CstSink::finish(self : CstSink[K]) -> SyntaxNode[K]? {
  match self.root {
    Some(g) => Some(SyntaxNode::new_root(g))
    None => None
  }
}
