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
/// Creates an empty `LrGrammar` with start nonterminal `start`.
pub fn LrGrammar::new(start : String) -> LrGrammar {
  { start, productions: [], term_prec: Map([]), }
}

///|
/// Adds production `lhs -> rhs` with optional precedence and associativity.
pub fn LrGrammar::add_rule(
  self : LrGrammar,
  lhs : String,
  rhs : Array[Symbol],
  prec? : Int32,
  assoc? : Assoc,
) -> Unit {
  self.productions.push({ lhs, rhs, prec, assoc, })
}

///|
/// Declares precedence level and associativity for terminal `term`.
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
fn compute_nullable_first(
  prods : Array[Production],
  nonterm_names : Array[String],
) -> (Map[String, Bool], Map[String, Array[String]]) {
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
  (nullable, first)
}

///|
fn first_of_seq(
  seq : ArrayView[Symbol],
  tail_la : String,
  nullable : Map[String, Bool],
  first : Map[String, Array[String]],
) -> Array[String] {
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

///|
/// Computes a shortest concrete terminal sequence derivable from each
/// nonterminal (used by Menhir conflict counterexample expansion).
fn shortest_terminal_examples(
  prods : Array[Production],
) -> Map[String, Array[String]] {
  let best : Map[String, Array[String]] = Map([])
  let mut changed = true
  while changed {
    changed = false
    for p in prods {
      let cand : Array[String] = []
      let mut ok = true
      for sym in p.rhs {
        match sym {
          Term(t) => cand.push(t)
          Eof => ()
          NonTerm(nt) =>
            match best.get(nt) {
              Some(sub) =>
                for tok in sub {
                  cand.push(tok)
                }
              None => {
                ok = false
                break
              }
            }
        }
      }
      if ok {
        let replace = match best.get(p.lhs) {
          None => true
          Some(prev) => cand.length() < prev.length()
        }
        if replace {
          best[p.lhs] = cand
          changed = true
        }
      }
    }
  }
  best
}

///|
fn format_production(p : Production) -> String {
  let parts : Array[String] = []
  for sym in p.rhs {
    match sym {
      Term(t) => parts.push("'\{t}'")
      NonTerm(nt) => parts.push(nt)
      Eof => parts.push("$")
    }
  }
  let rhs_str = if parts.is_empty() { "ε" } else { parts.join(" ") }
  "\{p.lhs} -> \{rhs_str}"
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
