// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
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

///|
fn LrTable::expected_terms(self : LrTable, state : Int32) -> Array[String] {
  let expected : Array[String] = []
  for tid in 0..<self.term_names.length() {
    if self.raw_actions[state][tid] != Err {
      expected.push(self.term_names[tid])
    }
  }
  expected
}

///|
/// Simulates a candidate CPCT+ `RepairSeq` on a cloned state stack against
/// `remaining` lookahead tokens, returning a positive continuation score
/// (`100` on Accept, or number of real input tokens shifted cleanly after the
/// repair, `0` if the repair stalls immediately).
fn LrTable::simulate_repair(
  self : LrTable,
  base_stack : Array[Int32],
  remaining : ArrayView[String],
  seq : @psec.RepairSeq,
) -> Int32 {
  let stack = base_stack.copy()
  let feed : Array[(String, Bool)] = []
  let mut rem_idx : Int32 = 0
  for op in seq.ops {
    match op {
      Insert(tok) => feed.push((tok, false))
      Delete(_) => if rem_idx < remaining.length() { rem_idx = rem_idx + 1 }
      Shift(tok) => {
        feed.push((tok, true))
        if rem_idx < remaining.length() {
          rem_idx = rem_idx + 1
        }
      }
    }
  }
  while rem_idx < remaining.length() && feed.length() < 8 {
    feed.push((remaining[rem_idx], true))
    rem_idx = rem_idx + 1
  }
  feed.push(("$", true))
  let mut fi : Int32 = 0
  let mut real_shifted : Int32 = 0
  let mut budget : Int32 = 48
  while budget > 0 && fi < feed.length() {
    budget = budget - 1
    let st = stack[stack.length() - 1]
    let (tok, is_real) = feed[fi]
    match self.compressed.lookup_action(st, tok) {
      Shift(next_st) => {
        stack.push(next_st)
        fi = fi + 1
        if is_real {
          real_shifted = real_shifted + 1
          if real_shifted >= 3 {
            return real_shifted
          }
        }
      }
      Reduce(pid) => {
        let p = self.productions[pid]
        let rhs_len = p.rhs.length()
        if stack.length() <= rhs_len {
          return 0
        }
        for _ in 0..<rhs_len {
          let _ = stack.pop()
        }
        let top = stack[stack.length() - 1]
        match self.compressed.lookup_goto(top, p.lhs) {
          Some(gst) => stack.push(gst)
          None => return 0
        }
      }
      Accept => return 100
      Err => return real_shifted
    }
  }
  real_shifted
}

///|
fn format_repair_ops(ops : Array[@psec.EditOp]) -> (String, String) {
  let repls : Array[String] = []
  let descs : Array[String] = []
  for op in ops {
    match op {
      Insert(t) => {
        repls.push(t)
        descs.push("insert '\{t}'")
      }
      Delete(t) => descs.push("delete '\{t}'")
      Shift(t) => descs.push("shift '\{t}'")
    }
  }
  (repls.join(" "), descs.join(", "))
}

