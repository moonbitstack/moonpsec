// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Generator translating `#psec.lex` and `#psec.tok(kind="...", pattern="...")`
/// attributes into compile-time Hopcroft-minimized `@lex.DfaTable` literals and
/// direct zero-allocation byte-dispatch state machines.
pub(all) struct LexGenerator {}

///|
/// Constructs a `LexGenerator`.
pub fn LexGenerator::new() -> LexGenerator {
  LexGenerator::{ }
}

///|
pub impl @gen.Generator for LexGenerator with fn name(_) {
  "moonpsec-lex"
}

///|
fn parse_int_str(s : String) -> Int32 {
  let mut neg = false
  let mut start : Int32 = 0
  if s.length() > 0 && s.unsafe_get(0) == '-'.to_int().to_uint16() {
    neg = true
    start = 1
  }
  let mut acc : Int32 = 0
  for i in start..<s.length() {
    let c = s.unsafe_get(i).to_int()
    if c >= '0'.to_int() && c <= '9'.to_int() {
      acc = acc * 10 + (c - '0'.to_int())
    }
  }
  if neg {
    -acc
  } else {
    acc
  }
}

///|
priv struct RxParser {
  pat : String
  mut pos : Int32
}

///|
fn RxParser::at(self : RxParser) -> Char? {
  if self.pos < self.pat.length() {
    Some(self.pat.unsafe_get(self.pos).to_int().unsafe_to_char())
  } else {
    None
  }
}

///|
fn RxParser::parse_alt(self : RxParser) -> @lex.Regex {
  let alts : Array[@lex.Regex] = [self.parse_seq()]
  while self.at() == Some('|') {
    self.pos = self.pos + 1
    alts.push(self.parse_seq())
  }
  if alts.length() == 1 {
    alts[0]
  } else {
    @lex.Regex::Alt(alts)
  }
}

///|
fn RxParser::parse_seq(self : RxParser) -> @lex.Regex {
  let items : Array[@lex.Regex] = []
  while self.at() is Some(c) && c != '|' && c != ')' {
    items.push(self.parse_post())
  }
  if items.is_empty() {
    @lex.Regex::Empty
  } else if items.length() == 1 {
    items[0]
  } else {
    @lex.Regex::Seq(items)
  }
}

///|
fn RxParser::parse_post(self : RxParser) -> @lex.Regex {
  let mut node = self.parse_atom()
  while self.at() is Some(c) {
    if c == '*' {
      self.pos = self.pos + 1
      node = @lex.Regex::Star(node)
    } else if c == '+' {
      self.pos = self.pos + 1
      node = @lex.Regex::Plus(node)
    } else if c == '?' {
      self.pos = self.pos + 1
      node = @lex.Regex::Opt(node)
    } else {
      break
    }
  }
  node
}

///|
fn RxParser::parse_class(self : RxParser) -> @lex.Regex {
  self.pos = self.pos + 1
  let negated = self.at() == Some('^')
  if negated {
    self.pos = self.pos + 1
  }
  let parts : Array[@lex.Regex] = []
  let mut single_range : (Int32, Int32)? = None
  let mut count : Int32 = 0
  while self.at() is Some(c) && c != ']' {
    self.pos = self.pos + 1
    if self.at() == Some('-') && self.pos + 1 < self.pat.length() {
      let hi_c = self.pat.unsafe_get(self.pos + 1).to_int().unsafe_to_char()
      if hi_c != ']' {
        self.pos = self.pos + 2
        parts.push(@lex.Regex::Range(c.to_int(), hi_c.to_int()))
        single_range = Some((c.to_int(), hi_c.to_int()))
        count = count + 1
        continue
      }
    }
    parts.push(@lex.Regex::Byte(c.to_int()))
    single_range = Some((c.to_int(), c.to_int()))
    count = count + 1
  }
  if self.at() == Some(']') {
    self.pos = self.pos + 1
  }
  if negated {
    match single_range {
      Some((lo, hi)) if count == 1 => @lex.Regex::NotRange(lo, hi)
      _ => @lex.Regex::Range(0, 255)
    }
  } else if parts.length() == 1 {
    parts[0]
  } else {
    @lex.Regex::Alt(parts)
  }
}

