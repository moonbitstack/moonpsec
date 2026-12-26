// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
priv struct Lr0Item {
  rule_id : Int32
  dot : Int32
}

///|
priv struct RnglrState {
  shifts : Map[String, Int32]
  gotos : Map[String, Int32]
  reduces : Map[String, Array[(Int32, Int32)]]
  mut accepts : Bool
}

///|
fn compute_cfg_sets(
  start : String,
  rules : Array[CfgRule],
) -> (Map[String, Bool], Map[String, Array[String]], Map[String, Array[String]]) {
  let nullable : Map[String, Bool] = Map([])
  let first : Map[String, Array[String]] = Map([])
  let follow : Map[String, Array[String]] = Map([])
  nullable[start] = false
  first[start] = []
  follow[start] = ["$"]
  for r in rules {
    if !nullable.contains(r.lhs) {
      nullable[r.lhs] = false
      first[r.lhs] = []
      follow[r.lhs] = []
    }
    for sym in r.rhs {
      if sym is NonTerm(nt) && !nullable.contains(nt) {
        nullable[nt] = false
        first[nt] = []
        follow[nt] = []
      }
    }
  }
  let mut changed = true
  while changed {
    changed = false
    for r in rules {
      let mut all_null = true
      for sym in r.rhs {
        match sym {
          Term(t) => {
            all_null = false
            if !first[r.lhs].contains(t) {
              first[r.lhs].push(t)
              changed = true
            }
            break
          }
          NonTerm(nt) => {
            for t in first[nt] {
              if !first[r.lhs].contains(t) {
                first[r.lhs].push(t)
                changed = true
              }
            }
            if !nullable[nt] {
              all_null = false
              break
            }
          }
        }
      }
      if all_null && !nullable[r.lhs] {
        nullable[r.lhs] = true
        changed = true
      }
    }
  }
  let mut fchanged = true
  while fchanged {
    fchanged = false
    for r in rules {
      let n = r.rhs.length()
      for i in 0..<n {
        if r.rhs[i] is NonTerm(b) {
          let mut tail_null = true
          for j in (i + 1)..<n {
            match r.rhs[j] {
              Term(t) => {
                if !follow[b].contains(t) {
                  follow[b].push(t)
                  fchanged = true
                }
                tail_null = false
                break
              }
              NonTerm(c) => {
                for t in first[c] {
                  if !follow[b].contains(t) {
                    follow[b].push(t)
                    fchanged = true
                  }
                }
                if !nullable[c] {
                  tail_null = false
                  break
                }
              }
            }
          }
          if tail_null {
            for t in follow[r.lhs] {
              if !follow[b].contains(t) {
                follow[b].push(t)
                fchanged = true
              }
            }
          }
        }
      }
    }
  }
  (nullable, first, follow)
}

///|
fn build_rnglr_table(
  start : String,
  rules : Array[CfgRule],
  nullable : Map[String, Bool],
  follow : Map[String, Array[String]],
) -> Array[RnglrState] {
  fn item_k(it : Lr0Item) -> String {
    "\{it.rule_id}:\{it.dot}"
  }

  fn state_k(items : Array[Lr0Item]) -> String {
    let ks = items.map(item_k)
    ks.sort()
    ks.join(";")
  }

  fn rhs_of(rid : Int32) -> Array[CfgSym] {
    if rid < 0 {
      [NonTerm(start)]
    } else {
      rules[rid].rhs
    }
  }

  fn closure(kernel : Array[Lr0Item]) -> Array[Lr0Item] {
    let items = kernel.copy()
    let seen : Map[String, Bool] = Map([])
    for it in items {
      seen[item_k(it)] = true
    }
    let mut i : Int32 = 0
    while i < items.length() {
      let it = items[i]
      i = i + 1
      let rhs = rhs_of(it.rule_id)
      if it.dot < rhs.length() && rhs[it.dot] is NonTerm(nt) {
        for r in rules {
          if r.lhs == nt {
            let nit : Lr0Item = { rule_id: r.id, dot: 0, }
            let k = item_k(nit)
            if !seen.contains(k) {
              seen[k] = true
              items.push(nit)
            }
          }
        }
      }
    }
    items
  }

  let states : Array[Array[Lr0Item]] = [closure([{ rule_id: -1, dot: 0, }])]
  let state_map : Map[String, Int32] = Map([])
  state_map[state_k(states[0])] = 0
  let table : Array[RnglrState] = [
    { shifts: Map([]), gotos: Map([]), reduces: Map([]), accepts: false, },
  ]

  let mut sid : Int32 = 0
  while sid < states.length() {
    let syms : Array[CfgSym] = []
    for it in states[sid] {
      let rhs = rhs_of(it.rule_id)
      if it.dot < rhs.length() && !syms.contains(rhs[it.dot]) {
        syms.push(rhs[it.dot])
      }
    }
    for sym in syms {
      let kernel : Array[Lr0Item] = []
      for it in states[sid] {
        let rhs = rhs_of(it.rule_id)
        if it.dot < rhs.length() && rhs[it.dot] == sym {
          kernel.push({ rule_id: it.rule_id, dot: it.dot + 1, })
        }
      }
      let next_items = closure(kernel)
      let k = state_k(next_items)
      let dst = match state_map.get(k) {
        Some(existing) => existing
        None => {
          let nid = states.length()
          state_map[k] = nid
          states.push(next_items)
          table.push({
            shifts: Map([]),
            gotos: Map([]),
            reduces: Map([]),
            accepts: false,
          })
          nid
        }
      }
      match sym {
        Term(t) => table[sid].shifts[t] = dst
        NonTerm(nt) => table[sid].gotos[nt] = dst
      }
    }
    for it in states[sid] {
      if it.rule_id < 0 {
        if it.dot >= 1 {
          table[sid].accepts = true
        }
      } else {
        let r = rules[it.rule_id]
        let mut suffix_null = true
        for k in it.dot..<r.rhs.length() {
          match r.rhs[k] {
            Term(_) => {
              suffix_null = false
              break
            }
            NonTerm(nt) =>
              if !nullable.get(nt).unwrap_or(false) {
                suffix_null = false
                break
              }
          }
        }
        if suffix_null {
          let pair = (r.id, it.dot)
          for la in follow.get(r.lhs).unwrap_or(["$"]) {
            match table[sid].reduces.get(la) {
              Some(arr) => if !arr.contains(pair) { arr.push(pair) }
              None => table[sid].reduces[la] = [pair]
            }
          }
        }
      }
    }
    sid = sid + 1
  }
  table
}
