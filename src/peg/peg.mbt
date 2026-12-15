// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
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
pub(open) trait CustomRule {
  fn parse(Self, StringView, Int32) -> (String, Int32)?
}

///|
pub struct Grammar {
  rules : Map[String, PegExpr]
  customs : Map[String, &CustomRule]
}

///|
pub fn Grammar::new() -> Grammar {
  { rules: Map([]), customs: Map([]), }
}

///|
pub fn Grammar::add_rule(self : Grammar, name : String, expr : PegExpr) -> Unit {
  self.rules[name] = expr
}

///|
pub fn Grammar::register_custom(
  self : Grammar,
  name : String,
  rule : &CustomRule,
) -> Unit {
  self.customs[name] = rule
}

///|
priv enum PegEv {
  Enter(String)
  Tok(String, String)
  Exit
}

///|
priv enum MemoEntry {
  Seed(Int32, Array[PegEv])
  Fail
  LeftRec(Int32, Array[PegEv]?, Bool) // (last_end, best_evs, involved)
}

///|
priv struct EvalCtx {
  g : Grammar
  input : String
  memo : Map[String, MemoEntry]
  lr_stack : Array[String]
  mut furthest_pos : Int32
  mut furthest_want : String
}

///|
fn EvalCtx::record_fail(self : EvalCtx, pos : Int32, want : String) -> Unit {
  if pos >= self.furthest_pos {
    self.furthest_pos = pos
    self.furthest_want = want
  }
}

///|
fn char_at(s : String, i : Int32) -> Char {
  s.unsafe_get(i).to_int().unsafe_to_char()
}

///|
priv enum EvalRes {
  Matched(Int32, Array[PegEv])
  NoMatch(Bool) // true if cut was crossed
}

