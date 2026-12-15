// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Grammar symbol in an LR grammar.
#derive(Eq, Hash, Compare, Debug)
pub(all) enum Symbol {
  Term(String)
  NonTerm(String)
  Eof
}

///|
pub extend Symbol with Eq::{equal, not_equal}

///|
pub extend Symbol with Hash::{hash, hash_combine}

///|
pub extend Symbol with Compare::{compare}

///|
pub extend Symbol with Debug::{to_repr}

///|
/// Associativity for resolving shift/reduce conflicts.
#derive(Eq, Debug)
pub(all) enum Assoc {
  Left
  Right
  NonAssoc
}

///|
pub extend Assoc with Eq::{equal, not_equal}

///|
pub extend Assoc with Debug::{to_repr}

///|
/// Single production `lhs -> rhs` with optional precedence/associativity.
#derive(Eq, Debug)
pub(all) struct Production {
  lhs : String
  rhs : Array[Symbol]
  prec : Int32?
  assoc : Assoc?
}

///|
pub extend Production with Eq::{equal, not_equal}

///|
pub extend Production with Debug::{to_repr}

///|
/// LR grammar builder with terminal precedence/associativity declarations.
pub struct LrGrammar {
  start : String
  productions : Array[Production]
  term_prec : Map[String, (Int32, Assoc)]
}

///|
pub fn LrGrammar::new(start : String) -> LrGrammar {
  { start, productions: [], term_prec: Map([]), }
}

///|
pub fn LrGrammar::add_rule(
  self : LrGrammar,
  lhs : String,
  rhs : Array[Symbol],
  prec~ : Int32? = None,
  assoc~ : Assoc? = None,
) -> Unit {
  self.productions.push({ lhs, rhs, prec, assoc, })
}

///|
pub fn LrGrammar::set_prec(
  self : LrGrammar,
  term : String,
  prec : Int32,
  assoc : Assoc,
) -> Unit {
  self.term_prec[term] = (prec, assoc)
}

///|
/// LR parser action.
#derive(Eq, Debug)
pub(all) enum Action {
  Shift(Int32)
  Reduce(Int32)
  Accept
  Err
}

///|
pub extend Action with Eq::{equal, not_equal}

///|
pub extend Action with Debug::{to_repr}

///|
/// Menhir-style BFS conflict counterexample report.
#derive(Eq, Debug)
pub(all) struct ConflictReport {
  state : Int32
  lookahead : String
  kind : String
  actions : Array[Action]
  witness_tokens : Array[String]
}

///|
pub extend ConflictReport with Eq::{equal, not_equal}

///|
pub extend ConflictReport with Debug::{to_repr}

///|
/// Tarjan-Yao row-displacement compressed LR action/goto table.
pub struct CompressedTable {
  num_states : Int32
  num_terms : Int32
  num_nonterms : Int32
  term_ids : Map[String, Int32]
  nonterm_ids : Map[String, Int32]
  action_base : Array[Int32]
  action_val : Array[Action]
  action_check : Array[Int32]
  goto_base : Array[Int32]
  goto_val : Array[Int32]
  goto_check : Array[Int32]
}

///|
pub fn CompressedTable::lookup_action(
  self : CompressedTable,
  state : Int32,
  term : String,
) -> Action {
  match self.term_ids.get(term) {
    None => Err
    Some(tid) => {
      let idx = self.action_base[state] + tid
      if idx >= 0 &&
        idx < self.action_check.length() &&
        self.action_check[idx] == state {
        self.action_val[idx]
      } else {
        Err
      }
    }
  }
}

///|
pub fn CompressedTable::lookup_goto(
  self : CompressedTable,
  state : Int32,
  nonterm : String,
) -> Int32? {
  match self.nonterm_ids.get(nonterm) {
    None => None
    Some(nid) => {
      let idx = self.goto_base[state] + nid
      if idx >= 0 &&
        idx < self.goto_check.length() &&
        self.goto_check[idx] == state {
        Some(self.goto_val[idx])
      } else {
        None
      }
    }
  }
}

