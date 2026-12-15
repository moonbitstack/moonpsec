// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Regular expression AST compiled to Thompson NFA -> Subset DFA -> Hopcroft
/// minimized DFA with byte equivalence class compression.
#derive(Eq, Debug)
pub(all) enum Regex {
  Empty
  Byte(Int32)
  Range(Int32, Int32)
  Seq(Array[Regex])
  Alt(Array[Regex])
  Star(Regex)
  Plus(Regex)
  Opt(Regex)
}

///|
pub extend Regex with Eq::{equal, not_equal}

///|
pub extend Regex with Debug::{to_repr}

///|
pub fn Regex::lit(s : String) -> Regex {
  let bytes = @utf8.encode(s[:])
  let items : Array[Regex] = []
  for b in bytes {
    items.push(Byte(b.to_int()))
  }
  if items.length() == 1 {
    items[0]
  } else {
    Seq(items)
  }
}

///|
pub fn Regex::char_range(lo : Char, hi : Char) -> Regex {
  Range(lo.to_int(), hi.to_int())
}

///|
pub fn Regex::digits() -> Regex {
  Plus(Range('0'.to_int(), '9'.to_int()))
}

///|
pub fn Regex::ident() -> Regex {
  let start = Alt([
    Range('a'.to_int(), 'z'.to_int()),
    Range('A'.to_int(), 'Z'.to_int()),
    Byte('_'.to_int()),
  ])
  let cont = Alt([start, Range('0'.to_int(), '9'.to_int())])
  Seq([start, Star(cont)])
}

///|
pub fn Regex::whitespace() -> Regex {
  Plus(
    Alt([
      Byte(' '.to_int()),
      Byte('\t'.to_int()),
      Byte('\n'.to_int()),
      Byte('\r'.to_int()),
    ]),
  )
}

///|
/// Lexer rule in a `ModalLexer[K]`.
pub(all) struct LexRule[K] {
  kind : K
  pattern : Regex
  priority : Int32
  skip : Bool
  push_mode : String?
  pop_mode : Bool
}

///|
pub fn[K] LexRule::new(
  kind : K,
  pattern : Regex,
  priority~ : Int32 = 0,
  skip~ : Bool = false,
  push_mode~ : String? = None,
  pop_mode~ : Bool = false,
) -> LexRule[K] {
  { kind, pattern, priority, skip, push_mode, pop_mode, }
}

///|
/// Emitted token carrying its kind, matched lexeme, and source span.
#derive(Eq, Debug)
pub(all) struct Token[K] {
  kind : K
  text : String
  span : @psec.Span
}

///|
pub extend Token with Eq::{equal, not_equal}

///|
pub extend Token with Debug::{to_repr}

///|
priv struct NfaState {
  eps : Array[Int32]
  trans : Array[(Int32, Int32, Int32)] // (lo, hi, target)
  mut accept : Int32 // -1 or rule index
}

///|
priv struct Nfa {
  states : Array[NfaState]
}

///|
fn Nfa::new() -> Nfa {
  { states: [], }
}

///|
fn Nfa::add_state(self : Nfa) -> Int32 {
  let id = self.states.length()
  self.states.push({ eps: [], trans: [], accept: -1, })
  id
}

