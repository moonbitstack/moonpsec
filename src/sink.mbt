// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Horizontal syntax-event sink protocol allowing the same grammar to drive
/// lossless CST construction, direct AST building, or zero-allocation
/// validation without duplicating parser logic.
struct TreeSink[K] {
  start_node_fn : (K) -> Unit
  token_fn : (K, String) -> Unit
  finish_node_fn : () -> Unit
  error_fn : (String, Int32, Int32) -> Unit
}

///|
/// Constructs a `TreeSink[K]` from explicit event-handler callbacks.
pub fn[K] TreeSink::new(
  start_node~ : (K) -> Unit,
  token~ : (K, String) -> Unit,
  finish_node~ : () -> Unit,
  error~ : (String, Int32, Int32) -> Unit,
) -> TreeSink[K] {
  {
    start_node_fn: start_node,
    token_fn: token,
    finish_node_fn: finish_node,
    error_fn: error,
  }
}

///|
/// Opens an interior syntax node of `kind`.
pub fn[K] TreeSink::start_node(self : TreeSink[K], kind : K) -> Unit {
  (self.start_node_fn)(kind)
}

///|
/// Emits a leaf token of `kind` carrying exact source `text`.
pub fn[K] TreeSink::token(self : TreeSink[K], kind : K, text : String) -> Unit {
  (self.token_fn)(kind, text)
}

///|
/// Closes the innermost open interior syntax node.
pub fn[K] TreeSink::finish_node(self : TreeSink[K]) -> Unit {
  (self.finish_node_fn)()
}

///|
/// Records a syntax error `message` covering `[start, end)`.
pub fn[K] TreeSink::error(
  self : TreeSink[K],
  message : String,
  start : Int32,
  end : Int32,
) -> Unit {
  (self.error_fn)(message, start, end)
}

///|
/// Zero-tree-allocation validator sink that counts nodes/tokens and records errors.
pub struct ValidateSink[K] {
  mut node_count : Int32
  mut token_count : Int32
  errors : Array[(String, Int32, Int32)]
  priv _phantom : K?
}

///|
/// Creates an empty `ValidateSink[K]`.
pub fn[K] ValidateSink::new() -> ValidateSink[K] {
  { node_count: 0, token_count: 0, errors: [], _phantom: None, }
}

///|
/// Returns `true` when zero syntax errors were reported to `self`.
pub fn[K] ValidateSink::is_valid(self : ValidateSink[K]) -> Bool {
  self.errors.is_empty()
}

///|
/// Adapts `self` into a horizontal `TreeSink[K]`.
pub fn[K] ValidateSink::as_sink(self : ValidateSink[K]) -> TreeSink[K] {
  TreeSink::new(
    start_node=fn(_) { self.node_count = self.node_count + 1 },
    token=fn(_, _) { self.token_count = self.token_count + 1 },
    finish_node=fn() { () },
    error=fn(msg, s, e) { self.errors.push((msg, s, e)) },
  )
}

///|
/// Event-driven bottom-up AST builder sink: `on_token` maps a leaf token,
/// `on_node` folds a node kind and its child outputs into an `Out`.
pub struct AstSink[K, Out] {
  priv frames : Array[(K, Array[Out])]
  priv on_token : (K, String) -> Out
  priv on_node : (K, Array[Out]) -> Out
  priv errors : Array[(String, Int32, Int32)]
  mut root : Out?
}

///|
/// Creates an `AstSink[K, Out]` using `on_token` and `on_node` fold callbacks.
pub fn[K, Out] AstSink::new(
  on_token~ : (K, String) -> Out,
  on_node~ : (K, Array[Out]) -> Out,
) -> AstSink[K, Out] {
  { frames: [], on_token, on_node, errors: [], root: None, }
}

///|
/// Adapts `self` into a horizontal `TreeSink[K]`.
pub fn[K, Out] AstSink::as_sink(self : AstSink[K, Out]) -> TreeSink[K] {
  TreeSink::new(
    start_node=fn(kind) { self.frames.push((kind, [])) },
    token=fn(kind, text) {
      let val = (self.on_token)(kind, text)
      match self.frames.last() {
        Some((_, children)) => children.push(val)
        None => self.root = Some(val)
      }
    },
    finish_node=fn() {
      match self.frames.pop() {
        Some((kind, children)) => {
          let val = (self.on_node)(kind, children)
          match self.frames.last() {
            Some((_, parent_kids)) => parent_kids.push(val)
            None => self.root = Some(val)
          }
        }
        None => ()
      }
    },
    error=fn(msg, s, e) { self.errors.push((msg, s, e)) },
  )
}

///|
/// Returns the folded root AST value produced by `self`, if any.
pub fn[K, Out] AstSink::finish(self : AstSink[K, Out]) -> Out? {
  self.root
}
