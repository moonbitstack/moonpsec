// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Grammar-driven expected continuations at a source cursor offset for LSP
/// completion and constrained LLM decoding.
#derive(Eq, Debug)
pub(all) struct ExpectedSet {
  offset : Int32
  tokens : Array[String]
  labels : Array[String]
  accepts_eof : Bool
}

///|
pub extend ExpectedSet with Eq::{equal, not_equal}

///|
pub extend ExpectedSet with Debug::{to_repr}

///|
/// Constructs an `ExpectedSet` at `offset`.
pub fn ExpectedSet::new(
  offset : Int32,
  tokens : Array[String],
  labels : Array[String],
  accepts_eof : Bool,
) -> ExpectedSet {
  { offset, tokens, labels, accepts_eof, }
}

///|
/// Returns `true` when no expected tokens, labels, or EOF are permitted.
pub fn ExpectedSet::is_empty(self : ExpectedSet) -> Bool {
  self.tokens.is_empty() && self.labels.is_empty() && !self.accepts_eof
}

///|
/// Predicts the legal expected continuations for `parser` at `offset` in
/// `text` (defaulting to the end of `text`).
pub fn[T] predict_expected(
  parser : Parser[T],
  text : StringView,
  offset~ : Int32 = -1,
  tab~ : Int32 = 8,
) -> ExpectedSet {
  let clamped = if offset < 0 || offset > text.length() {
    text.length()
  } else {
    offset
  }
  let prefix = text.exact_view(start=0, end=clamped)
  let tokens : Array[String] = []
  let labels : Array[String] = []
  let mut accepts_eof = false
  match parse(parser, prefix, tab~) {
    Ok(_) => accepts_eof = true
    Err(refused) =>
      if refused.position.at == clamped {
        for item in refused.want {
          match item {
            Token(ch) => {
              let s = ch.to_string()
              if !tokens.contains(s) {
                tokens.push(s)
              }
            }
            Tokens(s) => if !tokens.contains(s) { tokens.push(s) }
            Label(name) => if !labels.contains(name) { labels.push(name) }
            End => accepts_eof = true
          }
        }
      }
  }
  tokens.sort_by(fn(a, b) { a.lexical_compare(b) })
  labels.sort_by(fn(a, b) { a.lexical_compare(b) })
  { offset: clamped, tokens, labels, accepts_eof, }
}

///|
priv struct TrieNode {
  edges : Array[(Char, Int32)]
  token_ids : Array[Int32]
}

///|
/// Prefix-trie vocabulary index for fast batch LLM CFG constrained-decoding
/// token mask synthesis.
struct TokenMask {
  vocab : Array[String]
  nodes : Array[TrieNode]
}

///|
/// Builds a prefix-trie `TokenMask` over `vocab`.
pub fn TokenMask::from_vocab(vocab : ArrayView[String]) -> TokenMask {
  let nodes : Array[TrieNode] = [{ edges: [], token_ids: [], }]
  let copy : Array[String] = []
  for id in 0..<vocab.length() {
    let tok = vocab[id]
    copy.push(tok)
    let mut cur : Int32 = 0
    for ch in tok {
      let mut found_next : Int32 = -1
      for edge in nodes[cur].edges {
        if edge.0 == ch {
          found_next = edge.1
          break
        }
      }
      if found_next < 0 {
        let nid = nodes.length()
        nodes.push({ edges: [], token_ids: [], })
        nodes[cur].edges.push((ch, nid))
        cur = nid
      } else {
        cur = found_next
      }
    }
    nodes[cur].token_ids.push(id)
  }
  { vocab: copy, nodes, }
}

///|
/// Number of tokens in the indexed vocabulary.
pub fn TokenMask::vocab_size(self : TokenMask) -> Int32 {
  self.vocab.length()
}

///|
fn TokenMask::mark_subtree(
  self : TokenMask,
  node : Int32,
  mask : Array[Bool],
) -> Unit {
  for tid in self.nodes[node].token_ids {
    mask[tid] = true
  }
  for edge in self.nodes[node].edges {
    self.mark_subtree(edge.1, mask)
  }
}

///|
/// Computes a boolean allow-mask over the vocabulary from an `ExpectedSet`:
/// marks every vocabulary token that matches a prefix of an expected token or
/// begins with an expected token (plus empty/EOF tokens when `accepts_eof`).
pub fn TokenMask::allowed_for(
  self : TokenMask,
  expected : ExpectedSet,
) -> Array[Bool] {
  let mask = Array::make(self.vocab.length(), false)
  if expected.accepts_eof {
    for tid in self.nodes[0].token_ids {
      mask[tid] = true
    }
  }
  for exp in expected.tokens {
    if exp.is_empty() {
      continue
    }
    let mut cur : Int32 = 0
    let mut matched_full = true
    for ch in exp {
      if cur != 0 {
        for tid in self.nodes[cur].token_ids {
          mask[tid] = true
        }
      }
      let mut nxt : Int32 = -1
      for edge in self.nodes[cur].edges {
        if edge.0 == ch {
          nxt = edge.1
          break
        }
      }
      if nxt < 0 {
        matched_full = false
        break
      }
      cur = nxt
    }
    if matched_full {
      self.mark_subtree(cur, mask)
    }
  }
  mask
}

///|
/// Returns the sorted indices of vocabulary tokens permitted by `expected`.
pub fn TokenMask::allowed_ids(
  self : TokenMask,
  expected : ExpectedSet,
) -> Array[Int32] {
  let mask = self.allowed_for(expected)
  let ids : Array[Int32] = []
  for i in 0..<mask.length() {
    if mask[i] {
      ids.push(i)
    }
  }
  ids
}

///|
/// Evaluates exact grammar-valid next tokens for `parser` after `prefix` by
/// walking the prefix trie and pruning dead branches as soon as the parser
/// rejects a prefix before its end.
pub fn[T] TokenMask::allowed_for_parser(
  self : TokenMask,
  parser : Parser[T],
  prefix : StringView,
  tab~ : Int32 = 8,
) -> Array[Bool] {
  let mask = Array::make(self.vocab.length(), false)
  let base = prefix.to_owned()
  fn walk(node : Int32, acc : String) -> Unit {
    let candidate = base + acc
    let alive = if acc.is_empty() {
      true
    } else {
      match parser.apply(State::start(candidate[:], complete=false, tab~)) {
        Value(_, after) => after.at >= base.length()
        Starved(_) => true
        Problem(err, _) => err.position.at >= candidate.length()
      }
    }
    if !alive {
      return
    }
    if !acc.is_empty() {
      for tid in self.nodes[node].token_ids {
        mask[tid] = true
      }
    } else if parse(parser, base[:], tab~) is Ok(_) {
      for tid in self.nodes[node].token_ids {
        mask[tid] = true
      }
    }
    for edge in self.nodes[node].edges {
      walk(edge.1, acc + edge.0.to_string())
    }
  }

  walk(0, "")
  mask
}