///|
fn Nfa::compile(self : Nfa, re : Regex) -> (Int32, Int32) {
  match re {
    Empty => {
      let s = self.add_state()
      let e = self.add_state()
      self.states[s].eps.push(e)
      (s, e)
    }
    Byte(b) => {
      let s = self.add_state()
      let e = self.add_state()
      self.states[s].trans.push((b, b, e))
      (s, e)
    }
    Range(lo, hi) => {
      let s = self.add_state()
      let e = self.add_state()
      self.states[s].trans.push((lo, hi, e))
      (s, e)
    }
    Seq(items) => {
      if items.is_empty() {
        return self.compile(Empty)
      }
      let (s0, first_end) = self.compile(items[0])
      let mut prev_end = first_end
      for i in 1..<items.length() {
        let (si, ei) = self.compile(items[i])
        self.states[prev_end].eps.push(si)
        prev_end = ei
      }
      (s0, prev_end)
    }
    Alt(alts) => {
      let s = self.add_state()
      let e = self.add_state()
      for alt in alts {
        let (sa, ea) = self.compile(alt)
        self.states[s].eps.push(sa)
        self.states[ea].eps.push(e)
      }
      (s, e)
    }
    Star(inner) => {
      let s = self.add_state()
      let e = self.add_state()
      let (si, ei) = self.compile(inner)
      self.states[s].eps.push(si)
      self.states[s].eps.push(e)
      self.states[ei].eps.push(si)
      self.states[ei].eps.push(e)
      (s, e)
    }
    Plus(inner) => {
      let s = self.add_state()
      let e = self.add_state()
      let (si, ei) = self.compile(inner)
      self.states[s].eps.push(si)
      self.states[ei].eps.push(si)
      self.states[ei].eps.push(e)
      (s, e)
    }
    Opt(inner) => {
      let s = self.add_state()
      let e = self.add_state()
      let (si, ei) = self.compile(inner)
      self.states[s].eps.push(si)
      self.states[s].eps.push(e)
      self.states[ei].eps.push(e)
      (s, e)
    }
  }
}

///|
/// Hopcroft-minimized DFA with byte equivalence class compression.
pub struct DfaTable {
  num_states : Int32
  num_classes : Int32
  byte_class : Array[Int32] // length 256
  transitions : Array[Int32] // num_states * num_classes (-1 = dead)
  accept_rule : Array[Int32] // num_states (-1 = non-accepting)
  start_state : Int32
  unminimized_states : Int32
}

///|
fn eps_closure(nfa : Nfa, seeds : Array[Int32]) -> Array[Int32] {
  let visited : Array[Bool] = Array::make(nfa.states.length(), false)
  let stack = seeds.copy()
  let out : Array[Int32] = []
  for s in seeds {
    visited[s] = true
    out.push(s)
  }
  while stack.pop() is Some(cur) {
    for nxt in nfa.states[cur].eps {
      if !visited[nxt] {
        visited[nxt] = true
        out.push(nxt)
        stack.push(nxt)
      }
    }
  }
  out.sort()
  out
}

///|
fn set_key(s : Array[Int32]) -> String {
  let out = StringBuilder()
  for i in 0..<s.length() {
    if i > 0 {
      out.write_char(',')
    }
    out.write_string(s[i].to_string())
  }
  out.to_string()
}

