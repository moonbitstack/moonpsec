// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Parsing Expression Grammar AST supporting ordered choice, lookahead
/// predicates, cut (`^`), atomic (`@(...)`), silent (`_(...)`), and custom rules.
#derive(Eq, Debug)
pub(all) enum PegExpr {
  Lit(String)
  Range(Char, Char)
  Any
  Seq(Array[PegExpr])
  Choice(Array[PegExpr])
  Star(PegExpr)
  Plus(PegExpr)
  Opt(PegExpr)
  AndPred(PegExpr)
  NotPred(PegExpr)
  Ref(String)
  Custom(String)
  Cut
  Atomic(PegExpr)
  Silent(PegExpr)
}

///|
pub extend PegExpr with Eq::{equal, not_equal}

///|
pub extend PegExpr with Debug::{to_repr}

///|
/// Open escape-hatch trait for embedding hand-written or stateful parsing rules
/// (referenced as `@name`) inside any PEG grammar.
pub(open) trait CustomRule {
  fn parse(Self, StringView, Int32) -> (String, Int32)?
}

///|
/// Runtime Packrat telemetry returned by `Grammar::parse_with`.
#derive(Eq, Debug)
pub(all) struct PegStats {
  memo_entries : Int32
  memo_evictions : Int32
  peak_memo_entries : Int32
  steps : Int32
}

///|
pub extend PegStats with Eq::{equal, not_equal}

///|
pub extend PegStats with Debug::{to_repr}

///|
/// Compiled/mutable PEG grammar holding named rules and registered `CustomRule`s.
pub struct Grammar {
  rules : Map[String, PegExpr]
  customs : Map[String, &CustomRule]
}

///|
/// Creates an empty PEG `Grammar`.
pub fn Grammar::new() -> Grammar {
  { rules: Map([]), customs: Map([]), }
}

///|
/// Adds or replaces rule `name` with `expr`.
pub fn Grammar::add_rule(self : Grammar, name : String, expr : PegExpr) -> Unit {
  self.rules[name] = expr
}

///|
/// Registers a stateful `&CustomRule` escape hatch under `name` (`@name`).
pub fn Grammar::register_custom(
  self : Grammar,
  name : String,
  rule : &CustomRule,
) -> Unit {
  self.customs[name] = rule
}

///|
priv enum FastExpr {
  FLit(String)
  FRange(Char, Char)
  FAny
  FSeq(Array[FastExpr])
  FChoice(Array[FastExpr])
  FStar(FastExpr)
  FPlus(FastExpr)
  FOpt(FastExpr)
  FAndPred(FastExpr)
  FNotPred(FastExpr)
  FRef(Int32, String)
  FCustom(String)
  FCut
  FAtomic(FastExpr)
  FSilent(FastExpr)
}

///|
fn compile_fast(expr : PegExpr, ids : Map[String, Int32]) -> FastExpr {
  match expr {
    Lit(s) => FLit(s)
    Range(a, b) => FRange(a, b)
    Any => FAny
    Seq(xs) => FSeq(xs.map(fn(x) { compile_fast(x, ids) }))
    Choice(xs) => FChoice(xs.map(fn(x) { compile_fast(x, ids) }))
    Star(x) => FStar(compile_fast(x, ids))
    Plus(x) => FPlus(compile_fast(x, ids))
    Opt(x) => FOpt(compile_fast(x, ids))
    AndPred(x) => FAndPred(compile_fast(x, ids))
    NotPred(x) => FNotPred(compile_fast(x, ids))
    Ref(name) => FRef(ids.get(name).unwrap_or(-1), name)
    Custom(c) => FCustom(c)
    Cut => FCut
    Atomic(x) => FAtomic(compile_fast(x, ids))
    Silent(x) => FSilent(compile_fast(x, ids))
  }
}
