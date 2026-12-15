// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// CFG symbol for generalized Earley / RNGLR parsing.
#derive(Eq, Hash, Debug)
pub(all) enum CfgSym {
  Term(String)
  NonTerm(String)
}

///|
pub extend CfgSym with Eq::{equal, not_equal}

///|
pub extend CfgSym with Hash::{hash, hash_combine}

///|
pub extend CfgSym with Debug::{to_repr}

///|
/// CFG production rule (supports empty RHS for epsilon rules).
#derive(Eq, Debug)
pub(all) struct CfgRule {
  id : Int32
  lhs : String
  rhs : Array[CfgSym]
  priority : Int32
}

///|
pub extend CfgRule with Eq::{equal, not_equal}

///|
pub extend CfgRule with Debug::{to_repr}

///|
/// Generalized CFG supporting arbitrary ambiguity, left/right recursion, and epsilon rules.
pub struct CfgGrammar {
  start : String
  rules : Array[CfgRule]
}

///|
pub fn CfgGrammar::new(start : String) -> CfgGrammar {
  { start, rules: [], }
}

///|
pub fn CfgGrammar::add_rule(
  self : CfgGrammar,
  lhs : String,
  rhs : Array[CfgSym],
  priority~ : Int32 = 0,
) -> Unit {
  let id = self.rules.length()
  self.rules.push({ id, lhs, rhs, priority, })
}

///|
/// Packed derivation alternative inside an SPPF node.
#derive(Eq, Debug)
pub(all) struct PackedNode {
  rule_id : Int32
  priority : Int32
  children : Array[SppfRef]
}

///|
pub extend PackedNode with Eq::{equal, not_equal}

///|
pub extend PackedNode with Debug::{to_repr}

///|
/// Handle to a node in a `ParseForest`.
#derive(Eq, Hash, Debug)
pub(all) struct SppfRef {
  id : Int32
}

///|
pub extend SppfRef with Eq::{equal, not_equal}

///|
pub extend SppfRef with Hash::{hash, hash_combine}

///|
pub extend SppfRef with Debug::{to_repr}

///|
/// Shared Packed Parse Forest (SPPF) node.
#derive(Eq, Debug)
pub(all) struct SppfNode {
  label : String
  is_token : Bool
  token_text : String
  start : Int32
  end : Int32
  alternatives : Array[PackedNode]
}

///|
pub extend SppfNode with Eq::{equal, not_equal}

///|
pub extend SppfNode with Debug::{to_repr}

///|
/// Shared Packed Parse Forest returned by generalized Earley/GLR parsing.
pub struct ParseForest {
  nodes : Array[SppfNode]
  root : SppfRef?
}

///|
/// Counts distinct derivations packed under `root` (with cycle guard).
pub fn ParseForest::derivation_count(self : ParseForest) -> Int32 {
  match self.root {
    None => 0
    Some(r) => self.count_node(r, [])
  }
}

///|
fn ParseForest::count_node(
  self : ParseForest,
  ref_ : SppfRef,
  visiting : Array[Int32],
) -> Int32 {
  if visiting.contains(ref_.id) {
    return 1
  }
  let node = self.nodes[ref_.id]
  if node.is_token || node.alternatives.is_empty() {
    return 1
  }
  visiting.push(ref_.id)
  let mut total : Int32 = 0
  for alt in node.alternatives {
    let mut ways : Int32 = 1
    for ch in alt.children {
      ways = ways * self.count_node(ch, visiting)
    }
    total = total + ways
  }
  let _ = visiting.pop()
  if total == 0 {
    1
  } else {
    total
  }
}