///|
/// Compiles `patterns` (`(pattern, priority)`) into a Hopcroft-minimized,
/// byte-class-compressed `DfaTable`.
pub fn compile_dfa(patterns : ArrayView[(Regex, Int32)]) -> DfaTable {
  let nfa = Nfa::new()
  let root = nfa.add_state()
  for idx in 0..<patterns.length() {
    let (re, _) = patterns[idx]
    let (s, e) = nfa.compile(re)
    nfa.states[root].eps.push(s)
    nfa.states[e].accept = idx
  }

  // 1. Compute byte equivalence classes from all transition intervals.
  let boundaries : Array[Bool] = Array::make(257, false)
  boundaries[0] = true
  boundaries[256] = true
  for st in nfa.states {
    for tr in st.trans {
      let lo = if tr.0 < 0 { 0 } else if tr.0 > 255 { 255 } else { tr.0 }
      let hi = if tr.1 < 0 { 0 } else if tr.1 > 255 { 255 } else { tr.1 }
      boundaries[lo] = true
      boundaries[hi + 1] = true
    }
  }
  let byte_class : Array[Int32] = Array::make(256, 0)
  let class_rep : Array[Int32] = []
  let mut cur_class : Int32 = -1
  for b in 0..<256 {
    if boundaries[b] {
      cur_class = cur_class + 1
      class_rep.push(b)
    }
    byte_class[b] = cur_class
  }
  let num_classes = class_rep.length()

  // 2. Subset construction over equivalence classes.
  let start_set = eps_closure(nfa, [root])
  let state_map : Map[String, Int32] = Map([])
  let dfa_sets : Array[Array[Int32]] = []
  let dfa_trans : Array[Array[Int32]] = []
  let dfa_accept : Array[Int32] = []
  let queue : Array[Int32] = []

  fn best_accept(set : Array[Int32]) -> Int32 {
    let mut best : Int32 = -1
    let mut best_prio : Int32 = -2147483648
    for ns in set {
      let r = nfa.states[ns].accept
      if r >= 0 {
        let prio = patterns[r].1
        if best < 0 || prio > best_prio || (prio == best_prio && r < best) {
          best = r
          best_prio = prio
        }
      }
    }
    best
  }

  state_map[set_key(start_set)] = 0
  dfa_sets.push(start_set)
  dfa_trans.push(Array::make(num_classes, -1))
  dfa_accept.push(best_accept(start_set))
  queue.push(0)

  let mut head : Int32 = 0
  while head < queue.length() {
    let sid = queue[head]
    head = head + 1
    let set = dfa_sets[sid]
    for c in 0..<num_classes {
      let b = class_rep[c]
      let next_seeds : Array[Int32] = []
      for ns in set {
        for tr in nfa.states[ns].trans {
          if b >= tr.0 && b <= tr.1 {
            next_seeds.push(tr.2)
          }
        }
      }
      if !next_seeds.is_empty() {
        let closed = eps_closure(nfa, next_seeds)
        let key = set_key(closed)
        let target = match state_map.get(key) {
          Some(existing) => existing
          None => {
            let nid = dfa_sets.length()
            state_map[key] = nid
            dfa_sets.push(closed)
            dfa_trans.push(Array::make(num_classes, -1))
            dfa_accept.push(best_accept(closed))
            queue.push(nid)
            nid
          }
        }
        dfa_trans[sid][c] = target
      }
    }
  }

  let unmin = dfa_sets.length()

  // 3. Hopcroft partition refinement (initial partition by accept_rule).
  let part_of : Array[Int32] = Array::make(unmin, 0)
  let accept_groups : Map[Int32, Int32] = Map([])
  let mut num_parts : Int32 = 0
  for s in 0..<unmin {
    let acc = dfa_accept[s]
    let p = match accept_groups.get(acc) {
      Some(g) => g
      None => {
        let g = num_parts
        accept_groups[acc] = g
        num_parts = num_parts + 1
        g
      }
    }
    part_of[s] = p
  }

  let mut changed = true
  while changed {
    changed = false
    let next_part : Array[Int32] = Array::make(unmin, 0)
    let sig_map : Map[String, Int32] = Map([])
    let mut next_num : Int32 = 0
    for s in 0..<unmin {
      let sig = StringBuilder()
      sig.write_string(part_of[s].to_string())
      for c in 0..<num_classes {
        sig.write_char(':')
        let dst = dfa_trans[s][c]
        let dp = if dst < 0 { -1 } else { part_of[dst] }
        sig.write_string(dp.to_string())
      }
      let k = sig.to_string()
      let pid = match sig_map.get(k) {
        Some(existing) => existing
        None => {
          let np = next_num
          sig_map[k] = np
          next_num = next_num + 1
          np
        }
      }
      next_part[s] = pid
    }
    if next_num != num_parts {
      changed = true
      num_parts = next_num
      for s in 0..<unmin {
        part_of[s] = next_part[s]
      }
    }
  }

  // 4. Build minimized DFA table.
  let min_trans = Array::make(num_parts * num_classes, -1)
  let min_accept = Array::make(num_parts, -1)
  let seen_part = Array::make(num_parts, false)
  for s in 0..<unmin {
    let p = part_of[s]
    if !seen_part[p] {
      seen_part[p] = true
      min_accept[p] = dfa_accept[s]
      for c in 0..<num_classes {
        let dst = dfa_trans[s][c]
        min_trans[p * num_classes + c] = if dst < 0 { -1 } else { part_of[dst] }
      }
    }
  }

  {
    num_states: num_parts,
    num_classes,
    byte_class,
    transitions: min_trans,
    accept_rule: min_accept,
    start_state: part_of[0],
    unminimized_states: unmin,
  }
}

