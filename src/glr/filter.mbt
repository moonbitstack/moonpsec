// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Disambiguation strategy for extracting a single CST from an ambiguous SPPF.
pub(all) enum Disambiguate {
  PreferFirst
  PreferPriority
}

///|
/// Open disambiguation and semantic-pruning contract over SPPF alternatives.
/// Returning `Some(idx)` selects `alternatives[idx]`; returning `None` prunes
/// the node as semantically invalid.
pub(open) trait ForestFilter {
  fn select(Self, ParseForest, SppfNode, ArrayView[PackedNode]) -> Int32?
}

///|
/// Built-in `ForestFilter` choosing the alternative with the highest rule
/// `priority` (breaking ties by `prefer_left` child span when `true`).
pub struct PriorityFilter {
  prefer_left : Bool
}

///|
/// Creates a `PriorityFilter`.
pub fn PriorityFilter::new(prefer_left~ : Bool = true) -> PriorityFilter {
  { prefer_left, }
}

///|
pub impl ForestFilter for PriorityFilter with fn select(
  self,
  forest,
  _node,
  alts,
) {
  if alts.is_empty() {
    return None
  }
  let mut best_idx : Int32 = 0
  for i in 1..<alts.length() {
    let cur = alts[i]
    let best = alts[best_idx]
    if cur.priority > best.priority {
      best_idx = i
    } else if cur.priority == best.priority &&
      !cur.children.is_empty() &&
      !best.children.is_empty() {
      let cur_left = forest.nodes[cur.children[0].id]
      let best_left = forest.nodes[best.children[0].id]
      let cur_len = cur_left.end - cur_left.start
      let best_len = best_left.end - best_left.start
      if self.prefer_left && cur_len > best_len {
        best_idx = i
      } else if !self.prefer_left && cur_len < best_len {
        best_idx = i
      }
    }
  }
  Some(best_idx)
}

///|
/// Closure-backed `ForestFilter` for ad-hoc semantic or type-table pruning.
struct FnFilter {
  f : (ParseForest, SppfNode, ArrayView[PackedNode]) -> Int32?
}

///|
/// Wraps `f` as a `ForestFilter`.
pub fn FnFilter::new(
  f : (ParseForest, SppfNode, ArrayView[PackedNode]) -> Int32?,
) -> FnFilter {
  { f, }
}

///|
pub impl ForestFilter for FnFilter with fn select(self, forest, node, alts) {
  (self.f)(forest, node, alts)
}

///|
/// Extracts a single tree into `@psec.TreeSink[String]` using `strategy`
/// (cycle-safe against cyclic SPPF nodes).
pub fn ParseForest::extract_into(
  self : ParseForest,
  sink : @psec.TreeSink[String],
  strategy~ : Disambiguate = PreferPriority,
) -> Unit {
  match self.root {
    None => ()
    Some(r) => self.emit_node(r, sink, strategy, [])
  }
}

///|
fn ParseForest::emit_node(
  self : ParseForest,
  ref_ : SppfRef,
  sink : @psec.TreeSink[String],
  strategy : Disambiguate,
  visiting : Array[Int32],
) -> Unit {
  let node = self.nodes[ref_.id]
  if node.is_token {
    sink.token(node.label, node.token_text)
    return
  }
  if visiting.contains(ref_.id) {
    return
  }
  visiting.push(ref_.id)
  sink.start_node(node.label)
  if !node.alternatives.is_empty() {
    let chosen = match strategy {
      PreferFirst => node.alternatives[0]
      PreferPriority => {
        let mut best = node.alternatives[0]
        for i in 1..<node.alternatives.length() {
          if node.alternatives[i].priority > best.priority {
            best = node.alternatives[i]
          }
        }
        best
      }
    }
    for ch in chosen.children {
      self.emit_node(ch, sink, strategy, visiting)
    }
  }
  sink.finish_node()
  let _ = visiting.pop()
}

///|
/// Extracts a single `@cst.SyntaxNode[String]` from the forest.
pub fn ParseForest::to_cst(
  self : ParseForest,
  strategy~ : Disambiguate = PreferPriority,
) -> @cst.SyntaxNode[String]? {
  let sink = @cst.CstSink::new()
  self.extract_into(sink.as_sink(), strategy~)
  sink.finish()
}

