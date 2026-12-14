///|
priv struct HexRule {
  tag : Int32
}

///|
impl @peg.CustomRule for HexRule with fn parse(self, input, pos) {
  let _ = self.tag
  let s = input.to_owned()
  let mut cur = pos
  if cur + 2 > s.length() || s[cur] != '0' || s[cur + 1] != 'x' {
    return None
  }
  cur += 2
  let start = cur
  while cur < s.length() {
    let c = s[cur].to_int().unsafe_to_char()
    if (c >= '0' && c <= '9') ||
      (c >= 'a' && c <= 'f') ||
      (c >= 'A' && c <= 'F') {
      cur += 1
    } else {
      break
    }
  }
  if cur == start {
    None
  } else {
    Some((s[pos:cur].to_owned(), cur))
  }
}

///|
test "pest-style peg dsl, ordered choice, lookahead and CustomRule" {
  let dsl =
    #|ident = { !"end" ~ ('a'..'z' | '0'..'9' | '_')+ }
    #|pair  = { ident ~ "=" ~ (@hex | '0'..'9'+) }
    #|
  let g = match @peg.parse_grammar(dsl) {
    Ok(gram) => gram
    Err(e) => {
      assert_eq(e, "")
      @peg.Grammar::new()
    }
  }
  g.register_custom("hex", HexRule::{ tag: 0, })

  match g.parse("pair", "mask_0=0xFF0A") {
    Ok(m) => {
      assert_eq(m.text, "mask_0=0xFF0A")
      assert_eq(m.children.length(), 2)
      assert_eq(m.children[0].text, "mask_0")
      assert_eq(m.children[1].text, "0xFF0A")
    }
    Err(e) => assert_eq(e, "")
  }

  // Ordered-choice fallback to decimal
  match g.parse("pair", "cnt=42") {
    Ok(m) => {
      assert_eq(m.text, "cnt=42")
      assert_eq(m.children.length(), 1)
      assert_eq(m.children[0].text, "cnt")
    }
    Err(e) => assert_eq(e, "")
  }

  // Negative lookahead rejects "end"
  match g.parse("ident", "end") {
    Ok(_) => assert_true(false)
    Err(_) => ()
  }
}