///|
fn eval_expr(
  ctx : EvalCtx,
  expr : PegExpr,
  pos : Int32,
  silent : Bool,
) -> EvalRes {
  match expr {
    Cut => Matched(pos, [])
    Atomic(inner) =>
      match eval_expr(ctx, inner, pos, true) {
        Matched(end_pos, _) =>
          if silent {
            Matched(end_pos, [])
          } else {
            let txt = ctx.input.clamped_view(start=pos, end=end_pos).to_owned()
            Matched(end_pos, [Tok("Token", txt)])
          }
        NoMatch(cut) => NoMatch(cut)
      }
    Silent(inner) =>
      match eval_expr(ctx, inner, pos, true) {
        Matched(end_pos, _) => Matched(end_pos, [])
        NoMatch(cut) => NoMatch(cut)
      }
    Lit(lit) => {
      if pos + lit.length() > ctx.input.length() {
        ctx.record_fail(pos, "\"\{lit}\"")
        return NoMatch(false)
      }
      for i in 0..<lit.length() {
        if ctx.input.unsafe_get(pos + i) != lit.unsafe_get(i) {
          ctx.record_fail(pos, "\"\{lit}\"")
          return NoMatch(false)
        }
      }
      let evs = if silent || lit.is_empty() { [] } else { [Tok("Lit", lit)] }
      Matched(pos + lit.length(), evs)
    }
    Range(lo, hi) => {
      if pos >= ctx.input.length() {
        ctx.record_fail(pos, "'\{lo}'..'\{hi}'")
        return NoMatch(false)
      }
      let c = char_at(ctx.input, pos)
      if c >= lo && c <= hi {
        let evs = if silent {
          []
        } else {
          [
            Tok(
              "Char",
              ctx.input.clamped_view(start=pos, end=pos + 1).to_owned(),
            ),
          ]
        }
        Matched(pos + 1, evs)
      } else {
        ctx.record_fail(pos, "'\{lo}'..'\{hi}'")
        NoMatch(false)
      }
    }
    Any =>
      if pos < ctx.input.length() {
        let evs = if silent {
          []
        } else {
          [
            Tok(
              "Any",
              ctx.input.clamped_view(start=pos, end=pos + 1).to_owned(),
            ),
          ]
        }
        Matched(pos + 1, evs)
      } else {
        ctx.record_fail(pos, "ANY")
        NoMatch(false)
      }
    Seq(items) => {
      let mut cur = pos
      let evs : Array[PegEv] = []
      let mut crossed_cut = false
      for item in items {
        if item is Cut {
          crossed_cut = true
          continue
        }
        match eval_expr(ctx, item, cur, silent) {
          NoMatch(inner_cut) => {
            if crossed_cut || inner_cut {
              return NoMatch(true)
            }
            return NoMatch(false)
          }
          Matched(next_pos, ch) => {
            cur = next_pos
            for ev in ch {
              evs.push(ev)
            }
          }
        }
      }
      Matched(cur, evs)
    }
    Choice(alts) => {
      for alt in alts {
        match eval_expr(ctx, alt, pos, silent) {
          Matched(end_pos, evs) => return Matched(end_pos, evs)
          NoMatch(cut) => if cut { return NoMatch(true) }
        }
      }
      NoMatch(false)
    }
    Star(inner) => {
      let mut cur = pos
      let evs : Array[PegEv] = []
      while true {
        match eval_expr(ctx, inner, cur, silent) {
          NoMatch(cut) => {
            if cut {
              return NoMatch(true)
            }
            break
          }
          Matched(next_pos, ch) => {
            if next_pos == cur {
              break
            }
            cur = next_pos
            for ev in ch {
              evs.push(ev)
            }
          }
        }
      }
      Matched(cur, evs)
    }
    Plus(inner) =>
      match eval_expr(ctx, inner, pos, silent) {
        NoMatch(cut) => NoMatch(cut)
        Matched(first_end, first_ch) => {
          let evs : Array[PegEv] = []
          for ev in first_ch {
            evs.push(ev)
          }
          match eval_expr(ctx, Star(inner), first_end, silent) {
            Matched(end_pos, rest_ch) => {
              for ev in rest_ch {
                evs.push(ev)
              }
              Matched(end_pos, evs)
            }
            NoMatch(cut) =>
              if cut {
                NoMatch(true)
              } else {
                Matched(first_end, evs)
              }
          }
        }
      }
    Opt(inner) =>
      match eval_expr(ctx, inner, pos, silent) {
        Matched(end_pos, evs) => Matched(end_pos, evs)
        NoMatch(cut) => if cut { NoMatch(true) } else { Matched(pos, []) }
      }
    AndPred(inner) =>
      match eval_expr(ctx, inner, pos, true) {
        Matched(_, _) => Matched(pos, [])
        NoMatch(_) => NoMatch(false)
      }
    NotPred(inner) =>
      match eval_expr(ctx, inner, pos, true) {
        Matched(_, _) => NoMatch(false)
        NoMatch(_) => Matched(pos, [])
      }
    Ref(name) => eval_rule(ctx, name, pos, silent)
    Custom(cname) =>
      match ctx.g.customs.get(cname) {
        None => {
          ctx.record_fail(pos, "@\{cname}")
          NoMatch(false)
        }
        Some(custom) =>
          match custom.parse(ctx.input[:], pos) {
            None => {
              ctx.record_fail(pos, "@\{cname}")
              NoMatch(false)
            }
            Some((matched, next_pos)) => {
              let evs = if silent { [] } else { [Tok("@" + cname, matched)] }
              Matched(next_pos, evs)
            }
          }
      }
  }
}

