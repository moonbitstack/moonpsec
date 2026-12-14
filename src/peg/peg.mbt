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
}

///|
#derive(Eq, Debug)
pub(all) struct PegMatch {
  rule : String
  text : String
  start : Int32
  end : Int32
  children : Array[PegMatch]
}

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
fn char_at(s : String, i : Int32) -> Char {
  s[i].to_int().unsafe_to_char()
}

///|
fn eval_expr(
  g : Grammar,
  expr : PegExpr,
  input : String,
  pos : Int32,
  memo : Map[String, (Int32, Array[PegMatch])?],
) -> (Int32, Array[PegMatch])? {
  match expr {
    Lit(lit) => {
      if pos + lit.length() > input.length() {
        return None
      }
      for i = 0; i < lit.length(); i = i + 1 {
        if input[pos + i] != lit[i] {
          return None
        }
      }
      Some((pos + lit.length(), []))
    }
    Range(lo, hi) => {
      if pos >= input.length() {
        return None
      }
      let c = char_at(input, pos)
      if c >= lo && c <= hi {
        Some((pos + 1, []))
      } else {
        None
      }
    }
    Any => if pos < input.length() { Some((pos + 1, [])) } else { None }
    Seq(items) => {
      let mut cur = pos
      let kids : Array[PegMatch] = []
      for item in items {
        match eval_expr(g, item, input, cur, memo) {
          None => return None
          Some((next_pos, ch)) => {
            cur = next_pos
            for c in ch {
              kids.push(c)
            }
          }
        }
      }
      Some((cur, kids))
    }
    Choice(alts) => {
      for alt in alts {
        match eval_expr(g, alt, input, pos, memo) {
          Some(res) => return Some(res)
          None => ()
        }
      }
      None
    }
    Star(inner) => {
      let mut cur = pos
      let kids : Array[PegMatch] = []
      while true {
        match eval_expr(g, inner, input, cur, memo) {
          None => break
          Some((next_pos, ch)) => {
            if next_pos == cur {
              break
            }
            cur = next_pos
            for c in ch {
              kids.push(c)
            }
          }
        }
      }
      Some((cur, kids))
    }
    Plus(inner) =>
      match eval_expr(g, inner, input, pos, memo) {
        None => None
        Some((first_end, first_ch)) => {
          let kids : Array[PegMatch] = []
          for c in first_ch {
            kids.push(c)
          }
          match eval_expr(g, Star(inner), input, first_end, memo) {
            Some((end_pos, rest_ch)) => {
              for c in rest_ch {
                kids.push(c)
              }
              Some((end_pos, kids))
            }
            None => Some((first_end, kids))
          }
        }
      }
    Opt(inner) =>
      match eval_expr(g, inner, input, pos, memo) {
        Some(res) => Some(res)
        None => Some((pos, []))
      }
    AndPred(inner) =>
      match eval_expr(g, inner, input, pos, memo) {
        Some(_) => Some((pos, []))
        None => None
      }
    NotPred(inner) =>
      match eval_expr(g, inner, input, pos, memo) {
        Some(_) => None
        None => Some((pos, []))
      }
    Ref(name) => {
      let mkey = name + "@" + pos.to_string()
      match memo.get(mkey) {
        Some(cached) => return cached
        None => ()
      }
      let res = match g.rules.get(name) {
        None => None
        Some(rule_expr) =>
          match eval_expr(g, rule_expr, input, pos, memo) {
            None => None
            Some((end_pos, kids)) => {
              let slice = input[pos:end_pos].to_owned()
              let m : PegMatch = {
                rule: name,
                text: slice,
                start: pos.to_int(),
                end: end_pos.to_int(),
                children: kids,
              }
              Some((end_pos, [m]))
            }
          }
      }
      memo[mkey] = res
      res
    }
    Custom(cname) =>
      match g.customs.get(cname) {
        None => None
        Some(custom) =>
          match custom.parse(input, pos.to_int()) {
            None => None
            Some((matched, next_pos)) => {
              let m : PegMatch = {
                rule: "@" + cname,
                text: matched,
                start: pos.to_int(),
                end: next_pos,
                children: [],
              }
              Some((next_pos, [m]))
            }
          }
      }
  }
}