///|
/// Returns a pruned `ParseForest` keeping only the alternative selected by
/// `filter` at each ambiguous node.
pub fn ParseForest::prune(
  self : ParseForest,
  filter : &ForestFilter,
) -> ParseForest {
  let out : Array[SppfNode] = Array(capacity=self.nodes.length())
  for node in self.nodes {
    if node.is_token || node.alternatives.is_empty() {
      out.push(node)
    } else {
      match filter.select(self, node, node.alternatives[:]) {
        Some(idx) if idx >= 0 && idx < node.alternatives.length() =>
          out.push({ ..node, alternatives: [node.alternatives[idx]], })
        _ => out.push({ ..node, alternatives: [], })
      }
    }
  }
  { nodes: out, root: self.root, }
}

///|
/// Extracts a disambiguated tree into `sink` using a custom `&ForestFilter`.
/// Returns `false` if `filter` pruned away the root or a required node.
pub fn ParseForest::extract_with(
  self : ParseForest,
  sink : @psec.TreeSink[String],
  filter : &ForestFilter,
) -> Bool {
  match self.root {
    None => false
    Some(r) => self.emit_filtered(r, sink, filter, [])
  }
}

///|
fn ParseForest::emit_filtered(
  self : ParseForest,
  ref_ : SppfRef,
  sink : @psec.TreeSink[String],
  filter : &ForestFilter,
  visiting : Array[Int32],
) -> Bool {
  let node = self.nodes[ref_.id]
  if node.is_token {
    sink.token(node.label, node.token_text)
    return true
  }
  if visiting.contains(ref_.id) {
    return true
  }
  visiting.push(ref_.id)
  let ok = if node.alternatives.is_empty() {
    sink.start_node(node.label)
    sink.finish_node()
    true
  } else {
    match filter.select(self, node, node.alternatives[:]) {
      Some(idx) if idx >= 0 && idx < node.alternatives.length() => {
        sink.start_node(node.label)
        let mut all_ok = true
        for ch in node.alternatives[idx].children {
          if !self.emit_filtered(ch, sink, filter, visiting) {
            all_ok = false
            break
          }
        }
        sink.finish_node()
        all_ok
      }
      _ => false
    }
  }
  let _ = visiting.pop()
  ok
}

///|
/// Extracts a disambiguated `@cst.SyntaxNode[String]` using `filter`.
pub fn ParseForest::to_cst_with(
  self : ParseForest,
  filter : &ForestFilter,
) -> @cst.SyntaxNode[String]? {
  let sink = @cst.CstSink::new()
  if self.extract_with(sink.as_sink(), filter) {
    sink.finish()
  } else {
    None
  }
}

///|
/// Cycle-safe bounded enumeration of distinct CST derivations packed in `self`.
pub fn ParseForest::derivations(
  self : ParseForest,
  max_count~ : Int32 = 64,
) -> Array[@cst.SyntaxNode[String]] {
  if max_count <= 0 {
    return []
  }
  match self.root {
    None => []
    Some(r) => {
      let greens = self.enum_green(r, [], max_count)
      let out : Array[@cst.SyntaxNode[String]] = []
      for g in greens {
        match g {
          Node(n) => out.push(@cst.SyntaxNode::new_root(n))
          Token(_) => ()
        }
      }
      out
    }
  }
}

///|
fn ParseForest::enum_green(
  self : ParseForest,
  ref_ : SppfRef,
  visiting : Array[Int32],
  limit : Int32,
) -> Array[@cst.GreenElement[String]] {
  let node = self.nodes[ref_.id]
  if node.is_token {
    return [
      @cst.GreenElement::Token({ kind: node.label, text: node.token_text, }),
    ]
  }
  if visiting.contains(ref_.id) {
    return [@cst.GreenElement::Node(@cst.GreenNode::new(node.label, []))]
  }
  visiting.push(ref_.id)
  let out : Array[@cst.GreenElement[String]] = []
  if node.alternatives.is_empty() {
    out.push(@cst.GreenElement::Node(@cst.GreenNode::new(node.label, [])))
  } else {
    for alt in node.alternatives {
      if out.length() >= limit {
        break
      }
      let mut combos : Array[Array[@cst.GreenElement[String]]] = [[]]
      for ch in alt.children {
        let ch_opts = self.enum_green(ch, visiting, limit)
        let next_combos : Array[Array[@cst.GreenElement[String]]] = []
        for prefix in combos {
          for opt in ch_opts {
            if next_combos.length() >= limit {
              break
            }
            let c = prefix.copy()
            c.push(opt)
            next_combos.push(c)
          }
          if next_combos.length() >= limit {
            break
          }
        }
        combos = next_combos
      }
      for kids in combos {
        if out.length() >= limit {
          break
        }
        out.push(@cst.GreenElement::Node(@cst.GreenNode::new(node.label, kids)))
      }
    }
  }
  let _ = visiting.pop()
  out
}
