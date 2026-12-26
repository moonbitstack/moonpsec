// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Runs a parser over the whole of `text` and returns its value.
///
/// Text left over is a refusal, the same as any other: a grammar that
/// describes one value describes the whole of a document, so `run` adds the
/// end of the text to it.
///
/// ```mbt check
/// test {
///   let digits = @moonpsec.satisfy(ch => ch >= '0' && ch <= '9').many()
///   assert_eq(@moonpsec.run(digits, "123").unwrap().length(), 3)
/// }
/// ```
pub fn[T] run(
  parser : Parser[T],
  text : StringView,
  tab~ : Int32 = 8,
) -> Result[T, Refused] {
  match parse(parser, text, tab~) {
    Ok((value, _)) => Ok(value)
    Err(error) => Err(error)
  }
}

///|
/// Runs a parser over the whole of `text` and returns its value with the
/// position it ended at, which is what a test of a line or a column wants.
///
/// ```mbt check
/// test {
///   let word = @moonpsec.satisfy(ch => ch != ' ').many()
///   let (value, end) = @moonpsec.parse(word, "hi").unwrap()
///   assert_eq(value.length(), 2)
///   assert_eq(end.line, 1)
///   assert_eq(end.column, 3)
/// }
/// ```
pub fn[T] parse(
  parser : Parser[T],
  text : StringView,
  tab~ : Int32 = 8,
) -> Result[(T, Position), Refused] {
  match run_at(parser, State::start(text, complete=true, tab~)) {
    Err(error) => Err(error)
    Ok((value, after)) =>
      match after.peek() {
        None => Ok((value, after.position()))
        Some(ch) =>
          Err({
            position: after.position(),
            got: Some(Item::Token(ch)),
            want: [Item::End],
            notes: [],
          })
      }
  }
}

///|
/// Runs a parser over `text` and returns its value with the text it did not
/// read.
pub fn[T] run_partial(
  parser : Parser[T],
  text : StringView,
  tab~ : Int32 = 8,
) -> Result[(T, StringView), Refused] {
  match run_at(parser, State::start(text, complete=true, tab~)) {
    Err(error) => Err(error)
    Ok((value, after)) => Ok((value, after.remaining()))
  }
}

///|
/// Runs a parser over `text` and returns its value with the position it
/// stopped at, whether or not it read everything.
///
/// ```mbt check
/// test {
///   let (_, place) = @moonpsec.run_position(@moonpsec.take(1), "\ta").unwrap()
///   assert_eq(place.column, 9)
/// }
/// ```
pub fn[T] run_position(
  parser : Parser[T],
  text : StringView,
  tab~ : Int32 = 8,
) -> Result[(T, Position), Refused] {
  match run_at(parser, State::start(text, complete=true, tab~)) {
    Err(error) => Err(error)
    Ok((value, after)) => Ok((value, after.position()))
  }
}

///|
/// Runs a parser over the whole of `text` using `@moonknob`-merged `ParseConfig`
/// limits, raising `ParseError::Exceeded` on depth/fuel exhaustion and
/// `ParseError::Refused` on syntax errors.
#callsite(autofill(loc))
pub fn[T] run_with(
  parser : Parser[T],
  text : StringView,
  config~ : ParseConfig = parse_config,
  max_depth? : Int32,
  fuel? : Int32,
  max_errors? : Int32,
  tab? : Int32,
  wins~ : @moonknob.Wins = Extra,
  clash~ : @moonknob.OnClash[ParseConfig] = Ignore,
  loc~ : SourceLoc,
) -> T raise ParseError {
  let (value, _) = parse_with(
    parser,
    text,
    config~,
    max_depth?,
    fuel?,
    max_errors?,
    tab?,
    wins~,
    clash~,
    loc~,
  )
  value
}

///|
/// Parses the whole of `text` using `@moonknob`-merged `ParseConfig` limits,
/// returning `(value, end_position)` or raising `ParseError`.
#callsite(autofill(loc))
pub fn[T] parse_with(
  parser : Parser[T],
  text : StringView,
  config~ : ParseConfig = parse_config,
  max_depth? : Int32,
  fuel? : Int32,
  max_errors? : Int32,
  tab? : Int32,
  wins~ : @moonknob.Wins = Extra,
  clash~ : @moonknob.OnClash[ParseConfig] = Ignore,
  loc~ : SourceLoc,
) -> (T, Position) raise ParseError {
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
  let init = State::with_config(text, complete=true, config=cfg)
  match run_at(parser, init) {
    Err(error) =>
      match init.limit_hit.val {
        Some(hit) =>
          raise ParseError::Exceeded(
            reason=hit.reason,
            position=hit.position,
            limit=hit.limit,
          )
        None => raise ParseError::Refused(error)
      }
    Ok((value, after)) =>
      match after.peek() {
        None => (value, after.position())
        Some(ch) =>
          raise ParseError::Refused({
            position: after.position(),
            got: Some(Item::Token(ch)),
            want: [Item::End],
            notes: [],
          })
      }
  }
}

///|
fn[T] run_at(parser : Parser[T], start : State) -> Result[(T, State), Refused] {
  match parser.apply(start) {
    Value(value, after) => Ok((value, after))
    Problem(error, _) => Err(error)
    Starved(_) =>
      Err({
        position: start.position(),
        got: None,
        want: [],
        notes: ["the parser wanted more text than was given"],
      })
  }
}
