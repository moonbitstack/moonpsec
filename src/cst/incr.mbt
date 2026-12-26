// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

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
/// Wagner-Graham incremental CST wrapper: reuses untouched `GreenNode[K]`
/// pointers outside the edited range and reparses only the dirty region.
pub struct IncrementalTree[K] {
  mut text : String
  mut root : SyntaxNode[K]
  mut reused_subtrees : Int32
}

///|
/// Initializes an `IncrementalTree[K]` from `text` and its parsed `root`.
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
fn clamp_edit(text : String, edit : TextEdit) -> (Int32, Int32, Int32, String) {
  let len = text.length()
  let s = if edit.start < 0 {
    0
  } else if edit.start > len {
    len
  } else {
    edit.start
  }
  let e = if edit.end < s { s } else if edit.end > len { len } else { edit.end }
  let prefix = text.clamped_view(start=0, end=s).to_owned()
  let suffix = text.clamped_view(start=e, end=len).to_owned()
  let next_text = prefix + edit.replacement + suffix
  let delta = edit.replacement.length() - (e - s)
  (s, e, delta, next_text)
}

///|
/// Applies `edit` to the source text, counts unaffected green subtrees, and
/// invokes `reparse` on the updated text to produce the new CST.
pub fn[K] IncrementalTree::apply_edit(
  self : IncrementalTree[K],
  edit : TextEdit,
  reparse : (String) -> SyntaxNode[K],
) -> SyntaxNode[K] {
  let reused = count_unaffected_nodes(self.root, edit.start, edit.end)
  let (_, _, _, next_text) = clamp_edit(self.text, edit)
  let next_root = reparse(next_text)
  self.text = next_text
  self.root = next_root
  self.reused_subtrees = reused
  next_root
}

///|
fn[K] splice_green(
  node : GreenNode[K],
  node_start : Int32,
  edit_start : Int32,
  edit_end : Int32,
  delta : Int32,
  next_text : String,
  reparse_dirty : (StringView) -> Array[GreenElement[K]],
) -> (GreenNode[K], Int32) {
  let kids = node.children
  let n = kids.length()
  if n == 0 {
    let new_end = node_start + node.text_len + delta
    let slice = next_text.clamped_view(start=node_start, end=new_end)
    return (GreenNode::new(node.kind, reparse_dirty(slice)), 0)
  }

  // First check if a single interior child node strictly contains the edit and
  // has multiple children of its own; descend to maximize physical pointer reuse.
  let mut cur = node_start
  for i in 0..<n {
    let ch = kids[i]
    let ch_len = ch.text_len()
    let ch_end = cur + ch_len
    match ch {
      Node(sub) if cur <= edit_start &&
        edit_end <= ch_end &&
        (cur < edit_start || edit_end < ch_end) &&
        sub.children.length() > 1 => {
        let (rebuilt_sub, sub_reused) = splice_green(
          sub, cur, edit_start, edit_end, delta, next_text, reparse_dirty,
        )
        let out : Array[GreenElement[K]] = Array(capacity=n)
        let mut reused = sub_reused
        for j in 0..<n {
          if j == i {
            out.push(GreenElement::Node(rebuilt_sub))
          } else {
            out.push(kids[j])
            if kids[j] is Node(_) {
              reused = reused + 1
            }
          }
        }
        return (GreenNode::new(node.kind, out), reused)
      }
      _ => ()
    }
    cur = ch_end
  }

  // Partition children into untouched prefix, dirty overlap, and untouched suffix.
  let prefix_els : Array[GreenElement[K]] = []
  let suffix_els : Array[GreenElement[K]] = []
  let mut dirty_start : Int32 = -1
  let mut dirty_end : Int32 = -1
  let mut reused : Int32 = 0
  let mut pos = node_start
  let mut in_suffix = false

  for i in 0..<n {
    let ch = kids[i]
    let ch_end = pos + ch.text_len()
    let is_prefix = !in_suffix &&
      dirty_start < 0 &&
      (
        ch_end < edit_start ||
        (ch_end == edit_start && edit_start < edit_end) ||
        (ch_end == edit_start && edit_start == edit_end && i + 1 < n)
      )
    let is_suffix = ch_end > pos &&
      (
        pos > edit_end ||
        (pos == edit_end && (edit_start < edit_end || dirty_start >= 0))
      )
    if is_prefix {
      prefix_els.push(ch)
      if ch is Node(_) {
        reused = reused + 1
      }
    } else if is_suffix {
      in_suffix = true
      suffix_els.push(ch)
      if ch is Node(_) {
        reused = reused + 1
      }
    } else {
      if dirty_start < 0 {
        dirty_start = pos
      }
      dirty_end = ch_end
    }
    pos = ch_end
  }

  if dirty_start < 0 {
    dirty_start = edit_start
    dirty_end = edit_end
  }
  let reparsed_end = dirty_end + delta
  let dirty_slice = next_text.clamped_view(start=dirty_start, end=reparsed_end)
  let reparsed = reparse_dirty(dirty_slice)

  let out : Array[GreenElement[K]] = Array(
    capacity=prefix_els.length() + reparsed.length() + suffix_els.length(),
  )
  for el in prefix_els {
    out.push(el)
  }
  for el in reparsed {
    out.push(el)
  }
  for el in suffix_els {
    out.push(el)
  }
  (GreenNode::new(node.kind, out), reused)
}

///|
/// True Wagner-Graham incremental reparsing: physically reuses every untouched
/// prefix, suffix, and sibling `GreenNode[K]` pointer outside `[edit.start,
/// edit.end)` and invokes `reparse_dirty` ONLY on the minimal dirty span.
pub fn[K] IncrementalTree::apply_edit_span(
  self : IncrementalTree[K],
  edit : TextEdit,
  reparse_dirty : (StringView) -> Array[GreenElement[K]],
) -> SyntaxNode[K] {
  let (s, e, delta, next_text) = clamp_edit(self.text, edit)
  let (next_green, reused) = splice_green(
    self.root.green,
    0,
    s,
    e,
    delta,
    next_text,
    reparse_dirty,
  )
  let next_root = SyntaxNode::new_root(next_green)
  self.text = next_text
  self.root = next_root
  self.reused_subtrees = reused
  next_root
}

///|
/// Applies `edit` while hash-consing every rebuilt node through `cache`.
pub fn[K] IncrementalTree::apply_edit_cached(
  self : IncrementalTree[K],
  edit : TextEdit,
  cache : NodeCache[K],
  reparse : (String, NodeCache[K]) -> SyntaxNode[K],
) -> SyntaxNode[K] {
  let hits_before = cache.hits()
  let (_, _, _, next_text) = clamp_edit(self.text, edit)
  let next_root = reparse(next_text, cache)
  self.text = next_text
  self.root = next_root
  self.reused_subtrees = cache.hits() - hits_before
  next_root
}
