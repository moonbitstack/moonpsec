// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
priv enum MemoEntry {
  Seed(Int32, Array[PegEv])
  Fail
  LeftRec(Int32, Array[PegEv]?, Bool)
}

///|
priv struct EvalCtx {
  g : Grammar
  input : String
  rule_names : Array[String]
  rule_exprs : Array[FastExpr]
  memo_by_pos : Array[Map[Int32, MemoEntry]]
  mut live_memo : Int32
  mut peak_memo : Int32
  mut evictions : Int32
  mut evicted_until : Int32
  mut pred_depth : Int32
  mut lr_depth : Int32
  mut depth : Int32
  max_depth : Int32
  mut steps : Int32
  fuel : Int32
  mut limit_reason : String?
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
fn EvalCtx::memo_put(
  self : EvalCtx,
  pos : Int32,
  rule_id : Int32,
  entry : MemoEntry,
) -> Unit {
  let bucket = self.memo_by_pos[pos]
  if !bucket.contains(rule_id) {
    self.live_memo = self.live_memo + 1
    if self.live_memo > self.peak_memo {
      self.peak_memo = self.live_memo
    }
  }
  bucket[rule_id] = entry
}

///|
fn EvalCtx::evict_prefix(self : EvalCtx, up_to : Int32) -> Unit {
  if self.pred_depth > 0 || self.lr_depth > 0 {
    return
  }
  let target = if up_to > self.input.length() {
    self.input.length()
  } else {
    up_to
  }
  let mut new_floor = self.evicted_until
  let mut floor_open = true
  for p in self.evicted_until..<target {
    let bucket = self.memo_by_pos[p]
    let to_drop : Array[Int32] = []
    for k, v in bucket {
      if !(v is LeftRec(_, _, _)) {
        to_drop.push(k)
      }
    }
    for k in to_drop {
      let _ = bucket.remove(k)
      self.evictions = self.evictions + 1
      self.live_memo = self.live_memo - 1
    }
    if floor_open && bucket.is_empty() {
      new_floor = p + 1
    } else {
      floor_open = false
    }
  }
  self.evicted_until = new_floor
}

///|
fn EvalCtx::tick(self : EvalCtx, pos : Int32) -> Bool {
  if self.limit_reason is Some(_) {
    return false
  }
  if self.steps >= self.fuel {
    self.limit_reason = Some("fuel exhausted (limit=\{self.fuel})")
    self.furthest_pos = pos
    return false
  }
  self.steps = self.steps + 1
  true
}

///|
/// Warth et al. (2008) Packrat left-recursion evaluation with integer
/// `(rule_id, offset)` memo slots and cut-driven prefix eviction.
fn eval_rule(
  ctx : EvalCtx,
  rule_id : Int32,
  pos : Int32,
  silent : Bool,
) -> EvalRes {
  if !ctx.tick(pos) {
    return NoMatch(true)
  }
  if ctx.depth >= ctx.max_depth {
    ctx.limit_reason = Some("max_depth exceeded (limit=\{ctx.max_depth})")
    ctx.furthest_pos = pos
    return NoMatch(true)
  }
  let name = ctx.rule_names[rule_id]
  match ctx.memo_by_pos[pos].get(rule_id) {
    Some(Seed(end_pos, evs)) =>
      return Matched(end_pos, if silent { [] } else { evs })
    Some(Fail) => return NoMatch(false)
    Some(LeftRec(last_end, best_evs, _)) => {
      ctx.memo_put(pos, rule_id, LeftRec(last_end, best_evs, true))
      match best_evs {
        Some(evs) => return Matched(last_end, if silent { [] } else { evs })
        None => return NoMatch(false)
      }
    }
    None => ()
  }

  let rule_expr = ctx.rule_exprs[rule_id]
  ctx.memo_put(pos, rule_id, LeftRec(-1, None, false))
  ctx.depth = ctx.depth + 1
  let first_res = eval_expr(ctx, rule_expr, pos, false)
  ctx.depth = ctx.depth - 1

  let involved = match ctx.memo_by_pos[pos].get(rule_id) {
    Some(LeftRec(_, _, inv)) => inv
    _ => false
  }

  if !involved {
    match first_res {
      NoMatch(cut) => {
        ctx.memo_put(pos, rule_id, Fail)
        return NoMatch(cut)
      }
      Matched(end_pos, inner_evs) => {
        let wrapped : Array[PegEv] = [Enter(name)]
        for ev in inner_evs {
          wrapped.push(ev)
        }
        wrapped.push(Exit)
        ctx.memo_put(pos, rule_id, Seed(end_pos, wrapped))
        return Matched(end_pos, if silent { [] } else { wrapped })
      }
    }
  }

  match first_res {
    NoMatch(cut) => {
      ctx.memo_put(pos, rule_id, Fail)
      NoMatch(cut)
    }
    Matched(first_end, first_evs) => {
      let mut best_end = first_end
      let mut best_evs : Array[PegEv] = [Enter(name)]
      for ev in first_evs {
        best_evs.push(ev)
      }
      best_evs.push(Exit)
      ctx.memo_put(pos, rule_id, LeftRec(best_end, Some(best_evs), true))

      ctx.depth = ctx.depth + 1
      ctx.lr_depth = ctx.lr_depth + 1
      while true {
        let stale : Array[Int32] = []
        for k, v in ctx.memo_by_pos[pos] {
          if k != rule_id && !(v is LeftRec(_, _, _)) {
            stale.push(k)
          }
        }
        for k in stale {
          let _ = ctx.memo_by_pos[pos].remove(k)
          ctx.live_memo = ctx.live_memo - 1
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
            ctx.memo_put(pos, rule_id, LeftRec(best_end, Some(best_evs), true))
          }
          _ => break
        }
      }
      ctx.lr_depth = ctx.lr_depth - 1
      ctx.depth = ctx.depth - 1
      ctx.memo_put(pos, rule_id, Seed(best_end, best_evs))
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
fn Grammar::run_packrat(
  self : Grammar,
  rule : String,
  input : StringView,
  sink : @psec.TreeSink[String],
  file : @psec.FileId,
  config : @psec.ParseConfig,
) -> (Array[@psec.Diagnostic], PegStats) {
  let s = input.to_owned()
  let rule_names : Array[String] = []
  let rule_ids : Map[String, Int32] = Map([])
  for name, _ in self.rules {
    let id = rule_names.length()
    rule_names.push(name)
    rule_ids[name] = id
  }
  let rule_exprs : Array[FastExpr] = []
  for name in rule_names {
    rule_exprs.push(compile_fast(self.rules[name], rule_ids))
  }
  let memo_by_pos : Array[Map[Int32, MemoEntry]] = []
  for _ in 0..<=s.length() {
    memo_by_pos.push(Map([]))
  }
  let ctx : EvalCtx = {
    g: self,
    input: s,
    rule_names,
    rule_exprs,
    memo_by_pos,
    live_memo: 0,
    peak_memo: 0,
    evictions: 0,
    evicted_until: 0,
    pred_depth: 0,
    lr_depth: 0,
    depth: 0,
    max_depth: config.max_depth,
    steps: 0,
    fuel: config.fuel,
    limit_reason: None,
    furthest_pos: 0,
    furthest_want: rule,
  }
  let diags : Array[@psec.Diagnostic] = match rule_ids.get(rule) {
    None => {
      let span = @psec.Span::new(file, 0, 0)
      let diag = @psec.Diagnostic::error(
        "unknown PEG rule '\{rule}'",
        code="P0001",
      ).with_label(span, "unknown rule")
      sink.error(diag.message, span.start, span.end)
      [diag]
    }
    Some(rid) =>
      match eval_rule(ctx, rid, 0, false) {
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
          let diag = match ctx.limit_reason {
            Some(reason) =>
              @psec.Diagnostic::error("limit exceeded: \{reason}", code="P0003")
              .with_label(span, "limit exceeded")
              .with_note("limit exceeded: \{reason}")
            None =>
              @psec.Diagnostic::error(
                "expected \{ctx.furthest_want}",
                code="P0001",
              ).with_label(span, "expected \{ctx.furthest_want}")
          }
          sink.error(diag.message, span.start, span.end)
          [diag]
        }
      }
  }
  let stats : PegStats = {
    memo_entries: ctx.live_memo,
    memo_evictions: ctx.evictions,
    peak_memo_entries: ctx.peak_memo,
    steps: ctx.steps,
  }
  (diags, stats)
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
  self.run_packrat(rule, input, sink, file, @psec.parse_config).0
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
/// Parses `input` under `@psec.ParseConfig` `fuel`/`max_depth` limits and
/// returns both the `ParseOutput` and Packrat memoization telemetry.
pub fn Grammar::parse_with(
  self : Grammar,
  rule : String,
  input : StringView,
  config~ : @psec.ParseConfig = @psec.parse_config,
  max_depth? : Int32,
  fuel? : Int32,
  file~ : @psec.FileId = { id: 0, },
) -> (@psec.ParseOutput[@cst.SyntaxNode[String]], PegStats) {
  let cfg = @psec.resolve_parse_config(config~, max_depth?, fuel?)
  let cst_sink = @cst.CstSink::new()
  let (diagnostics, stats) = self.run_packrat(
    rule,
    input,
    cst_sink.as_sink(),
    file,
    cfg,
  )
  ({ value: cst_sink.finish(), diagnostics, }, stats)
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