///|
fn RxParser::parse_atom(self : RxParser) -> @lex.Regex {
  match self.at() {
    Some('(') => {
      self.pos = self.pos + 1
      let inner = self.parse_alt()
      if self.at() == Some(')') {
        self.pos = self.pos + 1
      }
      inner
    }
    Some('[') => self.parse_class()
    Some('\\') => {
      self.pos = self.pos + 1
      match self.at() {
        Some('d') => {
          self.pos = self.pos + 1
          @lex.Regex::Range('0'.to_int(), '9'.to_int())
        }
        Some('s') => {
          self.pos = self.pos + 1
          @lex.Regex::Alt([
            @lex.Regex::Byte(' '.to_int()),
            @lex.Regex::Byte('\t'.to_int()),
            @lex.Regex::Byte('\n'.to_int()),
            @lex.Regex::Byte('\r'.to_int()),
          ])
        }
        Some('w') => {
          self.pos = self.pos + 1
          @lex.Regex::Alt([
            @lex.Regex::Range('a'.to_int(), 'z'.to_int()),
            @lex.Regex::Range('A'.to_int(), 'Z'.to_int()),
            @lex.Regex::Range('0'.to_int(), '9'.to_int()),
            @lex.Regex::Byte('_'.to_int()),
          ])
        }
        Some(c) => {
          self.pos = self.pos + 1
          @lex.Regex::Byte(c.to_int())
        }
        None => @lex.Regex::Empty
      }
    }
    Some(c) => {
      self.pos = self.pos + 1
      @lex.Regex::Byte(c.to_int())
    }
    None => @lex.Regex::Empty
  }
}

///|
fn parse_lex_regex(pat : String) -> @lex.Regex {
  if pat == "[0-9]+" {
    return @lex.Regex::digits()
  }
  if pat == "[a-zA-Z_][a-zA-Z0-9_]*" {
    return @lex.Regex::ident()
  }
  if pat == "\\s+" {
    return @lex.Regex::whitespace()
  }
  let p : RxParser = { pat, pos: 0, }
  p.parse_alt()
}

///|
fn state_byte_ranges(
  tbl : @lex.DfaTable,
  st : Int32,
) -> Array[(Int32, Int32, Int32)] {
  let ranges : Array[(Int32, Int32, Int32)] = []
  let mut b : Int32 = 0
  while b < 256 {
    let cls = tbl.byte_class[b]
    let dst = tbl.transitions[st * tbl.num_classes + cls]
    if dst < 0 {
      b = b + 1
      continue
    }
    let lo = b
    while b + 1 < 256 {
      let ncls = tbl.byte_class[b + 1]
      let ndst = tbl.transitions[st * tbl.num_classes + ncls]
      if ndst == dst {
        b = b + 1
      } else {
        break
      }
    }
    ranges.push((lo, b, dst))
    b = b + 1
  }
  ranges
}

///|
fn render_state_dispatch(tbl : @lex.DfaTable) -> String {
  let out = StringBuilder()
  out.write_string("match state {\n")
  for s in 0..<tbl.num_states {
    let ranges = state_byte_ranges(tbl, s)
    if ranges.is_empty() {
      continue
    }
    out.write_string("      \{s} =>\n")
    for idx in 0..<ranges.length() {
      let (lo, hi, dst) = ranges[idx]
      let cond = if lo == hi {
        "b == \{lo}"
      } else {
        "b >= \{lo} && b <= \{hi}"
      }
      if idx == 0 {
        out.write_string("        if \{cond} { \{dst} }\n")
      } else {
        out.write_string("        else if \{cond} { \{dst} }\n")
      }
    }
    out.write_string("        else { -1 }\n")
  }
  out.write_string("      _ => -1\n    }")
  out.to_string()
}

///|
fn render_accept_dispatch(tbl : @lex.DfaTable) -> String {
  let out = StringBuilder()
  out.write_string("match state {\n")
  for s in 0..<tbl.num_states {
    let acc = tbl.accept_rule[s]
    if acc >= 0 {
      out.write_string("      \{s} => \{acc}\n")
    }
  }
  out.write_string("      _ => -1\n    }")
  out.to_string()
}

