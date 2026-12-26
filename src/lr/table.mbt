// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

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
/// Looks up the LR action for `(state, term)` in O(1) via Tarjan-Yao check.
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
/// Looks up the LR goto state for `(state, nonterm)` in O(1).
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
fn compress_tables(res : AutomatonResult) -> CompressedTable {
  let n_states = res.pager_states
  let n_terms = res.term_names.length()
  let n_nonterms = res.nonterm_names.length()

  let action_base : Array[Int32] = Array::make(n_states, 0)
  let action_val : Array[Action] = []
  let action_check : Array[Int32] = []
  for s in 0..<n_states {
    let non_err : Array[Int32] = []
    for c in 0..<n_terms {
      if res.raw_actions[s][c] != Err {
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
      action_val[idx] = res.raw_actions[s][c]
    }
  }

  let goto_base : Array[Int32] = Array::make(n_states, 0)
  let goto_val : Array[Int32] = []
  let goto_check : Array[Int32] = []
  for s in 0..<n_states {
    let non_err : Array[Int32] = []
    for c in 0..<n_nonterms {
      if res.raw_gotos[s][c] >= 0 {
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
      goto_val[idx] = res.raw_gotos[s][c]
    }
  }

  {
    num_states: n_states,
    num_terms: n_terms,
    num_nonterms: n_nonterms,
    term_ids: res.term_ids,
    nonterm_ids: res.nonterm_ids,
    action_base,
    action_val,
    action_check,
    goto_base,
    goto_val,
    goto_check,
  }
}

///|
/// Compiles `grammar` using Pager (1977) minimal LR(1) merging (`ielr=true`
/// preserves split states around conflicts), Tarjan-Yao row compression, and
/// Menhir-style BFS conflict witnesses.
pub fn compile_lr(grammar : LrGrammar, ielr~ : Bool = false) -> LrTable {
  let res = build_automaton(grammar, ielr)
  let compressed = compress_tables(res)
  {
    productions: res.prods,
    term_names: res.term_names,
    nonterm_names: res.nonterm_names,
    compressed,
    raw_actions: res.raw_actions,
    raw_gotos: res.raw_gotos,
    conflicts: res.conflicts,
    canonical_states: res.canonical_states,
    pager_states: res.pager_states,
  }
}

///|
fn render_action_derivation(
  prods : Array[Production],
  witness : Array[String],
  lookahead : String,
  act : Action,
) -> String {
  let prefix = witness.join(" ")
  match act {
    Shift(dst) =>
      "Shift '\{lookahead}' -> state \{dst}: [\{prefix}] • '\{lookahead}' ..."
    Reduce(pid) => {
      let p = prods[pid]
      let rule_str = format_production(p)
      "Reduce (\{rule_str}) on lookahead '\{lookahead}': (\{prefix}) • '\{lookahead}'"
    }
    Accept => "Accept on '\{lookahead}'"
    Err => "Error"
  }
}

///|
/// Formats a Menhir-style dual derivation-tree explanation for `conflict`.
pub fn LrTable::explain_conflict(
  self : LrTable,
  conflict : ConflictReport,
) -> String {
  let seq = if conflict.witness_tokens.is_empty() {
    conflict.lookahead
  } else {
    conflict.witness_tokens.join(" ") + " • " + conflict.lookahead
  }
  let out = StringBuilder()
  out.write_string(
    "\{conflict.kind} conflict in state \{conflict.state} on lookahead '\{conflict.lookahead}'\n",
  )
  out.write_string("  counterexample: \{seq}\n")
  for i in 0..<conflict.actions.length() {
    let deriv = render_action_derivation(
      self.productions,
      conflict.witness_tokens,
      conflict.lookahead,
      conflict.actions[i],
    )
    out.write_string("  derivation #\{i + 1}: \{deriv}\n")
  }
  out.to_string()
}

///|
/// Upgrades a `ConflictReport` into a structured Menhir dual derivation-tree
/// `@psec.Diagnostic`.
pub fn LrTable::conflict_diagnostic(
  self : LrTable,
  conflict : ConflictReport,
  file~ : @psec.FileId = { id: 0, },
) -> @psec.Diagnostic {
  let seq = if conflict.witness_tokens.is_empty() {
    conflict.lookahead
  } else {
    conflict.witness_tokens.join(" ") + " • " + conflict.lookahead
  }
  let mut diag = @psec.Diagnostic::error(
      "\{conflict.kind} conflict in LR state \{conflict.state} on lookahead '\{conflict.lookahead}'",
      code="L1003",
    )
    .with_label(@psec.Span::new(file, 0, 0), "witness: \{seq}")
    .with_note("shortest counterexample: \{seq}")
  for i in 0..<conflict.actions.length() {
    let deriv = render_action_derivation(
      self.productions,
      conflict.witness_tokens,
      conflict.lookahead,
      conflict.actions[i],
    )
    diag = diag.with_note("derivation #\{i + 1}: \{deriv}")
  }
  diag
}

///|
/// Returns Menhir dual derivation-tree `@psec.Diagnostic`s for every
/// unresolved conflict in `self`.
pub fn LrTable::conflict_diagnostics(
  self : LrTable,
  file~ : @psec.FileId = { id: 0, },
) -> Array[@psec.Diagnostic] {
  self.conflicts.map(fn(c) { self.conflict_diagnostic(c, file~) })
}