///|
/// Generic shift-reduce LR driver over `@psec.Input[(String, String)]` and
/// `@psec.TreeSink[String]`, with automatic Diekmann-Tratt CPCT+ minimum-cost
/// repair search and diagnostic suggestion synthesis.
pub fn LrTable::parse_into(
  self : LrTable,
  input : @psec.Input[(String, String)],
  sink : @psec.TreeSink[String],
  file~ : @psec.FileId = { id: 0, },
) -> Array[@psec.Diagnostic] {
  let state_stack : Array[Int32] = [0]
  let elem_stack : Array[@cst.GreenElement[String]] = []
  let diagnostics : Array[@psec.Diagnostic] = []
  let synthetic : Array[(String, String)] = []
  let mut repairs : Int32 = 0
  let mut steps : Int32 = 0

  while steps < 100000 {
    steps = steps + 1
    let st = state_stack[state_stack.length() - 1]
    let using_synth = !synthetic.is_empty()
    let (tok_kind, tok_text) = if using_synth {
      synthetic[0]
    } else {
      match input.peek() {
        Some((k, txt)) => (k, txt)
        None => ("$", "")
      }
    }
    match self.compressed.lookup_action(st, tok_kind) {
      Shift(next_st) => {
        if using_synth {
          let _ = synthetic.remove(0)
        } else {
          let _ = input.advance()
        }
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
        let expected = self.expected_terms(st)
        let pos = input.pos()
        let span = @psec.Span::new(file, pos, pos + 1)
        let exp_str = expected.join(", ")
        let mut diag = @psec.Diagnostic::error(
          "unexpected token '\{tok_kind}'",
          code="L1001",
        ).with_label(span, "expected one of: \{exp_str}")

        // Build lookahead window for CPCT+ bounded minimum-cost repair search.
        let rem : Array[String] = []
        for k in 0..<4 {
          match input.peek_at(k) {
            Some((rk, _)) => rem.push(rk)
            None => break
          }
        }
        let non_eof_exp : Array[String] = []
        for e in expected {
          if e != "$" {
            non_eof_exp.push(e)
          }
        }
        let cands = @psec.cpct_recover(rem[:], non_eof_exp[:], max_cost=2)
        let mut chosen : @psec.RepairSeq? = None
        let mut best_score : Int32 = 0
        let mut best_cost : Int32 = 999
        for cand in cands {
          let score = self.simulate_repair(state_stack, rem[:], cand)
          if score > 0 &&
            (
              cand.cost < best_cost ||
              (cand.cost == best_cost && score > best_score)
            ) {
            best_cost = cand.cost
            best_score = score
            chosen = Some(cand)
          }
        }
        if chosen is Some(rep) {
          let (repl, desc) = format_repair_ops(rep.ops)
          diag = diag.with_suggestion(span, repl, desc)
        }
        diagnostics.push(diag)
        sink.error(diag.message, span.start, span.end)

        repairs = repairs + 1
        if repairs > 32 {
          break
        }
        match chosen {
          Some(rep) => {
            for op in rep.ops {
              match op {
                Insert(t) => synthetic.push((t, t))
                Delete(_) =>
                  if !using_synth && tok_kind != "$" {
                    let _ = input.advance()
                  }
                Shift(_) => ()
              }
            }
            if using_synth && synthetic.is_empty() && tok_kind == "$" {
              break
            }
          }
          None => {
            if tok_kind == "$" {
              break
            }
            if using_synth {
              let _ = synthetic.remove(0)
            } else {
              let _ = input.advance()
            }
          }
        }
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

///|
/// Predicts the exact set of legal next terminal tokens (and EOF) after
/// consuming `prefix_tokens`, driving LSP completion and LLM CFG decoding.
pub fn LrTable::predict_expected(
  self : LrTable,
  prefix_tokens : ArrayView[(String, String)],
) -> @psec.ExpectedSet {
  let state_stack : Array[Int32] = [0]
  let mut idx : Int32 = 0
  let mut steps : Int32 = 0
  while idx < prefix_tokens.length() && steps < 100000 {
    steps = steps + 1
    let st = state_stack[state_stack.length() - 1]
    let tok_kind = prefix_tokens[idx].0
    match self.compressed.lookup_action(st, tok_kind) {
      Shift(next_st) => {
        state_stack.push(next_st)
        idx = idx + 1
      }
      Reduce(pid) => {
        let p = self.productions[pid]
        let rhs_len = p.rhs.length()
        if state_stack.length() <= rhs_len {
          return @psec.ExpectedSet::new(idx, [], [], false)
        }
        for _ in 0..<rhs_len {
          let _ = state_stack.pop()
        }
        let top = state_stack[state_stack.length() - 1]
        match self.compressed.lookup_goto(top, p.lhs) {
          Some(gst) => state_stack.push(gst)
          None => return @psec.ExpectedSet::new(idx, [], [], false)
        }
      }
      Accept | Err => return @psec.ExpectedSet::new(idx, [], [], false)
    }
  }
  let cur_st = state_stack[state_stack.length() - 1]
  let tokens : Array[String] = []
  let mut accepts_eof = false
  for tid in 0..<self.term_names.length() {
    let act = self.raw_actions[cur_st][tid]
    if act != Err {
      let t = self.term_names[tid]
      if t == "$" {
        accepts_eof = true
      } else if !tokens.contains(t) {
        tokens.push(t)
      }
    }
  }
  tokens.sort_by(fn(a, b) { a.lexical_compare(b) })
  @psec.ExpectedSet::new(prefix_tokens.length(), tokens, [], accepts_eof)
}

///|
/// Computes a vocabulary allow-mask over `mask` for the LR grammar state
/// reached after `prefix_tokens`.
pub fn LrTable::token_mask(
  self : LrTable,
  prefix_tokens : ArrayView[(String, String)],
  mask : @psec.TokenMask,
) -> Array[Bool] {
  mask.allowed_for(self.predict_expected(prefix_tokens))
}