///|
/// Warth et al. (2008) Packrat left-recursion evaluation with seed growing.
fn eval_rule(
  ctx : EvalCtx,
  name : String,
  pos : Int32,
  silent : Bool,
) -> EvalRes {
  let mkey = name + "@" + pos.to_string()
  match ctx.memo.get(mkey) {
    Some(Seed(end_pos, evs)) =>
      return Matched(end_pos, if silent { [] } else { evs })
    Some(Fail) => return NoMatch(false)
    Some(LeftRec(last_end, best_evs, _)) => {
      // Mark all active rules in the cycle as involved in left recursion.
      ctx.memo[mkey] = LeftRec(last_end, best_evs, true)
      match best_evs {
        Some(evs) => return Matched(last_end, if silent { [] } else { evs })
        None => return NoMatch(false)
      }
    }
    None => ()
  }

  let rule_expr = match ctx.g.rules.get(name) {
    Some(e) => e
    None => {
      ctx.record_fail(pos, name)
      return NoMatch(false)
    }
  }

  ctx.memo[mkey] = LeftRec(-1, None, false)
  ctx.lr_stack.push(name)
  let first_res = eval_expr(ctx, rule_expr, pos, false)
  let _ = ctx.lr_stack.pop()

  let involved = match ctx.memo.get(mkey) {
    Some(LeftRec(_, _, inv)) => inv
    _ => false
  }

  if !involved {
    match first_res {
      NoMatch(cut) => {
        ctx.memo[mkey] = Fail
        return NoMatch(cut)
      }
      Matched(end_pos, inner_evs) => {
        let wrapped : Array[PegEv] = [Enter(name)]
        for ev in inner_evs {
          wrapped.push(ev)
        }
        wrapped.push(Exit)
        ctx.memo[mkey] = Seed(end_pos, wrapped)
        return Matched(end_pos, if silent { [] } else { wrapped })
      }
    }
  }

  // Left-recursive seed growing until fixpoint.
  match first_res {
    NoMatch(cut) => {
      ctx.memo[mkey] = Fail
      NoMatch(cut)
    }
    Matched(first_end, first_evs) => {
      let mut best_end = first_end
      let mut best_evs : Array[PegEv] = [Enter(name)]
      for ev in first_evs {
        best_evs.push(ev)
      }
      best_evs.push(Exit)
      ctx.memo[mkey] = LeftRec(best_end, Some(best_evs), true)

      while true {
        // Evict stale memo entries at `pos` for rules involved in this growth pass
        // except `mkey` itself so indirect left recursion re-evaluates against the new seed.
        let stale_keys : Array[String] = []
        let suffix = "@" + pos.to_string()
        for k, v in ctx.memo {
          if k != mkey && k.has_suffix(suffix) && !(v is LeftRec(_, _, _)) {
            stale_keys.push(k)
          }
        }
        for k in stale_keys {
          let _ = ctx.memo.remove(k)
        }

        match eval_expr(ctx, rule_expr, pos, false) {
          Matched(next_end, next_inner) if next_end > best_end => {
            best_end = next_end
            let wrapped : Array[PegEv] = [Enter(name)]
            for ev in next_inner {
              wrapped.push(ev)
            }
            wrapped.push(Exit)
            best_evs = wrapped
            ctx.memo[mkey] = LeftRec(best_end, Some(best_evs), true)
          }
          _ => break
        }
      }
      ctx.memo[mkey] = Seed(best_end, best_evs)
      Matched(best_end, if silent { [] } else { best_evs })
    }
  }
}

///|
fn replay_events(evs : Array[PegEv], sink : @psec.TreeSink[String]) -> Unit {
  for ev in evs {
    match ev {
      Enter(name) => sink.start_node(name)
      Tok(kind, txt) => sink.token(kind, txt)
      Exit => sink.finish_node()
    }
  }
}

///|
/// Streams PEG events into any `@psec.TreeSink[String]` (`CstSink`, `ValidateSink`,
/// `AstSink`), returning any diagnostics encountered.
pub fn Grammar::parse_into(
  self : Grammar,
  rule : String,
  input : StringView,
  sink : @psec.TreeSink[String],
  file~ : @psec.FileId = { id: 0, },
) -> Array[@psec.Diagnostic] {
  let s = input.to_owned()
  let ctx : EvalCtx = {
    g: self,
    input: s,
    memo: Map([]),
    lr_stack: [],
    furthest_pos: 0,
    furthest_want: rule,
  }
  match eval_rule(ctx, rule, 0, false) {
    Matched(_, evs) => {
      replay_events(evs, sink)
      []
    }
    NoMatch(_) => {
      let end_off = if ctx.furthest_pos < s.length() {
        ctx.furthest_pos + 1
      } else {
        ctx.furthest_pos
      }
      let span = @psec.Span::new(file, ctx.furthest_pos, end_off)
      let diag = @psec.Diagnostic::error(
        "expected \{ctx.furthest_want}",
        code="P0001",
      ).with_label(span, "expected \{ctx.furthest_want}")
      sink.error(diag.message, span.start, span.end)
      [diag]
    }
  }
}

///|
/// Parses `input` starting at `rule` into a lossless `@cst.SyntaxNode[String]`
/// wrapped in `@psec.ParseOutput`.
pub fn Grammar::parse(
  self : Grammar,
  rule : String,
  input : StringView,
  file~ : @psec.FileId = { id: 0, },
) -> @psec.ParseOutput[@cst.SyntaxNode[String]] {
  let cst_sink = @cst.CstSink::new()
  let diagnostics = self.parse_into(rule, input, cst_sink.as_sink(), file~)
  { value: cst_sink.finish(), diagnostics, }
}

///|
/// Zero-allocation validation using `@psec.ValidateSink[String]`.
pub fn Grammar::validate(
  self : Grammar,
  rule : String,
  input : StringView,
  file~ : @psec.FileId = { id: 0, },
) -> Bool {
  let vsink : @psec.ValidateSink[String] = @psec.ValidateSink::new()
  let diags = self.parse_into(rule, input, vsink.as_sink(), file~)
  diags.is_empty() && vsink.is_valid()
}

///|
priv struct DslParser {
  src : String
  mut pos : Int32
  file : @psec.FileId
}