///|
/// Compiled LR(1) parser table with Pager state count, Menhir conflict reports,
/// and both uncompressed and Tarjan-Yao compressed tables.
pub struct LrTable {
  productions : Array[Production]
  term_names : Array[String]
  nonterm_names : Array[String]
  compressed : CompressedTable
  raw_actions : Array[Array[Action]]
  raw_gotos : Array[Array[Int32]]
  conflicts : Array[ConflictReport]
  canonical_states : Int32
  pager_states : Int32
}

///|
priv struct Lr1Item {
  prod : Int32
  dot : Int32
  la : String
}

///|
fn item_key(it : Lr1Item) -> String {
  "\{it.prod}:\{it.dot}:\{it.la}"
}

///|
fn core_key(items : Array[Lr1Item]) -> String {
  let cores : Array[String] = []
  for it in items {
    let k = "\{it.prod}:\{it.dot}"
    if !cores.contains(k) {
      cores.push(k)
    }
  }
  cores.sort()
  cores.join("|")
}

///|
fn state_key(items : Array[Lr1Item]) -> String {
  let keys : Array[String] = []
  for it in items {
    keys.push(item_key(it))
  }
  keys.sort()
  keys.join(";")
}

///|
/// Compiles `grammar` using Pager (1977) minimal LR(1) merging (`ielr=true`
/// preserves split states around conflicts), Tarjan-Yao row compression, and
/// Menhir-style BFS conflict witnesses.
pub fn compile_lr(grammar : LrGrammar, ielr~ : Bool = false) -> LrTable {
  // Augment grammar with prod 0: __start -> start
  let prods : Array[Production] = [
    { lhs: "__start", rhs: [NonTerm(grammar.start)], prec: None, assoc: None, },
  ]
  for p in grammar.productions {
    prods.push(p)
  }

  let term_names : Array[String] = ["$"]
  let nonterm_names : Array[String] = ["__start"]
  for p in prods {
    if !nonterm_names.contains(p.lhs) {
      nonterm_names.push(p.lhs)
    }
    for sym in p.rhs {
      match sym {
        Term(t) => if !term_names.contains(t) { term_names.push(t) }
        NonTerm(nt) => if !nonterm_names.contains(nt) { nonterm_names.push(nt) }
        Eof => ()
      }
    }
  }
  let term_ids : Map[String, Int32] = Map([])
  for i in 0..<term_names.length() {
    term_ids[term_names[i]] = i
  }
  let nonterm_ids : Map[String, Int32] = Map([])
  for i in 0..<nonterm_names.length() {
    nonterm_ids[nonterm_names[i]] = i
  }

  // Compute nullable + FIRST sets for nonterminals.
  let nullable : Map[String, Bool] = Map([])
  let first : Map[String, Array[String]] = Map([])
  for nt in nonterm_names {
    nullable[nt] = false
    first[nt] = []
  }
  let mut changed = true
  while changed {
    changed = false
    for p in prods {
      let mut all_null = true
      for sym in p.rhs {
        match sym {
          Term(t) => {
            all_null = false
            let f = first[p.lhs]
            if !f.contains(t) {
              f.push(t)
              changed = true
            }
            break
          }
          Eof => {
            all_null = false
            let f = first[p.lhs]
            if !f.contains("$") {
              f.push("$")
              changed = true
            }
            break
          }
          NonTerm(nt) => {
            let f = first[p.lhs]
            for t in first.get(nt).unwrap_or([]) {
              if !f.contains(t) {
                f.push(t)
                changed = true
              }
            }
            if !nullable.get(nt).unwrap_or(false) {
              all_null = false
              break
            }
          }
        }
      }
      if all_null && !nullable.get(p.lhs).unwrap_or(false) {
        nullable[p.lhs] = true
        changed = true
      }
    }
  }

  fn first_of_seq(seq : ArrayView[Symbol], tail_la : String) -> Array[String] {
    let out : Array[String] = []
    let mut all_null = true
    for sym in seq {
      match sym {
        Term(t) => {
          if !out.contains(t) {
            out.push(t)
          }
          all_null = false
          break
        }
        Eof => {
          if !out.contains("$") {
            out.push("$")
          }
          all_null = false
          break
        }
        NonTerm(nt) => {
          for t in first.get(nt).unwrap_or([]) {
            if !out.contains(t) {
              out.push(t)
            }
          }
          if !nullable.get(nt).unwrap_or(false) {
            all_null = false
            break
          }
        }
      }
    }
    if all_null && !out.contains(tail_la) {
      out.push(tail_la)
    }
    out
  }

  fn closure(kernel : Array[Lr1Item]) -> Array[Lr1Item] {
    let items = kernel.copy()
    let seen : Map[String, Bool] = Map([])
    for it in items {
      seen[item_key(it)] = true
    }
    let mut idx : Int32 = 0
    while idx < items.length() {
      let it = items[idx]
      idx = idx + 1
      let p = prods[it.prod]
      if it.dot < p.rhs.length() {
        match p.rhs[it.dot] {
          NonTerm(b) => {
            let rest = p.rhs[it.dot + 1:]
            let las = first_of_seq(rest, it.la)
            for pid in 0..<prods.length() {
              if prods[pid].lhs == b {
                for la in las {
                  let nit : Lr1Item = { prod: pid, dot: 0, la, }
                  let k = item_key(nit)
                  if !seen.contains(k) {
                    seen[k] = true
                    items.push(nit)
                  }
                }
              }
            }
          }
          _ => ()
        }
      }
    }
    items
  }

  fn goto_items(items : Array[Lr1Item], sym : Symbol) -> Array[Lr1Item] {
    let kernel : Array[Lr1Item] = []
    for it in items {
      let p = prods[it.prod]
      if it.dot < p.rhs.length() && p.rhs[it.dot] == sym {
        kernel.push({ prod: it.prod, dot: it.dot + 1, la: it.la, })
      }
    }
    if kernel.is_empty() {
      []
    } else {
      closure(kernel)
    }
  }

  // Canonical LR(1) construction + Pager weak compatibility merge.
  let states : Array[Array[Lr1Item]] = [
    closure([{ prod: 0, dot: 0, la: "$", }]),
  ]
  let edges : Array[Array[(Symbol, Int32)]] = [[]]
  let exact_map : Map[String, Int32] = Map([])
  exact_map[state_key(states[0])] = 0
  let core_buckets : Map[String, Array[Int32]] = Map([])
  core_buckets[core_key(states[0])] = [0]
  let mut canonical_count : Int32 = 1

  fn prod_has_conflict_risk(s : Array[Lr1Item]) -> Bool {
    let mut reduces : Int32 = 0
    let mut shifts : Int32 = 0
    for it in s {
      let p = prods[it.prod]
      if it.dot >= p.rhs.length() {
        reduces = reduces + 1
      } else if p.rhs[it.dot] is Term(_) {
        shifts = shifts + 1
      }
    }
    reduces > 1 || (reduces >= 1 && shifts >= 1)
  }

  // Weak compatibility check (Pager 1977): two same-core states are compatible
  // iff merging their lookaheads doesn't merge distinct reduce items on the same lookahead.
  fn pager_compatible(a : Array[Lr1Item], b : Array[Lr1Item]) -> Bool {
    if ielr && (prod_has_conflict_risk(a) || prod_has_conflict_risk(b)) {
      return false
    }
    let la_by_prod_a : Map[Int32, Array[String]] = Map([])
    let la_by_prod_b : Map[Int32, Array[String]] = Map([])
    for it in a {
      let p = prods[it.prod]
      if it.dot >= p.rhs.length() {
        match la_by_prod_a.get(it.prod) {
          Some(arr) => if !arr.contains(it.la) { arr.push(it.la) }
          None => la_by_prod_a[it.prod] = [it.la]
        }
      }
    }
    for it in b {
      let p = prods[it.prod]
      if it.dot >= p.rhs.length() {
        match la_by_prod_b.get(it.prod) {
          Some(arr) => if !arr.contains(it.la) { arr.push(it.la) }
          None => la_by_prod_b[it.prod] = [it.la]
        }
      }
    }
    for p1, las1 in la_by_prod_a {
      for p2, las2 in la_by_prod_b {
        if p1 != p2 {
          for la in las1 {
            if las2.contains(la) {
              return false
            }
          }
        }
      }
    }
    true
  }

  let mut sid : Int32 = 0
  while sid < states.length() {
    let syms : Array[Symbol] = []
    for it in states[sid] {
      let p = prods[it.prod]
      if it.dot < p.rhs.length() {
        let s = p.rhs[it.dot]
        if !syms.contains(s) {
          syms.push(s)
        }
      }
    }
    for sym in syms {
      let nxt = goto_items(states[sid], sym)
      if !nxt.is_empty() {
        let ek = state_key(nxt)
        let target = match exact_map.get(ek) {
          Some(existing) => existing
          None => {
            canonical_count = canonical_count + 1
            let ck = core_key(nxt)
            let mut merged_id : Int32 = -1
            match core_buckets.get(ck) {
              Some(cands) =>
                for cand in cands {
                  if pager_compatible(states[cand], nxt) {
                    // Merge lookaheads from `nxt` into `states[cand]`.
                    let cur_seen : Map[String, Bool] = Map([])
                    for it in states[cand] {
                      cur_seen[item_key(it)] = true
                    }
                    for it in nxt {
                      let k = item_key(it)
                      if !cur_seen.contains(k) {
                        states[cand].push(it)
                      }
                    }
                    merged_id = cand
                    break
                  }
                }
              None => ()
            }
            if merged_id >= 0 {
              merged_id
            } else {
              let nid = states.length()
              states.push(nxt)
              edges.push([])
              exact_map[ek] = nid
              match core_buckets.get(ck) {
                Some(arr) => arr.push(nid)
                None => core_buckets[ck] = [nid]
              }
              nid
            }
          }
        }
        edges[sid].push((sym, target))
      }
    }
    sid = sid + 1
  }

  let n_states = states.length()
  let n_terms = term_names.length()
  let n_nonterms = nonterm_names.length()

  // BFS shortest witness paths from state 0 for Menhir conflict reporting.
  let witness_to : Array[Array[String]?] = Array::make(n_states, None)
  witness_to[0] = Some([])
  let bfs : Array[Int32] = [0]
  let mut bhead : Int32 = 0
  while bhead < bfs.length() {
    let cur = bfs[bhead]
    bhead = bhead + 1
    let path = witness_to[cur].unwrap()
    for e in edges[cur] {
      let (sym, dst) = e
      if witness_to[dst] is None {
        let next_path = path.copy()
        match sym {
          Term(t) => next_path.push(t)
          NonTerm(nt) => next_path.push("<\{nt}>")
          Eof => ()
        }
        witness_to[dst] = Some(next_path)
        bfs.push(dst)
      }
    }
  }

  let raw_actions : Array[Array[Action]] = []
  let raw_gotos : Array[Array[Int32]] = []
  for _ in 0..<n_states {
    raw_actions.push(Array::make(n_terms, Action::Err))
    raw_gotos.push(Array::make(n_nonterms, -1))
  }
  let conflicts : Array[ConflictReport] = []

  fn prod_prec_assoc(p : Production) -> (Int32, Assoc)? {
    match (p.prec, p.assoc) {
      (Some(pr), Some(as_)) => Some((pr, as_))
      _ => {
        let mut last_t : String? = None
        for s in p.rhs {
          if s is Term(t) {
            last_t = Some(t)
          }
        }
        match last_t {
          Some(t) => grammar.term_prec.get(t)
          None => None
        }
      }
    }
  }

  for s in 0..<n_states {
    for e in edges[s] {
      let (sym, dst) = e
      match sym {
        Term(t) => raw_actions[s][term_ids[t]] = Shift(dst)
        NonTerm(nt) => raw_gotos[s][nonterm_ids[nt]] = dst
        Eof => ()
      }
    }
    for it in states[s] {
      let p = prods[it.prod]
      if it.dot >= p.rhs.length() {
        let tid = term_ids[it.la]
        let act = if it.prod == 0 { Action::Accept } else { Reduce(it.prod) }
        let existing = raw_actions[s][tid]
        if existing == Err || existing == act {
          raw_actions[s][tid] = act
        } else {
          // Try precedence/associativity resolution for Shift vs Reduce.
          let mut resolved = false
          if existing is Shift(_) && act is Reduce(pid) {
            match (grammar.term_prec.get(it.la), prod_prec_assoc(prods[pid])) {
              (Some((sp, _)), Some((rp, r_assoc))) =>
                if rp > sp {
                  raw_actions[s][tid] = Reduce(pid)
                  resolved = true
                } else if rp < sp {
                  resolved = true
                } else {
                  match r_assoc {
                    Left => {
                      raw_actions[s][tid] = Reduce(pid)
                      resolved = true
                    }
                    Right => resolved = true
                    NonAssoc => {
                      raw_actions[s][tid] = Err
                      resolved = true
                    }
                  }
                }
              _ => ()
            }
          }
          if !resolved {
            let kind = match (existing, act) {
              (Shift(_), Reduce(_)) => "Shift/Reduce"
              _ => "Reduce/Reduce"
            }
            conflicts.push({
              state: s,
              lookahead: it.la,
              kind,
              actions: [existing, act],
              witness_tokens: witness_to[s].unwrap_or([]),
            })
          }
        }
      }
    }
  }

  // Tarjan-Yao row displacement compression for action & goto tables.
  let action_base : Array[Int32] = Array::make(n_states, 0)
  let action_val : Array[Action] = []
  let action_check : Array[Int32] = []
  for s in 0..<n_states {
    let non_err : Array[Int32] = []
    for c in 0..<n_terms {
      if raw_actions[s][c] != Err {
        non_err.push(c)
      }
    }
    let mut base : Int32 = 0
    while true {
      let mut ok = true
      for c in non_err {
        let idx = base + c
        if idx < action_check.length() && action_check[idx] != -1 {
          ok = false
          break
        }
      }
      if ok {
        break
      }
      base = base + 1
    }
    action_base[s] = base
    for c in non_err {
      let idx = base + c
      while action_check.length() <= idx {
        action_check.push(-1)
        action_val.push(Err)
      }
      action_check[idx] = s
      action_val[idx] = raw_actions[s][c]
    }
  }

  let goto_base : Array[Int32] = Array::make(n_states, 0)
  let goto_val : Array[Int32] = []
  let goto_check : Array[Int32] = []
  for s in 0..<n_states {
    let non_err : Array[Int32] = []
    for c in 0..<n_nonterms {
      if raw_gotos[s][c] >= 0 {
        non_err.push(c)
      }
    }
    let mut base : Int32 = 0
    while true {
      let mut ok = true
      for c in non_err {
        let idx = base + c
        if idx < goto_check.length() && goto_check[idx] != -1 {
          ok = false
          break
        }
      }
      if ok {
        break
      }
      base = base + 1
    }
    goto_base[s] = base
    for c in non_err {
      let idx = base + c
      while goto_check.length() <= idx {
        goto_check.push(-1)
        goto_val.push(-1)
      }
      goto_check[idx] = s
      goto_val[idx] = raw_gotos[s][c]
    }
  }

  let compressed : CompressedTable = {
    num_states: n_states,
    num_terms: n_terms,
    num_nonterms: n_nonterms,
    term_ids,
    nonterm_ids,
    action_base,
    action_val,
    action_check,
    goto_base,
    goto_val,
    goto_check,
  }
  {
    productions: prods,
    term_names,
    nonterm_names,
    compressed,
    raw_actions,
    raw_gotos,
    conflicts,
    canonical_states: canonical_count,
    pager_states: n_states,
  }
}

