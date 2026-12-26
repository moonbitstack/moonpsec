// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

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
      let ch = char_at(self.src, self.pos)
      if ch == '\\' && self.pos + 1 < self.src.length() {
        self.pos += 1
        let esc = char_at(self.src, self.pos)
        match esc {
          'n' => buf.write_char('\n')
          'r' => buf.write_char('\r')
          't' => buf.write_char('\t')
          '"' => buf.write_char('"')
          '\\' => buf.write_char('\\')
          _ => buf.write_char(esc)
        }
      } else {
        buf.write_char(ch)
      }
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
