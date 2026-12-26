// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
priv struct TrailingSpec {
  rule_idx : Int32
  priority : Int32
  main_dfa : DfaTable
  ctx_dfa : DfaTable
}

///|
priv struct CompiledMode[K] {
  rules : Array[LexRule[K]]
  plain_table : DfaTable?
  plain_map : Array[Int32]
  trailing : Array[TrailingSpec]
}

///|
/// Modal DFA lexer supporting mode stacks, `skip` rules, longest-match,
/// right-context `Trailing(r1, r2)` lookahead, and rule priority tie-breaking.
struct ModalLexer[K] {
  modes : Map[String, CompiledMode[K]]
  default_mode : String
}

///|
/// Creates a `ModalLexer[K]` starting in `default_mode`.
pub fn[K] ModalLexer::new(default_mode~ : String = "default") -> ModalLexer[K] {
  { modes: Map([]), default_mode, }
}

///|
/// Registers a named lexer `mode` and compiles its rules into Hopcroft DFAs.
pub fn[K] ModalLexer::add_mode(
  self : ModalLexer[K],
  mode : String,
  rules : Array[LexRule[K]],
) -> Unit {
  let plain_pats : Array[(Regex, Int32)] = []
  let plain_map : Array[Int32] = []
  let trailing : Array[TrailingSpec] = []
  for i in 0..<rules.length() {
    let r = rules[i]
    match r.pattern {
      Trailing(main, ctx) => {
        let main_dfa = compile_dfa([(main, r.priority)][:])
        let ctx_dfa = compile_dfa([(ctx, 0)][:])
        trailing.push({ rule_idx: i, priority: r.priority, main_dfa, ctx_dfa, })
      }
      _ => {
        plain_pats.push((r.pattern, r.priority))
        plain_map.push(i)
      }
    }
  }
  let plain_table = if plain_pats.is_empty() {
    None
  } else {
    Some(compile_dfa(plain_pats[:]))
  }
  self.modes[mode] = { rules, plain_table, plain_map, trailing, }
}

///|
fn[K] match_mode(
  cm : CompiledMode[K],
  bytes : BytesView,
  pos : Int32,
) -> (Int32, Int32)? {
  let mut best_rule : Int32 = -1
  let mut best_end : Int32 = -1
  let mut best_prio : Int32 = -2147483648
  match cm.plain_table {
    Some(tbl) =>
      match tbl.match_longest(bytes, pos) {
        Some((pidx, end_pos)) => {
          let ridx = cm.plain_map[pidx]
          best_rule = ridx
          best_end = end_pos
          best_prio = cm.rules[ridx].priority
        }
        None => ()
      }
    None => ()
  }
  for ts in cm.trailing {
    let accepts = ts.main_dfa.match_all_accepts(bytes, pos)
    let mut k = accepts.length() - 1
    while k >= 0 {
      let end_pos = accepts[k].1
      if ts.ctx_dfa.match_longest(bytes, end_pos) is Some(_) {
        let better = best_rule < 0 ||
          end_pos > best_end ||
          (end_pos == best_end && ts.priority > best_prio) ||
          (
            end_pos == best_end &&
            ts.priority == best_prio &&
            ts.rule_idx < best_rule
          )
        if better {
          best_rule = ts.rule_idx
          best_end = end_pos
          best_prio = ts.priority
        }
        break
      }
      k = k - 1
    }
  }
  if best_rule >= 0 {
    Some((best_rule, best_end))
  } else {
    None
  }
}

///|
/// Tokenizes `text` using `file`, returning `ParseOutput[Array[Token[K]]]`
/// with structured diagnostics on unrecognized bytes.
pub fn[K] ModalLexer::tokenize(
  self : ModalLexer[K],
  text : String,
  file~ : @psec.FileId = { id: 0, },
) -> @psec.ParseOutput[Array[Token[K]]] {
  let bytes = @utf8.encode(text[:])
  let tokens : Array[Token[K]] = []
  let diagnostics : Array[@psec.Diagnostic] = []
  let mode_stack : Array[String] = [self.default_mode]
  let mut pos : Int32 = 0
  let len = bytes.length()
  while pos < len {
    let cur_mode = mode_stack[mode_stack.length() - 1]
    match self.modes.get(cur_mode) {
      None => {
        diagnostics.push(
          @psec.Diagnostic::error(
            "unknown lexer mode '\{cur_mode}'",
            code="L0001",
          ),
        )
        break
      }
      Some(cm) =>
        match match_mode(cm, bytes[:], pos) {
          Some((rule_idx, end_pos)) => {
            let rule = cm.rules[rule_idx]
            if !rule.skip {
              let lexeme = @utf8.decode_lossy(bytes[pos:end_pos])
              tokens.push({
                kind: rule.kind,
                text: lexeme,
                span: @psec.Span::new(file, pos, end_pos),
              })
            }
            if rule.pop_mode && mode_stack.length() > 1 {
              let _ = mode_stack.pop()
            }
            if rule.push_mode is Some(m) {
              mode_stack.push(m)
            }
            pos = end_pos
          }
          None => {
            let bad = bytes[pos].to_int()
            diagnostics.push(
              @psec.Diagnostic::error(
                "unexpected byte \{bad.to_string()} in mode '\{cur_mode}'",
                code="L0002",
              ).with_label(
                @psec.Span::new(file, pos, pos + 1),
                "unrecognized token",
              ),
            )
            pos = pos + 1
          }
        }
    }
  }
  { value: Some(tokens), diagnostics, }
}

