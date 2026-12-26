// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Backtrackable context-sensitive parser `(State, Ctx) -> (Reply[T], Ctx)`.
struct CtxParser[Ctx, T] {
  run : (State, Ctx) -> (Reply[T], Ctx)
}

///|
/// Constructs a `CtxParser[Ctx, T]` from a state-and-context transition function.
pub fn[Ctx, T] CtxParser::new(
  run : (State, Ctx) -> (Reply[T], Ctx),
) -> CtxParser[Ctx, T] {
  { run, }
}

///|
/// Lifts a context-free `Parser[T]` into `CtxParser[Ctx, T]`.
pub fn[Ctx, T] CtxParser::lift(parser : Parser[T]) -> CtxParser[Ctx, T] {
  { run: fn(st, ctx) { (parser.apply(st), ctx) }, }
}

///|
/// Reads the current user context without consuming input.
pub fn[Ctx] CtxParser::get_ctx() -> CtxParser[Ctx, Ctx] {
  { run: fn(st, ctx) { (Value(ctx, st), ctx) }, }
}

///|
/// Replaces the current user context with `next`.
pub fn[Ctx] CtxParser::put_ctx(next : Ctx) -> CtxParser[Ctx, Unit] {
  { run: fn(st, _) { (Value((), st), next) }, }
}

///|
/// Updates the current user context using `f`.
pub fn[Ctx] CtxParser::modify_ctx(f : (Ctx) -> Ctx) -> CtxParser[Ctx, Unit] {
  { run: fn(st, ctx) { (Value((), st), f(ctx)) }, }
}

///|
/// Chains `self` with a context-aware parser produced by `f`.
pub fn[Ctx, T, U] CtxParser::and_then(
  self : CtxParser[Ctx, T],
  f : (T) -> CtxParser[Ctx, U],
) -> CtxParser[Ctx, U] {
  {
    run: fn(st, ctx) {
      let (reply, ctx1) = (self.run)(st, ctx)
      match reply {
        Value(v, st1) => (f(v).run)(st1, ctx1)
        Problem(r, committed) => (Problem(r, committed), ctx1)
        Starved(n) => (Starved(n), ctx1)
      }
    },
  }
}

///|
/// Maps the value produced by `self` while preserving context.
pub fn[Ctx, T, U] CtxParser::map(
  self : CtxParser[Ctx, T],
  f : (T) -> U,
) -> CtxParser[Ctx, U] {
  {
    run: fn(st, ctx) {
      let (reply, ctx1) = (self.run)(st, ctx)
      match reply {
        Value(v, st1) => (Value(f(v), st1), ctx1)
        Problem(r, committed) => (Problem(r, committed), ctx1)
        Starved(n) => (Starved(n), ctx1)
      }
    },
  }
}

///|
/// Ordered choice with full context rollback on uncommitted failure.
pub fn[Ctx, T] CtxParser::or(
  self : CtxParser[Ctx, T],
  other : CtxParser[Ctx, T],
) -> CtxParser[Ctx, T] {
  {
    run: fn(st, ctx) {
      let (reply, ctx1) = (self.run)(st, ctx)
      match reply {
        Value(_, _) | Starved(_) => (reply, ctx1)
        Problem(r1, committed) =>
          if committed {
            (Problem(r1, true), ctx1)
          } else {
            let (reply2, ctx2) = (other.run)(st, ctx)
            match reply2 {
              Problem(r2, c2) => (Problem(r1.merge(r2), c2), ctx2)
              _ => (reply2, ctx2)
            }
          }
      }
    },
  }
}

///|
/// Rolls back both input position and context if `self` fails.
pub fn[Ctx, T] CtxParser::attempt(
  self : CtxParser[Ctx, T],
) -> CtxParser[Ctx, T] {
  {
    run: fn(st, ctx) {
      let (reply, ctx1) = (self.run)(st, ctx)
      match reply {
        Problem(r, _) => (Problem(r, false), ctx)
        _ => (reply, ctx1)
      }
    },
  }
}

///|
/// Runs `self` on `text` starting from `init_ctx`, returning `(value, final_ctx)`.
pub fn[Ctx, T] CtxParser::run(
  self : CtxParser[Ctx, T],
  text : StringView,
  init_ctx : Ctx,
  tab~ : Int32 = 8,
) -> Result[(T, Ctx), Refused] {
  let st = State::start(text, complete=true, tab~)
  let (reply, ctx) = (self.run)(st, init_ctx)
  match reply {
    Value(v, _) => Ok((v, ctx))
    Problem(r, _) => Err(r)
    Starved(_) =>
      Err({ position: st.position(), got: Some(End), want: [], notes: [], })
  }
}

