// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
priv enum PegEv {
  Enter(String)
  Tok(String, String)
  Exit
}

///|
priv enum EvalRes {
  Matched(Int32, Array[PegEv])
  NoMatch(Bool)
}

///|
fn char_at(s : String, i : Int32) -> Char {
  s.unsafe_get(i).to_int().unsafe_to_char()
}

///|
fn eval_expr(
  ctx : EvalCtx,
  expr : FastExpr,
  pos : Int32,
  silent : Bool,
) -> EvalRes {
  if !ctx.tick(pos) {
    return NoMatch(true)
  }
  match expr {
    FCut => {
      ctx.evict_prefix(pos)
      Matched(pos, [])
    }
    FAtomic(inner) =>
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
    FSilent(inner) =>
      match eval_expr(ctx, inner, pos, true) {
        Matched(end_pos, _) => Matched(end_pos, [])
        NoMatch(cut) => NoMatch(cut)
      }
    FLit(lit) => {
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
    FRange(lo, hi) => {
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
    FAny =>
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
    FSeq(items) => {
      let mut cur = pos
      let evs : Array[PegEv] = []
      let mut crossed_cut = false
      for item in items {
        if item is FCut {
          crossed_cut = true
          ctx.evict_prefix(cur)
          continue
        }
        match eval_expr(ctx, item, cur, silent) {
          NoMatch(inner_cut) => return NoMatch(crossed_cut || inner_cut)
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
    FChoice(alts) => {
      for alt in alts {
        match eval_expr(ctx, alt, pos, silent) {
          Matched(end_pos, evs) => return Matched(end_pos, evs)
          NoMatch(cut) => if cut { return NoMatch(true) }
        }
      }
      NoMatch(false)
    }
    FStar(inner) => {
      let mut cur = pos
      let evs : Array[PegEv] = []
      while true {
        match eval_expr(ctx, inner, cur, silent) {
          NoMatch(cut) => if cut { return NoMatch(true) } else { break }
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
    FPlus(inner) =>
      match eval_expr(ctx, inner, pos, silent) {
        NoMatch(cut) => NoMatch(cut)
        Matched(first_end, first_ch) => {
          let evs : Array[PegEv] = []
          for ev in first_ch {
            evs.push(ev)
          }
          match eval_expr(ctx, FStar(inner), first_end, silent) {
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
    FOpt(inner) =>
      match eval_expr(ctx, inner, pos, silent) {
        Matched(end_pos, evs) => Matched(end_pos, evs)
        NoMatch(cut) => if cut { NoMatch(true) } else { Matched(pos, []) }
      }
    FAndPred(inner) => {
      ctx.pred_depth = ctx.pred_depth + 1
      let res = eval_expr(ctx, inner, pos, true)
      ctx.pred_depth = ctx.pred_depth - 1
      match res {
        Matched(_, _) => Matched(pos, [])
        NoMatch(_) => NoMatch(ctx.limit_reason is Some(_))
      }
    }
    FNotPred(inner) => {
      ctx.pred_depth = ctx.pred_depth + 1
      let res = eval_expr(ctx, inner, pos, true)
      ctx.pred_depth = ctx.pred_depth - 1
      match res {
        Matched(_, _) => NoMatch(false)
        NoMatch(_) =>
          if ctx.limit_reason is Some(_) {
            NoMatch(true)
          } else {
            Matched(pos, [])
          }
      }
    }
    FRef(rule_id, name) =>
      if rule_id < 0 {
        ctx.record_fail(pos, name)
        NoMatch(false)
      } else {
        eval_rule(ctx, rule_id, pos, silent)
      }
    FCustom(cname) =>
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