///|
fn DslParser::err(self : DslParser, msg : String) -> @psec.Diagnostic {
  let span = @psec.Span::new(self.file, self.pos, self.pos + 1)
  @psec.Diagnostic::error(msg, code="P0002").with_label(span, msg)
}

///|
fn DslParser::skip_ws(self : DslParser) -> Unit {
  while self.pos < self.src.length() {
    let c = char_at(self.src, self.pos)
    if c == ' ' || c == '\t' || c == '\n' || c == '\r' {
      self.pos += 1
    } else if c == '/' &&
      self.pos + 1 < self.src.length() &&
      char_at(self.src, self.pos + 1) == '/' {
      while self.pos < self.src.length() && char_at(self.src, self.pos) != '\n' {
        self.pos += 1
      }
    } else {
      break
    }
  }
}

///|
fn is_ident_char(c : Char) -> Bool {
  (c >= 'a' && c <= 'z') ||
  (c >= 'A' && c <= 'Z') ||
  (c >= '0' && c <= '9') ||
  c == '_'
}

///|
fn DslParser::take_ident(self : DslParser) -> String {
  self.skip_ws()
  let start = self.pos
  while self.pos < self.src.length() &&
        is_ident_char(char_at(self.src, self.pos)) {
    self.pos += 1
  }
  self.src.clamped_view(start~, end=self.pos).to_owned()
}

///|
fn DslParser::parse_choice(
  self : DslParser,
) -> Result[PegExpr, @psec.Diagnostic] {
  let first = match self.parse_seq() {
    Ok(e) => e
    Err(err) => return Err(err)
  }
  let alts : Array[PegExpr] = [first]
  while true {
    self.skip_ws()
    if self.pos < self.src.length() && char_at(self.src, self.pos) == '|' {
      self.pos += 1
      match self.parse_seq() {
        Ok(e) => alts.push(e)
        Err(err) => return Err(err)
      }
    } else {
      break
    }
  }
  if alts.length() == 1 {
    Ok(alts[0])
  } else {
    Ok(Choice(alts))
  }
}

///|
fn DslParser::parse_seq(self : DslParser) -> Result[PegExpr, @psec.Diagnostic] {
  let first = match self.parse_prefix() {
    Ok(e) => e
    Err(err) => return Err(err)
  }
  let items : Array[PegExpr] = [first]
  while true {
    self.skip_ws()
    if self.pos < self.src.length() && char_at(self.src, self.pos) == '~' {
      self.pos += 1
      match self.parse_prefix() {
        Ok(e) => items.push(e)
        Err(err) => return Err(err)
      }
    } else {
      break
    }
  }
  if items.length() == 1 {
    Ok(items[0])
  } else {
    Ok(Seq(items))
  }
}

///|
fn DslParser::parse_prefix(
  self : DslParser,
) -> Result[PegExpr, @psec.Diagnostic] {
  self.skip_ws()
  if self.pos < self.src.length() {
    let c = char_at(self.src, self.pos)
    if c == '&' {
      self.pos += 1
      return match self.parse_postfix() {
        Ok(e) => Ok(AndPred(e))
        Err(err) => Err(err)
      }
    }
    if c == '!' {
      self.pos += 1
      return match self.parse_postfix() {
        Ok(e) => Ok(NotPred(e))
        Err(err) => Err(err)
      }
    }
  }
  self.parse_postfix()
}

///|
fn DslParser::parse_postfix(
  self : DslParser,
) -> Result[PegExpr, @psec.Diagnostic] {
  let mut expr = match self.parse_atom() {
    Ok(e) => e
    Err(err) => return Err(err)
  }
  while true {
    self.skip_ws()
    if self.pos >= self.src.length() {
      break
    }
    let c = char_at(self.src, self.pos)
    if c == '*' {
      self.pos += 1
      expr = Star(expr)
    } else if c == '+' {
      self.pos += 1
      expr = Plus(expr)
    } else if c == '?' {
      self.pos += 1
      expr = Opt(expr)
    } else {
      break
    }
  }
  Ok(expr)
}

