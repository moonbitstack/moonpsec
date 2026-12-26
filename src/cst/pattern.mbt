// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
priv enum Quant {
  One
  Opt
  Star
  Plus
}

///|
priv enum Pred {
  Eq(String, String)
  NotEq(String, String)
  Match(String, String)
}

///|
priv enum QPat {
  NodePat(String?, Array[QChild], Array[Pred], Array[String])
  LitPat(String, Array[String])
  AltPat(Array[QPat], Array[String])
}

///|
priv struct QChild {
  field : String?
  pat : QPat
  quant : Quant
}

///|
priv struct QParser {
  src : String
  mut pos : Int32
  file : @psec.FileId
}

///|
fn QParser::at(self : QParser) -> Char? {
  if self.pos < self.src.length() {
    Some(self.src.unsafe_get(self.pos).to_int().unsafe_to_char())
  } else {
    None
  }
}

///|
fn QParser::err(self : QParser, msg : String) -> @psec.Diagnostic {
  let span = @psec.Span::new(self.file, self.pos, self.pos + 1)
  @psec.Diagnostic::error(msg, code="Q0001").with_label(span, msg)
}

///|
fn QParser::skip_ws(self : QParser) -> Unit {
  while self.at() is Some(c) {
    if c == ' ' || c == '\t' || c == '\n' || c == '\r' {
      self.pos += 1
    } else if c == ';' {
      while self.at() is Some(ch) && ch != '\n' {
        self.pos += 1
      }
    } else {
      break
    }
  }
}

///|
fn is_q_ident(c : Char) -> Bool {
  (c >= 'a' && c <= 'z') ||
  (c >= 'A' && c <= 'Z') ||
  (c >= '0' && c <= '9') ||
  c == '_' ||
  c == '-' ||
  c == '.' ||
  c == '?'
}

///|
fn QParser::take_word(self : QParser) -> String {
  self.skip_ws()
  let start = self.pos
  while self.at() is Some(c) && is_q_ident(c) {
    self.pos += 1
  }
  self.src.clamped_view(start~, end=self.pos).to_owned()
}

///|
fn QParser::take_string(self : QParser) -> Result[String, @psec.Diagnostic] {
  self.skip_ws()
  if self.at() != Some('"') {
    return Err(self.err("expected string literal"))
  }
  self.pos += 1
  let buf = StringBuilder()
  while self.at() is Some(c) && c != '"' {
    if c == '\\' && self.pos + 1 < self.src.length() {
      self.pos += 1
      match self.at() {
        Some('n') => buf.write_char('\n')
        Some('t') => buf.write_char('\t')
        Some('r') => buf.write_char('\r')
        Some(other) => buf.write_char(other)
        None => ()
      }
    } else {
      buf.write_char(c)
    }
    self.pos += 1
  }
  if self.at() != Some('"') {
    return Err(self.err("unterminated string literal in query"))
  }
  self.pos += 1
  Ok(buf.to_string())
}

///|
fn QParser::take_captures(self : QParser) -> Array[String] {
  let caps : Array[String] = []
  while true {
    self.skip_ws()
    if self.at() == Some('@') {
      self.pos += 1
      let name = self.take_word()
      if !name.is_empty() {
        caps.push(name)
      }
    } else {
      break
    }
  }
  caps
}

///|
fn QParser::take_quant(self : QParser) -> Quant {
  match self.at() {
    Some('+') => {
      self.pos += 1
      Plus
    }
    Some('*') => {
      self.pos += 1
      Star
    }
    Some('?') => {
      self.pos += 1
      Opt
    }
    _ => One
  }
}

///|
fn QParser::parse_pred(self : QParser) -> Result[Pred, @psec.Diagnostic] {
  let op = self.take_word()
  self.skip_ws()
  if self.at() != Some('@') {
    return Err(self.err("expected @capture in predicate"))
  }
  self.pos += 1
  let cap = self.take_word()
  let arg = match self.take_string() {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  self.skip_ws()
  if self.at() != Some(')') {
    return Err(self.err("expected ')' after predicate"))
  }
  self.pos += 1
  match op {
    "eq?" => Ok(Eq(cap, arg))
    "not-eq?" => Ok(NotEq(cap, arg))
    "match?" => Ok(Match(cap, arg))
    _ => Err(self.err("unknown query predicate '#\{op}'"))
  }
}

///|
fn QParser::parse_pat(self : QParser) -> Result[QPat, @psec.Diagnostic] {
  self.skip_ws()
  match self.at() {
    Some('"') => {
      let lit = match self.take_string() {
        Ok(s) => s
        Err(e) => return Err(e)
      }
      Ok(LitPat(lit, self.take_captures()))
    }
    Some('[') => {
      self.pos += 1
      let alts : Array[QPat] = []
      while true {
        self.skip_ws()
        if self.at() == Some(']') {
          self.pos += 1
          break
        }
        match self.parse_pat() {
          Ok(p) => alts.push(p)
          Err(e) => return Err(e)
        }
      }
      Ok(AltPat(alts, self.take_captures()))
    }
    Some('(') => {
      self.pos += 1
      self.skip_ws()
      let kind_word = self.take_word()
      if kind_word.is_empty() {
        return Err(self.err("expected node kind or '_' after '('"))
      }
      let kind : String? = if kind_word == "_" { None } else { Some(kind_word) }
      let children : Array[QChild] = []
      let preds : Array[Pred] = []
      while true {
        self.skip_ws()
        match self.at() {
          Some(')') => {
            self.pos += 1
            break
          }
          None => return Err(self.err("unterminated '(' in query"))
          Some('(') => {
            let saved = self.pos
            self.pos += 1
            self.skip_ws()
            if self.at() == Some('#') {
              self.pos += 1
              match self.parse_pred() {
                Ok(pr) => preds.push(pr)
                Err(e) => return Err(e)
              }
              continue
            }
            self.pos = saved
            let sub = match self.parse_pat() {
              Ok(p) => p
              Err(e) => return Err(e)
            }
            children.push({ field: None, pat: sub, quant: self.take_quant(), })
          }
          Some('[') | Some('"') => {
            let sub = match self.parse_pat() {
              Ok(p) => p
              Err(e) => return Err(e)
            }
            children.push({ field: None, pat: sub, quant: self.take_quant(), })
          }
          _ => {
            let fname = self.take_word()
            self.skip_ws()
            if self.at() != Some(':') {
              return Err(self.err("expected ':' after field '\{fname}'"))
            }
            self.pos += 1
            let sub = match self.parse_pat() {
              Ok(p) => p
              Err(e) => return Err(e)
            }
            children.push({
              field: Some(fname),
              pat: sub,
              quant: self.take_quant(),
            })
          }
        }
      }
      Ok(NodePat(kind, children, preds, self.take_captures()))
    }
    _ => Err(self.err("unexpected character in CST query"))
  }
}

///|
fn parse_query_patterns(
  pattern : StringView,
  file : @psec.FileId,
) -> Result[Array[QPat], @psec.Diagnostic] {
  let p : QParser = { src: pattern.to_owned(), pos: 0, file, }
  let patterns : Array[QPat] = []
  while true {
    p.skip_ws()
    if p.at() is None {
      break
    }
    match p.parse_pat() {
      Ok(pat) => patterns.push(pat)
      Err(e) => return Err(e)
    }
  }
  Ok(patterns)
}
