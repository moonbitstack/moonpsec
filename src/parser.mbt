// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// What a parser says when it is run: it has a value and the state it left,
/// it refuses the text, or it cannot tell yet because the text it was given
/// ends where it wanted to look.
///
/// The flag on a refusal is whether the parser had already read something.
/// A choice only falls through to its other branch when nothing was read,
/// which is the rule that makes a grammar predictable: once a parser has
/// committed to an interpretation, a later mistake is reported instead of
/// being quietly retried another way. [`Parser::attempt`] is how a grammar
/// says it wants the other branch tried anyway.
pub enum Reply[T] {
  Value(T, State)
  Problem(Refused, Bool)
  Starved(Int32)
}

///|
/// Constructs a successful `Reply::Value(value, after)` for custom parsers.
pub fn[T] Reply::ok(value : T, after : State) -> Reply[T] {
  Value(value, after)
}

///|
/// Constructs a refused `Reply::Problem(error, consumed)` for custom parsers.
pub fn[T] Reply::err(error : Refused, consumed~ : Bool = false) -> Reply[T] {
  Problem(error, consumed)
}

///|
/// Constructs an incomplete `Reply::Starved(need)` for streaming custom parsers.
pub fn[T] Reply::starved(need : Int32) -> Reply[T] {
  Starved(need)
}

///|
/// A parser for values of type `T`.
///
/// A `Parser` is a description, not a run: it can be run any number of times,
/// on any text, and combining two of them with [`Parser::and_then`] or
/// [`Parser::or`] builds a third without touching either.
pub struct Parser[T] {
  rule : (State) -> Reply[T]
}

///|
/// Open escape-hatch trait allowing custom stateful or hand-written parsing
/// logic to be embedded directly inside any combinator pipeline.
pub(open) trait CustomParser {
  fn parse_custom(Self, State) -> Reply[String]
}

///|
fn[T] Parser::new(rule : (State) -> Reply[T]) -> Parser[T] {
  { rule, }
}

///|
fn[T] Parser::apply(self : Parser[T], st : State) -> Reply[T] {
  if st.limit_hit.val is Some(hit) {
    return Problem(limit_refusal(hit), true)
  }
  if st.fuel.val <= 0 {
    return Problem(st.record_limit("fuel exhausted", st.fuel_limit), true)
  }
  st.fuel.val = st.fuel.val - 1
  (self.rule)(st)
}

///|
/// Wraps a `CustomParser` escape hatch as a first-class `Parser[String]`,
/// enforcing the active `max_depth` and `fuel` limits.
pub fn Parser::custom(custom : &CustomParser) -> Parser[String] {
  Parser::new(fn(st) {
    match st.enter_depth() {
      Err(err) => Problem(err, true)
      Ok(deeper) =>
        match custom.parse_custom(deeper) {
          Value(v, after) => Value(v, { ..after, depth: st.depth, })
          other => other
        }
    }
  })
}

///|
/// Wraps a custom state-transition function as a depth-guarded `Parser[T]`.
pub fn[T] Parser::custom_fn(rule : (State) -> Reply[T]) -> Parser[T] {
  Parser::new(fn(st) {
    match st.enter_depth() {
      Err(err) => Problem(err, true)
      Ok(deeper) =>
        match rule(deeper) {
          Value(v, after) => Value(v, { ..after, depth: st.depth, })
          other => other
        }
    }
  })
}

///|
/// Builds a depth-guarded recursive `Parser[T]` without manual `Ref` plumbing.
/// Every recursive entry increments the active depth counter and stops cleanly
/// with `Exceeded` once `ParseConfig.max_depth` is reached.
pub fn[T] recursive(build : (Parser[T]) -> Parser[T]) -> Parser[T] {
  let slot : Ref[Parser[T]?] = Ref(None)
  let deferred : Parser[T] = Parser::new(fn(st) {
    match st.enter_depth() {
      Err(err) => Problem(err, true)
      Ok(deeper) =>
        match slot.val {
          Some(p) =>
            match p.apply(deeper) {
              Value(v, after) => Value(v, { ..after, depth: st.depth, })
              other => other
            }
          None =>
            Problem(
              {
                position: st.position(),
                got: None,
                want: [],
                notes: ["recursive parser invoked before initialization"],
              },
              true,
            )
        }
    }
  })
  let built = build(deferred)
  slot.val = Some(built)
  built
}

///|
/// A parser that always produces the same value and reads nothing.
pub fn[T] pure(value : T) -> Parser[T] {
  Parser::new(st => Value(value, st))
}

///|
/// A parser that always refuses, saying why. Nothing is read, so a choice
/// still tries its other branch.
pub fn[T] fail(message : String) -> Parser[T] {
  Parser::new(st => {
    Problem(
      { position: st.position(), got: None, want: [], notes: [message], },
      false,
    )
  })
}

///|
/// The position the parser has reached, without reading anything.
pub let position : Parser[Position] = Parser::new(st => Value(st.position(), st))

///|
/// Maps the value of a parser.
///
/// ```mbt check
/// test {
///   let answer = @moonpsec.string("yes").map(s => s.length())
///   assert_eq(@moonpsec.run(answer, "yes"), Ok(3))
/// }
/// ```
pub fn[T, U] Parser::map(self : Parser[T], transform : (T) -> U) -> Parser[U] {
  Parser::new(st => {
    match self.apply(st) {
      Value(value, after) => Value(transform(value), after)
      Problem(error, consumed) => Problem(error, consumed)
      Starved(need) => Starved(need)
    }
  })
}

