// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Repeats a parser until it fails, collecting the values.
///
/// Stops as soon as a round reads nothing, so a parser that can succeed on
/// empty text ends the repetition instead of running forever.
pub fn[T] Parser::many(self : Parser[T]) -> Parser[Array[T]] {
  Parser::new(fn(st) {
    let values = []
    let mut at = st
    while true {
      match self.apply(at) {
        Value(value, after) =>
          if after.at == at.at {
            break
          } else {
            values.push(value)
            at = after
          }
        Problem(error, consumed) =>
          if consumed || at.limit_hit.val is Some(_) {
            return Problem(error, true)
          } else {
            break
          }
        Starved(need) => return Starved(need)
      }
    }
    Value(values, at)
  })
}

///|
/// Repeats a parser until it fails, and requires at least one round.
pub fn[T] Parser::many1(self : Parser[T]) -> Parser[Array[T]] {
  Parser::new(fn(st) {
    match self.apply(st) {
      Value(first, after) => {
        let values = [first]
        let mut at = after
        while true {
          match self.apply(at) {
            Value(value, next_st) =>
              if next_st.at == at.at {
                break
              } else {
                values.push(value)
                at = next_st
              }
            Problem(error, consumed) =>
              if consumed || at.limit_hit.val is Some(_) {
                return Problem(error, true)
              } else {
                break
              }
            Starved(need) => return Starved(need)
          }
        }
        Value(values, at)
      }
      Problem(error, consumed) => Problem(error, consumed)
      Starved(need) => Starved(need)
    }
  })
}

///|
/// Runs a parser without keeping its values, as often as it matches.
pub fn[T] Parser::skip_many(self : Parser[T]) -> Parser[Unit] {
  self.many().map(_ => ())
}

///|
/// Runs a parser without keeping its values, at least once.
pub fn[T] Parser::skip_many1(self : Parser[T]) -> Parser[Unit] {
  self.many1().map(_ => ())
}

///|
/// Runs a parser a fixed number of times.
pub fn[T] Parser::count(self : Parser[T], times : Int32) -> Parser[Array[T]] {
  Parser::new(fn(st) {
    let values = Array(capacity=times)
    let mut at = st
    for _ in 0..<times {
      match self.apply(at) {
        Value(value, after) => {
          values.push(value)
          at = after
        }
        Problem(error, consumed) => return Problem(error, consumed)
        Starved(need) => return Starved(need)
      }
    }
    Value(values, at)
  })
}

///|
/// Runs a parser as often as it matches, with `separator` between the values,
/// and keeps the values. Zero matches are allowed.
pub fn[T, S] Parser::sep_by(
  self : Parser[T],
  separator : Parser[S],
) -> Parser[Array[T]] {
  self.sep_by1(separator).or(pure([]))
}

///|
/// Like [`Parser::sep_by`], but requires at least one value.
pub fn[T, S] Parser::sep_by1(
  self : Parser[T],
  separator : Parser[S],
) -> Parser[Array[T]] {
  Parser::new(fn(st) {
    match self.apply(st) {
      Value(first, after) => {
        let values = [first]
        let mut at = after
        while true {
          match separator.apply(at) {
            Value(_, after_sep) =>
              match self.apply(after_sep) {
                Value(item, next_st) => {
                  values.push(item)
                  at = next_st
                }
                Problem(error, consumed) =>
                  return Problem(error, consumed || after_sep.at > st.at)
                Starved(need) => return Starved(need)
              }
            Problem(error, consumed) =>
              if consumed || at.limit_hit.val is Some(_) {
                return Problem(error, true)
              } else {
                break
              }
            Starved(need) => return Starved(need)
          }
        }
        Value(values, at)
      }
      Problem(error, consumed) => Problem(error, consumed)
      Starved(need) => Starved(need)
    }
  })
}

///|
/// Runs a parser as often as it matches, with `separator` after each value,
/// and keeps the values. Zero matches are allowed.
pub fn[T, S] Parser::sep_end_by(
  self : Parser[T],
  separator : Parser[S],
) -> Parser[Array[T]] {
  self.sep_end_by1(separator).or(pure([]))
}

///|
/// Like [`Parser::sep_end_by`], but requires at least one value.
pub fn[T, S] Parser::sep_end_by1(
  self : Parser[T],
  separator : Parser[S],
) -> Parser[Array[T]] {
  self.skip(separator).many1()
}

///|
/// Runs a parser between an opening and a closing parser, keeping its value.
pub fn[T, O, C] between(
  open : Parser[O],
  close : Parser[C],
  inner : Parser[T],
) -> Parser[T] {
  open.then(inner).skip(close)
}