///|
/// Disambiguation strategy for extracting a single CST from an ambiguous SPPF.
pub(all) enum Disambiguate {
  PreferFirst
  PreferPriority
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
priv struct EarleyItem {
  rule_id : Int32
  dot : Int32
  origin : Int32
  children : Array[SppfRef]
}

///|
fn earley_key(it : EarleyItem) -> String {
  let chs = it.children.map(fn(r) { r.id.to_string() }).join(",")
  "\{it.rule_id}:\{it.dot}:\{it.origin}:[\{chs}]"
}

///|
/// Parses a token slice `(kind, text)` with an Earley/GLR SPPF recognizer.
pub fn CfgGrammar::parse_forest(
  self : CfgGrammar,
  tokens : ArrayView[(String, String)],
  file~ : @psec.FileId = { id: 0, },
) -> @psec.ParseOutput[ParseForest] {
  let n = tokens.length()
  let chart : Array[Array[EarleyItem]] = []
  let seen : Array[Map[String, Bool]] = []
  for _ in 0..<=n {
    chart.push([])
    seen.push(Map([]))
  }

  let nodes : Array[SppfNode] = []
  let sppf_map : Map[String, Int32] = Map([])

  fn intern_symbol(
    label : String,
    is_token : Bool,
    token_text : String,
    start : Int32,
    end : Int32,
  ) -> SppfRef {
    let key = "\{label}:\{is_token}:\{start}:\{end}:\{token_text}"
    match sppf_map.get(key) {
      Some(id) => { id, }
      None => {
        let id = nodes.length()
        sppf_map[key] = id
        nodes.push({
          label,
          is_token,
          token_text,
          start,
          end,
          alternatives: [],
        })
        { id, }
      }
    }
  }

  fn push_item(col : Int32, it : EarleyItem) -> Unit {
    let k = earley_key(it)
    if !seen[col].contains(k) {
      seen[col][k] = true
      chart[col].push(it)
    }
  }

  for r in self.rules {
    if r.lhs == self.start {
      push_item(0, { rule_id: r.id, dot: 0, origin: 0, children: [], })
    }
  }

  let mut max_pos : Int32 = 0
  for i in 0..<=n {
    let mut idx : Int32 = 0
    while idx < chart[i].length() {
      let it = chart[i][idx]
      idx = idx + 1
      let rule = self.rules[it.rule_id]
      if it.dot < rule.rhs.length() {
        match rule.rhs[it.dot] {
          NonTerm(b) =>
            for r in self.rules {
              if r.lhs == b {
                push_item(i, { rule_id: r.id, dot: 0, origin: i, children: [], })
              }
            }
          Term(t) =>
            if i < n && tokens[i].0 == t {
              let tok_ref = intern_symbol(t, true, tokens[i].1, i, i + 1)
              let next_ch = it.children.copy()
              next_ch.push(tok_ref)
              push_item(i + 1, {
                rule_id: it.rule_id,
                dot: it.dot + 1,
                origin: it.origin,
                children: next_ch,
              })
              if i + 1 > max_pos {
                max_pos = i + 1
              }
            }
        }
      } else {
        // Complete: attach packed alternative to SPPF node `(rule.lhs, origin, i)`.
        let sym_ref = intern_symbol(rule.lhs, false, "", it.origin, i)
        let packed : PackedNode = {
          rule_id: rule.id,
          priority: rule.priority,
          children: it.children,
        }
        if !nodes[sym_ref.id].alternatives.contains(packed) {
          nodes[sym_ref.id].alternatives.push(packed)
        }
        for prev in chart[it.origin] {
          let prule = self.rules[prev.rule_id]
          if prev.dot < prule.rhs.length() {
            match prule.rhs[prev.dot] {
              NonTerm(nt) if nt == rule.lhs => {
                let next_ch = prev.children.copy()
                next_ch.push(sym_ref)
                push_item(i, {
                  rule_id: prev.rule_id,
                  dot: prev.dot + 1,
                  origin: prev.origin,
                  children: next_ch,
                })
              }
              _ => ()
            }
          }
        }
      }
    }
  }

  let root_key = "\{self.start}:false:0:\{n}:"
  match sppf_map.get(root_key) {
    Some(rid) =>
      { value: Some({ nodes, root: Some({ id: rid, }), }), diagnostics: [], }
    None => {
      let span = @psec.Span::new(file, max_pos, max_pos + 1)
      let diag = @psec.Diagnostic::error(
        "GLR parse failed near token offset \{max_pos}",
        code="G0001",
      ).with_label(span, "unexpected token")
      { value: None, diagnostics: [diag], }
    }
  }
}

///|
/// Convenience helper parsing directly to a disambiguated CST.
pub fn CfgGrammar::parse(
  self : CfgGrammar,
  tokens : ArrayView[(String, String)],
  strategy~ : Disambiguate = PreferPriority,
  file~ : @psec.FileId = { id: 0, },
) -> @psec.ParseOutput[@cst.SyntaxNode[String]] {
  let out = self.parse_forest(tokens, file~)
  match out.value {
    Some(forest) =>
      { value: forest.to_cst(strategy~), diagnostics: out.diagnostics, }
    None => { value: None, diagnostics: out.diagnostics, }
  }
}