///|
/// Runs one longest-match step on `bytes` starting at `offset`.
/// Returns `(rule_index, end_offset)` or `None`.
pub fn DfaTable::match_longest(
  self : DfaTable,
  bytes : BytesView,
  offset : Int32,
) -> (Int32, Int32)? {
  let mut state = self.start_state
  let mut last_accept : Int32 = self.accept_rule[state]
  let mut last_pos : Int32 = if last_accept >= 0 { offset } else { -1 }
  let mut cur = offset
  let len = bytes.length()
  while cur < len {
    let cls = self.byte_class[bytes[cur].to_int()]
    let next = self.transitions[state * self.num_classes + cls]
    if next < 0 {
      break
    }
    state = next
    cur = cur + 1
    let acc = self.accept_rule[state]
    if acc >= 0 {
      last_accept = acc
      last_pos = cur
    }
  }
  if last_accept >= 0 && last_pos > offset {
    Some((last_accept, last_pos))
  } else {
    None
  }
}

///|
/// Modal DFA lexer supporting mode stacks, `skip` rules, longest-match, and
/// rule priority tie-breaking.
pub struct ModalLexer[K] {
  priv modes : Map[String, (Array[LexRule[K]], DfaTable)]
  priv default_mode : String
}

///|
pub fn[K] ModalLexer::new(default_mode~ : String = "default") -> ModalLexer[K] {
  { modes: Map([]), default_mode, }
}

///|
pub fn[K] ModalLexer::add_mode(
  self : ModalLexer[K],
  mode : String,
  rules : Array[LexRule[K]],
) -> Unit {
  let pats : Array[(Regex, Int32)] = []
  for r in rules {
    pats.push((r.pattern, r.priority))
  }
  let table = compile_dfa(pats[:])
  self.modes[mode] = (rules, table)
}

///|
/// Tokenizes `text` using `file`, returning `ParseOutput[Array[Token[K]]]`
/// with structured diagnostics on unrecognized bytes.
pub fn[K] ModalLexer::tokenize(
  self : ModalLexer[K],
  text : String,
  file~ : @psec.FileId = { id: 0, },
) -> @psec.ParseOutput[Array[Token[K]]] {
  let bytes = @utf8.encode(text[:])
  let tokens : Array[Token[K]] = []
  let diagnostics : Array[@psec.Diagnostic] = []
  let mode_stack : Array[String] = [self.default_mode]
  let mut pos : Int32 = 0
  let len = bytes.length()

  while pos < len {
    let cur_mode = mode_stack[mode_stack.length() - 1]
    match self.modes.get(cur_mode) {
      None => {
        diagnostics.push(
          @psec.Diagnostic::error(
            "unknown lexer mode '\{cur_mode}'",
            code="L0001",
          ),
        )
        break
      }
      Some((rules, table)) =>
        match table.match_longest(bytes[:], pos) {
          Some((rule_idx, end_pos)) => {
            let rule = rules[rule_idx]
            if !rule.skip {
              let lexeme = @utf8.decode_lossy(bytes[pos:end_pos])
              tokens.push({
                kind: rule.kind,
                text: lexeme,
                span: @psec.Span::new(file, pos, end_pos),
              })
            }
            if rule.pop_mode && mode_stack.length() > 1 {
              let _ = mode_stack.pop()
            }
            match rule.push_mode {
              Some(m) => mode_stack.push(m)
              None => ()
            }
            pos = end_pos
          }
          None => {
            let bad = bytes[pos].to_int()
            diagnostics.push(
              @psec.Diagnostic::error(
                "unexpected byte \{bad.to_string()} in mode '\{cur_mode}'",
                code="L0002",
              ).with_label(
                @psec.Span::new(file, pos, pos + 1),
                "unrecognized token",
              ),
            )
            pos = pos + 1
          }
        }
    }
  }
  { value: Some(tokens), diagnostics, }
}

///|
/// Tokenizes `text` and wraps the resulting tokens in `@psec.TokenInput[Token[K]]`.
pub fn[K] ModalLexer::tokenize_input(
  self : ModalLexer[K],
  text : String,
  file~ : @psec.FileId = { id: 0, },
) -> (@psec.TokenInput[Token[K]], Array[@psec.Diagnostic]) {
  let out = self.tokenize(text, file~)
  let toks = out.value.unwrap_or([])
  (@psec.TokenInput::new(toks[:]), out.diagnostics)
}