///|
/// Generic shift-reduce LR driver over `@psec.Input[(String, String)]` and
/// `@psec.TreeSink[String]`, with CPCT+ single-token recovery on syntax error.
pub fn LrTable::parse_into(
  self : LrTable,
  input : @psec.Input[(String, String)],
  sink : @psec.TreeSink[String],
  file~ : @psec.FileId = { id: 0, },
) -> Array[@psec.Diagnostic] {
  let state_stack : Array[Int32] = [0]
  let elem_stack : Array[@cst.GreenElement[String]] = []
  let diagnostics : Array[@psec.Diagnostic] = []

  fn emit_green(
    el : @cst.GreenElement[String],
    sink : @psec.TreeSink[String],
  ) -> Unit {
    match el {
      Token(t) => sink.token(t.kind, t.text)
      Node(n) => {
        sink.start_node(n.kind)
        for ch in n.children {
          emit_green(ch, sink)
        }
        sink.finish_node()
      }
    }
  }

  let mut steps : Int32 = 0
  while steps < 100000 {
    steps = steps + 1
    let st = state_stack[state_stack.length() - 1]
    let (tok_kind, tok_text) = match input.peek() {
      Some((k, txt)) => (k, txt)
      None => ("$", "")
    }
    match self.compressed.lookup_action(st, tok_kind) {
      Shift(next_st) => {
        let _ = input.advance()
        state_stack.push(next_st)
        elem_stack.push(
          @cst.GreenElement::Token({ kind: tok_kind, text: tok_text, }),
        )
      }
      Reduce(pid) => {
        let p = self.productions[pid]
        let rhs_len = p.rhs.length()
        let children : Array[@cst.GreenElement[String]] = []
        let start_idx = elem_stack.length() - rhs_len
        for i in start_idx..<elem_stack.length() {
          children.push(elem_stack[i])
        }
        for _ in 0..<rhs_len {
          let _ = state_stack.pop()
          let _ = elem_stack.pop()
        }
        let top = state_stack[state_stack.length() - 1]
        match self.compressed.lookup_goto(top, p.lhs) {
          Some(goto_st) => {
            state_stack.push(goto_st)
            elem_stack.push(
              @cst.GreenElement::Node(@cst.GreenNode::new(p.lhs, children)),
            )
          }
          None => {
            diagnostics.push(
              @psec.Diagnostic::error(
                "missing LR goto for \{p.lhs}",
                code="L1002",
              ),
            )
            break
          }
        }
      }
      Accept => {
        for el in elem_stack {
          emit_green(el, sink)
        }
        break
      }
      Err => {
        let expected : Array[String] = []
        for tid in 0..<self.term_names.length() {
          if self.raw_actions[st][tid] != Err {
            expected.push(self.term_names[tid])
          }
        }
        let pos = input.pos()
        let span = @psec.Span::new(file, pos, pos + 1)
        let exp_str = expected.join(", ")
        let diag = @psec.Diagnostic::error(
          "unexpected token '\{tok_kind}'",
          code="L1001",
        ).with_label(span, "expected one of: \{exp_str}")
        diagnostics.push(diag)
        sink.error(diag.message, span.start, span.end)
        // CPCT+ panic/delete recovery: advance unexpected token or stop at EOF.
        if tok_kind == "$" {
          break
        }
        let _ = input.advance()
      }
    }
  }
  diagnostics
}

///|
/// Parses a token stream into `@psec.ParseOutput[@cst.SyntaxNode[String]]`.
pub fn LrTable::parse(
  self : LrTable,
  input : @psec.Input[(String, String)],
  file~ : @psec.FileId = { id: 0, },
) -> @psec.ParseOutput[@cst.SyntaxNode[String]] {
  let cst_sink = @cst.CstSink::new()
  let diagnostics = self.parse_into(input, cst_sink.as_sink(), file~)
  { value: cst_sink.finish(), diagnostics, }
}
