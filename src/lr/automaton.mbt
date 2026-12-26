// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
priv struct AutomatonResult {
  prods : Array[Production]
  term_names : Array[String]
  nonterm_names : Array[String]
  term_ids : Map[String, Int32]
  nonterm_ids : Map[String, Int32]
  raw_actions : Array[Array[Action]]
  raw_gotos : Array[Array[Int32]]
  conflicts : Array[ConflictReport]
  canonical_states : Int32
  pager_states : Int32
}

///|
fn build_automaton(grammar : LrGrammar, ielr : Bool) -> AutomatonResult {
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

  let (nullable, first) = compute_nullable_first(prods, nonterm_names)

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
            let las = first_of_seq(p.rhs[it.dot + 1:], it.la, nullable, first)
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

  fn pager_compatible(a : Array[Lr1Item], b : Array[Lr1Item]) -> Bool {
    if ielr && (prod_has_conflict_risk(a) || prod_has_conflict_risk(b)) {
      return false
    }
    let la_a : Map[Int32, Array[String]] = Map([])
    let la_b : Map[Int32, Array[String]] = Map([])
    for it in a {
      if it.dot >= prods[it.prod].rhs.length() {
        match la_a.get(it.prod) {
          Some(arr) => if !arr.contains(it.la) { arr.push(it.la) }
          None => la_a[it.prod] = [it.la]
        }
      }
    }
    for it in b {
      if it.dot >= prods[it.prod].rhs.length() {
        match la_b.get(it.prod) {
          Some(arr) => if !arr.contains(it.la) { arr.push(it.la) }
          None => la_b[it.prod] = [it.la]
        }
      }
    }
    for p1, las1 in la_a {
      for p2, las2 in la_b {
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

  let worklist : Array[Int32] = [0]
  let in_queue : Array[Bool] = [true]
  let mut whead : Int32 = 0
  while whead < worklist.length() {
    let sid = worklist[whead]
    whead = whead + 1
    in_queue[sid] = false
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
            if core_buckets.get(ck) is Some(cands) {
              for cand in cands {
                if pager_compatible(states[cand], nxt) {
                  let cur_seen : Map[String, Bool] = Map([])
                  for it in states[cand] {
                    cur_seen[item_key(it)] = true
                  }
                  let mut added = false
                  for it in nxt {
                    if !cur_seen.contains(item_key(it)) {
                      states[cand].push(it)
                      added = true
                    }
                  }
                  if added && !in_queue[cand] {
                    in_queue[cand] = true
                    worklist.push(cand)
                  }
                  merged_id = cand
                  break
                }
              }
            }
            if merged_id >= 0 {
              merged_id
            } else {
              let nid = states.length()
              states.push(nxt)
              edges.push([])
              in_queue.push(true)
              worklist.push(nid)
              exact_map[ek] = nid
              match core_buckets.get(ck) {
                Some(arr) => arr.push(nid)
                None => core_buckets[ck] = [nid]
              }
              nid
            }
          }
        }
        let edge_pair = (sym, target)
        if !edges[sid].contains(edge_pair) {
          edges[sid].push(edge_pair)
        }
      }
    }
  }

  let n_states = states.length()
  let n_terms = term_names.length()
  let n_nonterms = nonterm_names.length()
  let examples = shortest_terminal_examples(prods)

  // BFS shortest concrete witness token sequence from state 0.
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
          NonTerm(nt) =>
            match examples.get(nt) {
              Some(toks) if !toks.is_empty() =>
                for tok in toks {
                  next_path.push(tok)
                }
              _ => next_path.push("<\{nt}>")
            }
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

  {
    prods,
    term_names,
    nonterm_names,
    term_ids,
    nonterm_ids,
    raw_actions,
    raw_gotos,
    conflicts,
    canonical_states: canonical_count,
    pager_states: n_states,
  }
}