///|
/// Runs a parser if it matches and produces nothing otherwise.
///
/// The difference from [`Parser::or`] with `pure(None)` is that a parser that
/// has already read something cannot be skipped: the failure still stands.
pub fn[T] Parser::optional(self : Parser[T]) -> Parser[T?] {
  Parser::new(st => {
    match self.apply(st) {
      Value(value, after) => Value(Some(value), after)
      Problem(error, consumed) =>
        if consumed || st.limit_hit.val is Some(_) {
          Problem(error, true)
        } else {
          Value(None, st)
        }
      Starved(need) => Starved(need)
    }
  })
}

///|
/// Runs a parser if it matches and produces `fallback` otherwise.
pub fn[T] Parser::or_else(self : Parser[T], fallback : T) -> Parser[T] {
  self
  .optional()
  .map(found => {
    match found {
      Some(value) => value
      None => fallback
    }
  })
}

///|
/// Folds a run of values separated by a left-associative operator.
///
/// `chain_left(number, plus)` reads `1+2+3` as `(1+2)+3`, which is what the
/// operator table ends up using for every left-associative operator.
pub fn[T] Parser::chain_left(
  self : Parser[T],
  operator : Parser[(T, T) -> T],
) -> Parser[T] {
  Parser::new(fn(st) {
    match self.apply(st) {
      Value(first, after) => {
        let mut value = first
        let mut at = after
        while true {
          match operator.apply(at) {
            Value(combine, after_op) =>
              match self.apply(after_op) {
                Value(right, after_right) => {
                  value = combine(value, right)
                  at = after_right
                }
                Problem(error, consumed) =>
                  return Problem(error, consumed || after_op.at > st.at)
                Starved(need) => return Starved(need)
              }
            Problem(error, consumed) =>
              if consumed || at.limit_hit.val is Some(_) {
                return Problem(error, true)
              } else {
                break
              }
            Starved(need) => return Starved(need)
          }
        }
        Value(value, at)
      }
      Problem(error, consumed) => Problem(error, consumed)
      Starved(need) => Starved(need)
    }
  })
}

///|
/// Folds a run of values separated by a right-associative operator, reading
/// `2^3^2` as `2^(3^2)`.
pub fn[T] Parser::chain_right(
  self : Parser[T],
  operator : Parser[(T, T) -> T],
) -> Parser[T] {
  Parser::new(fn(st) {
    match self.apply(st) {
      Value(first, after) => {
        let values = [first]
        let ops : Array[(T, T) -> T] = []
        let mut at = after
        while true {
          match operator.apply(at) {
            Value(combine, after_op) =>
              match self.apply(after_op) {
                Value(right, after_right) => {
                  ops.push(combine)
                  values.push(right)
                  at = after_right
                }
                Problem(error, consumed) =>
                  return Problem(error, consumed || after_op.at > st.at)
                Starved(need) => return Starved(need)
              }
            Problem(error, consumed) =>
              if consumed || at.limit_hit.val is Some(_) {
                return Problem(error, true)
              } else {
                break
              }
            Starved(need) => return Starved(need)
          }
        }
        let mut acc = values[values.length() - 1]
        let mut i = ops.length() - 1
        while i >= 0 {
          acc = ops[i](values[i], acc)
          i = i - 1
        }
        Value(acc, at)
      }
      Problem(error, consumed) => Problem(error, consumed)
      Starved(need) => Starved(need)
    }
  })
}

///|
/// Repeats a parser until `stop` matches, keeping what the parser produced and
/// discarding the stop.
pub fn[T, S] Parser::many_till(
  self : Parser[T],
  stop : Parser[S],
) -> Parser[Array[T]] {
  Parser::new(fn(st) {
    let values = []
    let mut at = st
    while true {
      match stop.apply(at) {
        Value(_, after) => return Value(values, after)
        Problem(error, consumed) =>
          if at.limit_hit.val is Some(_) {
            return Problem(error, true)
          } else if consumed {
            return Problem(
              {
                position: at.position(),
                got: Some(found(at)),
                want: [],
                notes: [],
              },
              true,
            )
          }
        Starved(need) => return Starved(need)
      }
      match self.apply(at) {
        Value(value, after) =>
          if after.at == at.at {
            return Problem(
              {
                position: at.position(),
                got: Some(found(at)),
                want: [],
                notes: [],
              },
              true,
            )
          } else {
            values.push(value)
            at = after
          }
        Problem(error, consumed) =>
          return Problem(error, consumed || error.position.at > st.at)
        Starved(need) => return Starved(need)
      }
    }
    Value(values, at)
  })
}
