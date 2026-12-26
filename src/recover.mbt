// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// A value a recovered parser produced, together with the refusal it got past.
///
/// `refusal` is nothing when the parser matched as written. Keeping it next to
/// the value is what lets a caller report every problem of a document instead
/// of stopping at the first one.
#derive(Debug)
pub(all) struct Repair[T] {
  ///
  value : T
  ///
  refusal : Refused?
}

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
  if max_cost >= 1 {
    for exp in expected {
      results.push({ ops: [Insert(exp)], cost: 1, })
    }
  }
  if max_cost >= 1 && remaining.length() >= 2 {
    let next = remaining[1]
    if expected.contains(next) {
      results.push({ ops: [Delete(remaining[0]), Shift(next)], cost: 1, })
    }
  }
  if max_cost >= 2 && remaining.length() >= 1 {
    for exp in expected {
      results.push({ ops: [Delete(remaining[0]), Insert(exp)], cost: 2, })
    }
  }
  results.sort_by(fn(a, b) { a.cost.compare(b.cost) })
  results
}

///|
/// Runs a parser, and when it refuses, runs `recover` at the place the refusal
/// points at, keeping whatever it produces.
///
/// The refusal is kept with the value, so a caller that wants to report
/// several problems can collect them and still walk the rest of the document:
/// ```mbt check
/// test {
///   let item = @moonpsec.satisfy(ch => ch == '1').label("a digit")
///   let forgiving = item.recover_with(_ => @moonpsec.pure('0'))
///   let repaired = @moonpsec.run(forgiving, "")
///   assert_eq(repaired.unwrap().value, '0')
/// }
/// ```
pub fn[T] Parser::recover_with(
  self : Parser[T],
  recover : (Refused) -> Parser[T],
) -> Parser[Repair[T]] {
  Parser::new(fn(st) {
    match self.apply(st) {
      Value(value, after) => Value({ value, refusal: None, }, after)
      Starved(need) => Starved(need)
      Problem(error, consumed) => {
        if st.limit_hit.val is Some(_) {
          return Problem(error, true)
        }
        let at = st.from_position(error.position)
        match recover(error).apply(at) {
          Value(value, after) => {
            if st.record_recovered(error) is Some(limit_err) {
              return Problem(limit_err, true)
            }
            Value({ value, refusal: Some(error), }, after)
          }
          Starved(need) => Starved(need)
          Problem(_, _) => Problem(error, consumed)
        }
      }
    }
  })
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
        if st.limit_hit.val is Some(_) {
          return Problem(err, true)
        }
        if st.record_recovered(err) is Some(limit_err) {
          return Problem(limit_err, true)
        }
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

///|
/// Balanced-delimiter recovery (`chumsky::nested_delimiters`): reads `open`,
/// runs `inner`, and requires `close`. On failure inside the delimiters, skips
/// nested `(open, close)` pairs until the matching `close` is consumed and
/// produces a `Repair[T]` with `fallback`.
pub fn[T] nested_delimiters(
  open : Char,
  close : Char,
  inner : Parser[T],
  fallback : T,
) -> Parser[Repair[T]] {
  Parser::new(fn(st) {
    match st.peek() {
      Some(ch) if ch == open => {
        let after_open = st.step()
        match inner.skip(char(close)).apply(after_open) {
          Value(v, after) => Value({ value: v, refusal: None, }, after)
          Starved(n) => Starved(n)
          Problem(err, _) => {
            if st.limit_hit.val is Some(_) {
              return Problem(err, true)
            }
            if st.record_recovered(err) is Some(limit_err) {
              return Problem(limit_err, true)
            }
            let mut cur = after_open
            let mut balance : Int32 = 1
            while balance > 0 {
              match cur.peek() {
                None => break
                Some(c) => {
                  cur = cur.step()
                  if c == open {
                    balance = balance + 1
                  } else if c == close {
                    balance = balance - 1
                  }
                }
              }
            }
            Value({ value: fallback, refusal: Some(err), }, cur)
          }
        }
      }
      Some(ch) =>
        Problem(
          {
            position: st.position(),
            got: Some(Item::Token(ch)),
            want: [Item::Token(open)],
            notes: [],
          },
          false,
        )
      None =>
        match st.ending([Item::Token(open)]) {
          Ended(err) => Problem(err, false)
          Waiting(n) => Starved(n)
        }
    }
  })
}

///|
/// Skips unexpected characters one by one until either `self` succeeds or
/// `stop` matches (`chumsky::skip_then_retry_until`).
pub fn[T, S] Parser::skip_then_retry_until(
  self : Parser[T],
  stop : Parser[S],
  fallback : T,
) -> Parser[Repair[T]] {
  Parser::new(fn(st) {
    match self.apply(st) {
      Value(v, after) => Value({ value: v, refusal: None, }, after)
      Starved(n) => Starved(n)
      Problem(err, _) => {
        if st.limit_hit.val is Some(_) {
          return Problem(err, true)
        }
        if st.record_recovered(err) is Some(limit_err) {
          return Problem(limit_err, true)
        }
        let mut cur = st
        while cur.peek() is Some(_) {
          if stop.apply(cur) is Value(_, _) {
            return Value({ value: fallback, refusal: Some(err), }, cur)
          }
          cur = cur.step()
          if cur.peek() is None {
            break
          }
          if stop.apply(cur) is Value(_, _) {
            return Value({ value: fallback, refusal: Some(err), }, cur)
          }
          match self.apply(cur) {
            Value(v, after) =>
              return Value({ value: v, refusal: Some(err), }, after)
            Starved(n) => return Starved(n)
            Problem(_, _) =>
              if st.limit_hit.val is Some(hit) {
                return Problem(limit_refusal(hit), true)
              }
          }
        }
        Value({ value: fallback, refusal: Some(err), }, cur)
      }
    }
  })
}

///|
/// Runs a parser with multi-error recovery collection enabled, returning both
/// the recovered value (if produced) and every collected `Diagnostic`.
#callsite(autofill(loc))
pub fn[T] run_recovering(
  parser : Parser[T],
  text : StringView,
  file~ : FileId = { id: 0, },
  config~ : ParseConfig = parse_config,
  max_depth? : Int32,
  fuel? : Int32,
  max_errors? : Int32,
  tab? : Int32,
  wins~ : @moonknob.Wins = Extra,
  clash~ : @moonknob.OnClash[ParseConfig] = Ignore,
  loc~ : SourceLoc,
) -> ParseOutput[T] {
  let cfg = resolve_parse_config(
    config~,
    max_depth?,
    fuel?,
    max_errors?,
    tab?,
    wins~,
    clash~,
    loc~,
  )
  let collected : Array[Refused] = []
  let init = State::with_config(text, complete=true, config=cfg, collected~)
  let diagnostics : Array[Diagnostic] = []
  match run_at(parser, init) {
    Ok((value, after)) => {
      for r in collected {
        diagnostics.push(r.to_diagnostic(file))
      }
      if after.peek() is Some(ch) {
        let rem_err : Refused = {
          position: after.position(),
          got: Some(Item::Token(ch)),
          want: [Item::End],
          notes: [],
        }
        diagnostics.push(rem_err.to_diagnostic(file))
      }
      { value: Some(value), diagnostics, }
    }
    Err(err) => {
      for r in collected {
        diagnostics.push(r.to_diagnostic(file))
      }
      diagnostics.push(err.to_diagnostic(file))
      { value: None, diagnostics, }
    }
  }
}
