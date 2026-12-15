// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Single edit operation in a CPCT+ bounded error repair sequence.
#derive(Eq, Debug)
pub(all) enum EditOp {
  Insert(String)
  Delete(String)
  Shift(String)
}

///|
pub extend EditOp with Eq::{equal, not_equal}

///|
pub extend EditOp with Debug::{to_repr}

///|
/// Ranked repair sequence produced by `cpct_recover`.
#derive(Eq, Debug)
pub(all) struct RepairSeq {
  ops : Array[EditOp]
  cost : Int32
}

///|
pub extend RepairSeq with Eq::{equal, not_equal}

///|
pub extend RepairSeq with Debug::{to_repr}

///|
/// Finds minimal-cost bounded single/two-token repair sequences matching the
/// remaining token stream against `expected` tokens (`cost = inserts + deletes`).
pub fn cpct_recover(
  remaining : ArrayView[String],
  expected : ArrayView[String],
  max_cost~ : Int32 = 3,
) -> Array[RepairSeq] {
  let results : Array[RepairSeq] = []
  // Cost 1: Insert one expected token.
  if max_cost >= 1 {
    for exp in expected {
      results.push({ ops: [Insert(exp)], cost: 1, })
    }
  }
  // Cost 1: Delete the unexpected head token if it reveals an expected token.
  if max_cost >= 1 && remaining.length() >= 2 {
    let next = remaining[1]
    if expected.contains(next) {
      results.push({ ops: [Delete(remaining[0]), Shift(next)], cost: 1, })
    }
  }
  // Cost 2: Replace head token with an expected token.
  if max_cost >= 2 && remaining.length() >= 1 {
    for exp in expected {
      results.push({ ops: [Delete(remaining[0]), Insert(exp)], cost: 2, })
    }
  }
  results.sort_by(fn(a, b) { a.cost.compare(b.cost) })
  results
}

///|
/// Synchronizing error-recovery combinator: on refusal, skips characters until
/// `sync` matches (or EOF) and returns a `Repair[T]`.
pub fn[T, S] Parser::recover_until(
  self : Parser[T],
  sync : Parser[S],
  fallback : T,
) -> Parser[Repair[T]] {
  Parser::new(fn(st) {
    match self.apply(st) {
      Value(v, st1) => Value({ value: v, refusal: None, }, st1)
      Starved(n) => Starved(n)
      Problem(err, _) => {
        let mut cur = st
        while cur.peek() is Some(_) {
          match sync.apply(cur) {
            Value(_, _) => break
            _ => cur = cur.step()
          }
        }
        Value({ value: fallback, refusal: Some(err), }, cur)
      }
    }
  })
}