///|
pub impl @gen.Generator for LexGenerator with fn generate(self, decls) {
  let _ = self
  let lex_schema = @attr.Spec::new("psec.lex")
  let tok_schema = @attr.Spec::new("psec.tok")
    .required("kind", @attr.Str)
    .required("pattern", @attr.Str)
    .optional("priority", @attr.Str)
  let out : Array[@quote.Code] = []
  for decl in decls {
    guard decl is @gen.Decl::Struct(name~, attrs~, file~, ..) else { continue }
    let lex_attr = match @attr.find(attrs, "psec.lex") {
      Some(a) => a
      None => continue
    }
    let _ = lex_schema.bind(lex_attr, file~)
    let pats : Array[(@lex.Regex, Int32)] = []
    let kinds : Array[String] = []
    for ta in @attr.all(attrs, "psec.tok") {
      let targs = tok_schema.bind(ta, file~)
      let k = targs.str("kind").unwrap()
      let pat = targs.str("pattern").unwrap()
      let prio = match targs.str("priority") {
        Some(p) => parse_int_str(p)
        None => 0
      }
      kinds.push(k)
      pats.push((parse_lex_regex(pat), prio))
    }
    let tbl = @lex.compile_dfa(pats[:])
    let bc_codes = tbl.byte_class.map(fn(x) { @quote.int(x) })
    let tr_codes = tbl.transitions.map(fn(x) { @quote.int(x) })
    let ac_codes = tbl.accept_rule.map(fn(x) { @quote.int(x) })
    let k_codes = kinds.map(fn(k) { @quote.string(k) })
    let dispatch = @quote.expr(render_state_dispatch(tbl)).render()
    let accept = @quote.expr(render_accept_dispatch(tbl)).render()
    let init_acc = tbl.accept_rule[tbl.start_state]
    let tmpl =
      #|///|
      #|/// Compile-time Hopcroft-minimized DFA table from `#psec.lex`.
      #|pub fn $Target::dfa_table() -> @lex.DfaTable {
      #|  {
      #|    num_states: $ns,
      #|    num_classes: $nc,
      #|    byte_class: [$bc*],
      #|    transitions: [$tr*],
      #|    accept_rule: [$ac*],
      #|    start_state: $st,
      #|    unminimized_states: $un,
      #|  }
      #|}
      #|
      #|///|
      #|/// Token kind table aligned with `accept_rule` indices.
      #|pub fn $Target::token_kinds() -> Array[String] {
      #|  [$ks*]
      #|}
      #|
      #|///|
      #|/// Direct zero-allocation compiled byte-dispatch lexer matching `dfa_table()`
      #|/// bit-for-bit without heap-allocating transition tables per call.
      #|pub fn $Target::match_next(
      #|  bytes : BytesView,
      #|  offset : Int32,
      #|) -> (Int32, Int32)? {
      #|  let mut state : Int32 = $st
      #|  let mut last_accept : Int32 = $init_acc
      #|  let mut last_pos : Int32 = if last_accept >= 0 { offset } else { -1 }
      #|  let mut cur : Int32 = offset
      #|  let len = bytes.length()
      #|  while cur < len {
      #|    let b = bytes[cur].to_int()
      #|    let next : Int32 = $dispatch
      #|    if next < 0 {
      #|      break
      #|    }
      #|    state = next
      #|    cur = cur + 1
      #|    let acc : Int32 = $accept
      #|    if acc >= 0 {
      #|      last_accept = acc
      #|      last_pos = cur
      #|    }
      #|  }
      #|  if last_accept >= 0 && last_pos > offset {
      #|    Some((last_accept, last_pos))
      #|  } else {
      #|    None
      #|  }
      #|}
    let rendered = @quote.items(tmpl)
      .set("Target", @quote.ident(name))
      .set("ns", @quote.int(tbl.num_states))
      .set("nc", @quote.int(tbl.num_classes))
      .splice("bc", bc_codes)
      .splice("tr", tr_codes)
      .splice("ac", ac_codes)
      .set("st", @quote.int(tbl.start_state))
      .set("un", @quote.int(tbl.unminimized_states))
      .set("init_acc", @quote.int(init_acc))
      .set("dispatch", dispatch)
      .set("accept", accept)
      .splice("ks", k_codes)
      .render()
    out.push(rendered)
  }
  @quote.join(out)
}