///|
pub fn Grammar::parse(
  self : Grammar,
  rule : String,
  input : StringView,
) -> Result[PegMatch, String] {
  let s = input.to_owned()
  let memo : Map[String, (Int32, Array[PegMatch])?] = Map([])
  match eval_expr(self, Ref(rule), s, 0, memo) {
    None => Err("PEG match failed at rule '" + rule + "'")
    Some((_, matches)) =>
      if matches.is_empty() {
        Err("Empty match for rule '" + rule + "'")
      } else {
        Ok(matches[0])
      }
  }
}

///|
priv struct DslParser {
  src : String
  mut pos : Int32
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
  self.src[start:self.pos].to_owned()
}

///|
fn DslParser::parse_choice(self : DslParser) -> Result[PegExpr, String] {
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
fn DslParser::parse_seq(self : DslParser) -> Result[PegExpr, String] {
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
fn DslParser::parse_prefix(self : DslParser) -> Result[PegExpr, String] {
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
fn DslParser::parse_postfix(self : DslParser) -> Result[PegExpr, String] {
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
fn DslParser::parse_atom(self : DslParser) -> Result[PegExpr, String] {
  self.skip_ws()
  if self.pos >= self.src.length() {
    return Err("Unexpected end of PEG grammar")
  }
  let c = char_at(self.src, self.pos)
  if c == '(' {
    self.pos += 1
    let inner = match self.parse_choice() {
      Ok(e) => e
      Err(err) => return Err(err)
    }
    self.skip_ws()
    if self.pos >= self.src.length() || char_at(self.src, self.pos) != ')' {
      return Err("Expected ')'")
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
      return Err("Unterminated string literal")
    }
    self.pos += 1
    return Ok(Lit(buf.to_string()))
  }
  if c == '\'' {
    if self.pos + 2 >= self.src.length() ||
      char_at(self.src, self.pos + 2) != '\'' {
      return Err("Invalid character literal or range")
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
    let cname = self.take_ident()
    if cname.is_empty() {
      return Err("Expected custom rule name after '@'")
    }
    return Ok(Custom(cname))
  }
  let ident = self.take_ident()
  if ident.is_empty() {
    return Err("Unexpected token in PEG grammar at " + self.pos.to_string())
  }
  if ident == "ANY" {
    return Ok(Any)
  }
  Ok(Ref(ident))
}

///|
/// Parse a `pest`-style PEG grammar (`rule = { expr }`).
pub fn parse_grammar(dsl : StringView) -> Result[Grammar, String] {
  let p : DslParser = { src: dsl.to_owned(), pos: 0, }
  let g = Grammar::new()
  while true {
    p.skip_ws()
    if p.pos >= p.src.length() {
      break
    }
    let name = p.take_ident()
    if name.is_empty() {
      return Err("Expected rule name at " + p.pos.to_string())
    }
    p.skip_ws()
    if p.pos >= p.src.length() || char_at(p.src, p.pos) != '=' {
      return Err("Expected '=' after rule '" + name + "'")
    }
    p.pos += 1
    p.skip_ws()
    if p.pos >= p.src.length() || char_at(p.src, p.pos) != '{' {
      return Err("Expected '{' for rule '" + name + "'")
    }
    p.pos += 1
    let expr = match p.parse_choice() {
      Ok(e) => e
      Err(err) => return Err(err)
    }
    p.skip_ws()
    if p.pos >= p.src.length() || char_at(p.src, p.pos) != '}' {
      return Err("Expected '}' after rule '" + name + "'")
    }
    p.pos += 1
    g.add_rule(name, expr)
  }
  Ok(g)
}