///|
fn DslParser::parse_atom(self : DslParser) -> Result[PegExpr, @psec.Diagnostic] {
  self.skip_ws()
  if self.pos >= self.src.length() {
    return Err(self.err("Unexpected end of PEG grammar"))
  }
  let c = char_at(self.src, self.pos)
  if c == '^' {
    self.pos += 1
    return Ok(Cut)
  }
  if c == '(' {
    self.pos += 1
    let inner = match self.parse_choice() {
      Ok(e) => e
      Err(err) => return Err(err)
    }
    self.skip_ws()
    if self.pos >= self.src.length() || char_at(self.src, self.pos) != ')' {
      return Err(self.err("Expected ')'"))
    }
    self.pos += 1
    return Ok(inner)
  }
  if c == '"' {
    self.pos += 1
    let buf = StringBuilder()
    while self.pos < self.src.length() && char_at(self.src, self.pos) != '"' {
      buf.write_char(char_at(self.src, self.pos))
      self.pos += 1
    }
    if self.pos >= self.src.length() {
      return Err(self.err("Unterminated string literal"))
    }
    self.pos += 1
    return Ok(Lit(buf.to_string()))
  }
  if c == '\'' {
    if self.pos + 2 >= self.src.length() ||
      char_at(self.src, self.pos + 2) != '\'' {
      return Err(self.err("Invalid character literal or range"))
    }
    if self.pos + 7 < self.src.length() &&
      char_at(self.src, self.pos + 3) == '.' &&
      char_at(self.src, self.pos + 4) == '.' &&
      char_at(self.src, self.pos + 5) == '\'' &&
      char_at(self.src, self.pos + 7) == '\'' {
      let lo = char_at(self.src, self.pos + 1)
      let hi = char_at(self.src, self.pos + 6)
      self.pos += 8
      return Ok(Range(lo, hi))
    }
    let ch = char_at(self.src, self.pos + 1)
    self.pos += 3
    return Ok(Range(ch, ch))
  }
  if c == '@' {
    self.pos += 1
    self.skip_ws()
    if self.pos < self.src.length() && char_at(self.src, self.pos) == '(' {
      self.pos += 1
      let inner = match self.parse_choice() {
        Ok(e) => e
        Err(err) => return Err(err)
      }
      self.skip_ws()
      if self.pos >= self.src.length() || char_at(self.src, self.pos) != ')' {
        return Err(self.err("Expected ')' after atomic '@(...)'"))
      }
      self.pos += 1
      return Ok(Atomic(inner))
    }
    let cname = self.take_ident()
    if cname.is_empty() {
      return Err(self.err("Expected custom rule name after '@'"))
    }
    return Ok(Custom(cname))
  }
  if c == '_' &&
    self.pos + 1 < self.src.length() &&
    char_at(self.src, self.pos + 1) == '(' {
    self.pos += 2
    let inner = match self.parse_choice() {
      Ok(e) => e
      Err(err) => return Err(err)
    }
    self.skip_ws()
    if self.pos >= self.src.length() || char_at(self.src, self.pos) != ')' {
      return Err(self.err("Expected ')' after silent '_(...)'"))
    }
    self.pos += 1
    return Ok(Silent(inner))
  }
  let ident = self.take_ident()
  if ident.is_empty() {
    return Err(
      self.err("Unexpected token in PEG grammar at " + self.pos.to_string()),
    )
  }
  if ident == "ANY" {
    return Ok(Any)
  }
  Ok(Ref(ident))
}

///|
/// Parses a `pest`-style PEG grammar (`rule = { expr }`) supporting `^` (cut),
/// `@(...)` (atomic), `_(...)` (silent), and Warth left-recursion.
pub fn parse_grammar(
  dsl : StringView,
  file~ : @psec.FileId = { id: 0, },
) -> Result[Grammar, @psec.Diagnostic] {
  let p : DslParser = { src: dsl.to_owned(), pos: 0, file, }
  let g = Grammar::new()
  while true {
    p.skip_ws()
    if p.pos >= p.src.length() {
      break
    }
    let name = p.take_ident()
    if name.is_empty() {
      return Err(p.err("Expected rule name at " + p.pos.to_string()))
    }
    p.skip_ws()
    if p.pos >= p.src.length() || char_at(p.src, p.pos) != '=' {
      return Err(p.err("Expected '=' after rule '" + name + "'"))
    }
    p.pos += 1
    p.skip_ws()
    if p.pos >= p.src.length() || char_at(p.src, p.pos) != '{' {
      return Err(p.err("Expected '{' for rule '" + name + "'"))
    }
    p.pos += 1
    let expr = match p.parse_choice() {
      Ok(e) => e
      Err(err) => return Err(err)
    }
    p.skip_ws()
    if p.pos >= p.src.length() || char_at(p.src, p.pos) != '}' {
      return Err(p.err("Expected '}' after rule '" + name + "'"))
    }
    p.pos += 1
    g.add_rule(name, expr)
  }
  Ok(g)
}
