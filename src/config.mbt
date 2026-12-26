// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Runtime limits and formatting options for parsing, resolved through
/// `@moonknob.Merge` (`Preset < Record < Flat`).
#derive(Eq, Debug)
pub(all) struct ParseConfig {
  /// Maximum nesting depth allowed in recursive combinators and PEG calls.
  max_depth : Int32
  /// Maximum combinator/rule evaluation steps before raising `Exceeded`.
  fuel : Int32
  /// Maximum recovered errors collected by multi-error runs.
  max_errors : Int32
  /// Tab stop width used to advance columns.
  tab : Int32
}

///|
/// Library preset for `ParseConfig`: 512 nesting levels, 10,000,000 fuel steps,
/// 64 recovered errors, and 8-column tab stops.
pub let parse_config : ParseConfig = {
  max_depth: 512,
  fuel: 10000000,
  max_errors: 64,
  tab: 8,
}

///|
/// Resolves a `ParseConfig` through `@moonknob.Merge` (`Preset < Record < Flat`).
#callsite(autofill(loc))
pub fn resolve_parse_config(
  config~ : ParseConfig = parse_config,
  max_depth? : Int32,
  fuel? : Int32,
  max_errors? : Int32,
  tab? : Int32,
  wins~ : @moonknob.Wins = Extra,
  clash~ : @moonknob.OnClash[ParseConfig] = Ignore,
  loc~ : SourceLoc,
) -> ParseConfig {
  let m = @moonknob.Merge::new(wins)
  let merged : ParseConfig = {
    max_depth: m.pick("max_depth", config.max_depth, max_depth),
    fuel: m.pick("fuel", config.fuel, fuel),
    max_errors: m.pick("max_errors", config.max_errors, max_errors),
    tab: m.pick("tab", config.tab, tab),
  }
  m.settle(clash, config, merged, "moonpsec: parse_config and arguments", loc~)
}

///|
priv struct LimitHit {
  reason : String
  position : Position
  limit : Int32
}

///|
/// Where a running parser stands: the text, how far into it the parser has
/// read, the line and column that offset is on, and whether the text is known
/// to be complete.
///
/// A parser is a function from one of these to a reply, so every combinator
/// gets the rest of the text by way of the state it is handed and gives back
/// the state it leaves behind. Nothing is ever mutated, which is what makes
/// backtracking a matter of holding on to an older state.
pub struct State {
  text : StringView
  at : Int32
  line : Int32
  column : Int32
  complete : Bool
  tab : Int32
  priv depth : Int32
  priv max_depth : Int32
  priv fuel_limit : Int32
  priv fuel : Ref[Int32]
  priv max_errors : Int32
  priv limit_hit : Ref[LimitHit?]
  priv collected : Array[Refused]?
}

///|
fn State::start(text : StringView, complete~ : Bool, tab~ : Int32) -> State {
  let cfg : ParseConfig = { ..parse_config, tab, }
  State::with_config(text, complete~, config=cfg)
}

///|
fn State::with_config(
  text : StringView,
  complete~ : Bool,
  config~ : ParseConfig,
  collected? : Array[Refused],
) -> State {
  {
    text,
    at: 0,
    line: 1,
    column: 1,
    complete,
    tab: config.tab,
    depth: 0,
    max_depth: config.max_depth,
    fuel_limit: config.fuel,
    fuel: Ref(config.fuel),
    max_errors: config.max_errors,
    limit_hit: Ref(None),
    collected,
  }
}

///|
/// Returns the current cursor `Position` of `self`.
pub fn State::position(self : State) -> Position {
  { at: self.at, line: self.line, column: self.column, }
}

///|
fn State::from_position(self : State, position : Position) -> State {
  { ..self, at: position.at, line: position.line, column: position.column, }
}

///|
/// Returns the unread tail of `self.text`.
pub fn State::remaining(self : State) -> StringView {
  self.text.exact_view(start=self.at, end=self.text.length())
}

///|
fn limit_refusal(hit : LimitHit) -> Refused {
  {
    position: hit.position,
    got: None,
    want: [],
    notes: ["limit exceeded: \{hit.reason} (limit=\{hit.limit})"],
  }
}

///|
fn State::record_limit(self : State, reason : String, limit : Int32) -> Refused {
  match self.limit_hit.val {
    Some(existing) => limit_refusal(existing)
    None => {
      let hit : LimitHit = { reason, position: self.position(), limit, }
      self.limit_hit.val = Some(hit)
      limit_refusal(hit)
    }
  }
}

///|
fn State::enter_depth(self : State) -> Result[State, Refused] {
  if self.limit_hit.val is Some(hit) {
    return Err(limit_refusal(hit))
  }
  if self.depth >= self.max_depth {
    return Err(self.record_limit("max_depth exceeded", self.max_depth))
  }
  Ok({ ..self, depth: self.depth + 1, })
}

///|
fn State::record_recovered(self : State, err : Refused) -> Refused? {
  match self.collected {
    None => None
    Some(arr) =>
      if arr.length() >= self.max_errors {
        Some(self.record_limit("max_errors exceeded", self.max_errors))
      } else {
        arr.push(err)
        None
      }
  }
}

///|
/// Peeks the next character at the cursor, or `None` at end of input.
pub fn State::peek(self : State) -> Char? {
  char_at(self.text, self.at)
}

///|
fn State::width(self : State) -> Int32 {
  char_width(self.text, self.at)
}

///|
/// Advances over one character. The caller has already looked at it, so this
/// only has to move the counters.
pub fn State::step(self : State) -> State {
  match self.peek() {
    None => self
    Some(ch) => {
      let width = self.width()
      if ch == '\n' {
        { ..self, at: self.at + width, line: self.line + 1, column: 1, }
      } else if ch == '\t' {
        let stops = if self.tab <= 0 { 1 } else { self.tab }
        {
          ..self,
          at: self.at + width,
          column: self.column + stops - (self.column - 1) % stops,
        }
      } else {
        { ..self, at: self.at + width, column: self.column + 1, }
      }
    }
  }
}

///|
priv enum Ending {
  Ended(Refused)
  Waiting(Int32)
}

///|
fn State::ending(self : State, want : Array[Item]) -> Ending {
  if self.complete {
    Ended({ position: self.position(), got: Some(End), want, notes: [], })
  } else {
    Waiting(1)
  }
}