///|
fn utf8_to_utf16_table(bytes : BytesView) -> Array[Int32] {
  let n = bytes.length()
  let map = Array::make(n + 1, 0)
  let mut i : Int32 = 0
  let mut u16 : Int32 = 0
  while i < n {
    let b = bytes[i].to_int()
    let (step_b, step_u) = if b < 0x80 {
      (1, 1)
    } else if (b & 0xE0) == 0xC0 {
      (2, 1)
    } else if (b & 0xF0) == 0xE0 {
      (3, 1)
    } else if (b & 0xF8) == 0xF0 {
      (4, 2)
    } else {
      (1, 1)
    }
    let lim = if i + step_b <= n { i + step_b } else { n }
    for k in i..<lim {
      map[k] = u16
    }
    u16 = u16 + step_u
    i = lim
  }
  map[n] = u16
  map
}

///|
/// Zero-copy tokenizer emitting `TokenView[K]` slices backed directly by `text`.
pub fn[K] ModalLexer::tokenize_views(
  self : ModalLexer[K],
  text : StringView,
  file~ : @psec.FileId = { id: 0, },
) -> @psec.ParseOutput[Array[TokenView[K]]] {
  let bytes = @utf8.encode(text)
  let u16_of = utf8_to_utf16_table(bytes[:])
  let tokens : Array[TokenView[K]] = []
  let diagnostics : Array[@psec.Diagnostic] = []
  let mode_stack : Array[String] = [self.default_mode]
  let mut pos : Int32 = 0
  let len = bytes.length()
  while pos < len {
    let cur_mode = mode_stack[mode_stack.length() - 1]
    match self.modes.get(cur_mode) {
      None => {
        diagnostics.push(
          @psec.Diagnostic::error(
            "unknown lexer mode '\{cur_mode}'",
            code="L0001",
          ),
        )
        break
      }
      Some(cm) =>
        match match_mode(cm, bytes[:], pos) {
          Some((rule_idx, end_pos)) => {
            let rule = cm.rules[rule_idx]
            if !rule.skip {
              let view = text.clamped_view(
                start=u16_of[pos],
                end=u16_of[end_pos],
              )
              tokens.push({
                kind: rule.kind,
                text: view,
                span: @psec.Span::new(file, pos, end_pos),
              })
            }
            if rule.pop_mode && mode_stack.length() > 1 {
              let _ = mode_stack.pop()
            }
            if rule.push_mode is Some(m) {
              mode_stack.push(m)
            }
            pos = end_pos
          }
          None => {
            let bad = bytes[pos].to_int()
            diagnostics.push(
              @psec.Diagnostic::error(
                "unexpected byte \{bad.to_string()} in mode '\{cur_mode}'",
                code="L0002",
              ).with_label(
                @psec.Span::new(file, pos, pos + 1),
                "unrecognized token",
              ),
            )
            pos = pos + 1
          }
        }
    }
  }
  { value: Some(tokens), diagnostics, }
}

///|
/// Tokenizes `text` and wraps the resulting tokens in `@psec.TokenInput[Token[K]]`.
pub fn[K] ModalLexer::tokenize_input(
  self : ModalLexer[K],
  text : String,
  file~ : @psec.FileId = { id: 0, },
) -> (@psec.TokenInput[Token[K]], Array[@psec.Diagnostic]) {
  let out = self.tokenize(text, file~)
  let toks = out.value.unwrap_or([])
  (@psec.TokenInput::new(toks[:]), out.diagnostics)
}