///|
/// Uses the value of one parser to decide what to parse next.
///
/// The second parser starts where the first one stopped, so a length prefix
/// or an opening tag can decide what has to follow it.
pub fn[T, U] Parser::and_then(
  self : Parser[T],
  next : (T) -> Parser[U],
) -> Parser[U] {
  Parser::new(fn(st) {
    match self.apply(st) {
      Value(value, after) =>
        match after.enter_depth() {
          Err(err) => Problem(err, true)
          Ok(deeper) =>
            match next(value).apply(deeper) {
              Value(result, end) => Value(result, { ..end, depth: st.depth, })
              Problem(error, consumed) =>
                Problem(error, consumed || after.at > st.at)
              Starved(need) => Starved(need)
            }
        }
      Problem(error, consumed) => Problem(error, consumed)
      Starved(need) => Starved(need)
    }
  })
}

///|
/// Runs both parsers in order and keeps the second value, for the punctuation
/// and keywords a grammar has to read but does not want in its result.
pub fn[T, U] Parser::then(self : Parser[T], next : Parser[U]) -> Parser[U] {
  Parser::new(fn(st) {
    match self.apply(st) {
      Value(_, after) =>
        match next.apply(after) {
          Value(result, end) => Value(result, end)
          Problem(error, consumed) =>
            Problem(error, consumed || after.at > st.at)
          Starved(need) => Starved(need)
        }
      Problem(error, consumed) => Problem(error, consumed)
      Starved(need) => Starved(need)
    }
  })
}

///|
/// Runs both parsers in order and keeps the first value.
pub fn[T, U] Parser::skip(self : Parser[T], next : Parser[U]) -> Parser[T] {
  Parser::new(fn(st) {
    match self.apply(st) {
      Value(keep, after) =>
        match next.apply(after) {
          Value(_, end) => Value(keep, end)
          Problem(error, consumed) =>
            Problem(error, consumed || after.at > st.at)
          Starved(need) => Starved(need)
        }
      Problem(error, consumed) => Problem(error, consumed)
      Starved(need) => Starved(need)
    }
  })
}

///|
/// Replaces whatever the parser expected with one name.
///
/// Without a label the message of a failed `many1(digit)` names the character
/// class; with one it says `expecting integer`, which is what the reader of
/// the document needs to know.
pub fn[T] Parser::label(self : Parser[T], name : String) -> Parser[T] {
  Parser::new(st => {
    match self.apply(st) {
      Value(value, after) => Value(value, after)
      Problem(error, consumed) =>
        if st.limit_hit.val is Some(_) {
          Problem(error, true)
        } else {
          Problem({ ..error, want: [Item::Label(name)], }, consumed)
        }
      Starved(need) => Starved(need)
    }
  })
}

///|
/// Drops the expectations of a parser, so that a choice reports only the
/// branches that were meant to be visible.
pub fn[T] Parser::hidden(self : Parser[T]) -> Parser[T] {
  Parser::new(st => {
    match self.apply(st) {
      Value(value, after) => Value(value, after)
      Problem(error, consumed) =>
        if st.limit_hit.val is Some(_) {
          Problem(error, true)
        } else {
          Problem({ ..error, want: [], }, consumed)
        }
      Starved(need) => Starved(need)
    }
  })
}

///|
/// Runs a parser and then sets aside whether it succeeded.
///
/// A refused parser is always safe to run over: the text is left where it was,
/// which is what makes a sequence of optional clauses possible.
pub fn[T] Parser::attempt(self : Parser[T]) -> Parser[T] {
  Parser::new(st => {
    match self.apply(st) {
      Value(value, after) => Value(value, after)
      Problem(error, _) => Problem(error, st.limit_hit.val is Some(_))
      Starved(need) => Starved(need)
    }
  })
}

///|
/// Tries the parsers in order and produces the first value that one of them
/// can parse.
pub fn[T] choice(parsers : Array[Parser[T]]) -> Parser[T] {
  Parser::new(fn(st) {
    let mut best : Refused? = None
    for parser in parsers {
      match parser.apply(st) {
        Value(value, after) => return Value(value, after)
        Starved(need) => return Starved(need)
        Problem(error, consumed) => {
          if consumed || st.limit_hit.val is Some(_) {
            return Problem(error, true)
          }
          best = match best {
            None => Some(error)
            Some(previous) => Some(previous.merge(error))
          }
        }
      }
    }
    match best {
      None =>
        Problem(
          { position: st.position(), got: None, want: [], notes: [], },
          false,
        )
      Some(error) => Problem(error, false)
    }
  })
}

///|
/// Tries a second parser when the first one fails without having read
/// anything.
///
/// This is the choice that makes a grammar out of alternatives. The refusals
/// of both branches are merged, so a reader sees every alternative that was
/// available at the place where the text stopped making sense.
pub fn[T] Parser::or(self : Parser[T], other : Parser[T]) -> Parser[T] {
  Parser::new(st => {
    match self.apply(st) {
      Value(value, after) => Value(value, after)
      Starved(need) => Starved(need)
      Problem(error, consumed) =>
        if consumed || st.limit_hit.val is Some(_) {
          Problem(error, true)
        } else {
          match other.apply(st) {
            Value(value, after) => Value(value, after)
            Starved(need) => Starved(need)
            Problem(other_error, other_consumed) =>
              if st.limit_hit.val is Some(_) {
                Problem(other_error, true)
              } else {
                Problem(error.merge(other_error), other_consumed)
              }
          }
        }
    }
  })
}