///|
/// Persistent/lexical `TypeScope` for C/C++ `typedef` vs identifier disambiguation.
struct TypeScope {
  scopes : Array[Array[String]]
}

///|
/// Creates an empty lexical `TypeScope` with one root frame.
pub fn TypeScope::new() -> TypeScope {
  { scopes: [[]], }
}

///|
/// Pushes a nested lexical scope frame onto `self`.
pub fn TypeScope::push_scope(self : TypeScope) -> TypeScope {
  let next = self.scopes.copy()
  next.push([])
  { scopes: next, }
}

///|
/// Pops the innermost lexical scope frame from `self`.
pub fn TypeScope::pop_scope(self : TypeScope) -> TypeScope {
  if self.scopes.length() <= 1 {
    return self
  }
  let next = self.scopes.copy()
  let _ = next.pop()
  { scopes: next, }
}

///|
/// Registers `name` as a type identifier in the innermost lexical scope.
pub fn TypeScope::define_type(self : TypeScope, name : String) -> TypeScope {
  let next = self.scopes.copy()
  let top = next[next.length() - 1].copy()
  top.push(name)
  next[next.length() - 1] = top
  { scopes: next, }
}

///|
/// Returns whether `name` is declared as a type in any enclosing scope.
pub fn TypeScope::is_type(self : TypeScope, name : String) -> Bool {
  let mut i = self.scopes.length() - 1
  while i >= 0 {
    if self.scopes[i].contains(name) {
      return true
    }
    i = i - 1
  }
  false
}

///|
/// Python/Haskell/YAML offside indentation stack.
struct IndentLayout {
  stack : Array[Int32]
}

///|
/// Creates an `IndentLayout` stack initialized at column `base`.
pub fn IndentLayout::new(base~ : Int32 = 1) -> IndentLayout {
  { stack: [base], }
}

///|
/// Returns the active indentation column at the top of the stack.
pub fn IndentLayout::current(self : IndentLayout) -> Int32 {
  self.stack[self.stack.length() - 1]
}

///|
/// Pushes a strictly deeper indentation column `col`, or returns `None`.
pub fn IndentLayout::push(self : IndentLayout, col : Int32) -> IndentLayout? {
  if col <= self.current() {
    None
  } else {
    let next = self.stack.copy()
    next.push(col)
    Some({ stack: next, })
  }
}

///|
/// Dedents the stack back to exact column `col`, returning `(layout, dedents)`.
pub fn IndentLayout::pop_to(
  self : IndentLayout,
  col : Int32,
) -> (IndentLayout, Int32)? {
  let next = self.stack.copy()
  let mut dedents : Int32 = 0
  while next.length() > 1 && next[next.length() - 1] > col {
    let _ = next.pop()
    dedents = dedents + 1
  }
  if next[next.length() - 1] != col {
    None
  } else {
    Some(({ stack: next, }, dedents))
  }
}

///|
/// Runtime-extensible operator precedence table (Haskell/Lean/Coq style).
struct DynamicOpTable[T] {
  levels : Array[(Int32, Array[Operator[T]])]
}

///|
/// Creates an empty runtime-extensible `DynamicOpTable[T]`.
pub fn[T] DynamicOpTable::new() -> DynamicOpTable[T] {
  { levels: [], }
}

///|
/// Registers `op` at numeric precedence `prec` (higher binds tighter).
pub fn[T] DynamicOpTable::register(
  self : DynamicOpTable[T],
  prec : Int32,
  op : Operator[T],
) -> Unit {
  for i in 0..<self.levels.length() {
    if self.levels[i].0 == prec {
      self.levels[i].1.push(op)
      return
    }
  }
  self.levels.push((prec, [op]))
  self.levels.sort_by(fn(a, b) { b.0.compare(a.0) })
}

///|
/// Compiles the registered precedence levels into an expression `Parser[T]`.
pub fn[T] DynamicOpTable::build(
  self : DynamicOpTable[T],
  atom : Parser[T],
) -> Parser[T] {
  let table : Array[Array[Operator[T]]] = []
  for lvl in self.levels {
    table.push(lvl.1)
  }
  make_expr_parser(atom, table)
}
