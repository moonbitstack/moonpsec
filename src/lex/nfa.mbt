// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
priv struct NfaState {
  eps : Array[Int32]
  trans : Array[(Int32, Int32, Int32)]
  mut accept : Int32
}

///|
priv struct Nfa {
  states : Array[NfaState]
}

///|
fn Nfa::new() -> Nfa {
  { states: [], }
}

///|
fn Nfa::add_state(self : Nfa) -> Int32 {
  let id = self.states.length()
  self.states.push({ eps: [], trans: [], accept: -1, })
  id
}

///|
fn Nfa::compile_utf8_seqs(
  self : Nfa,
  seqs : Array[Array[(Int32, Int32)]],
) -> (Int32, Int32) {
  let s = self.add_state()
  let e = self.add_state()
  let trie : Map[String, Int32] = Map([])
  for seq in seqs {
    let mut cur = s
    let n = seq.length()
    for i in 0..<n {
      let (lo, hi) = seq[i]
      if i == n - 1 {
        self.states[cur].trans.push((lo, hi, e))
      } else {
        let key = "\{cur}:\{lo}:\{hi}"
        let nxt = match trie.get(key) {
          Some(existing) => existing
          None => {
            let nid = self.add_state()
            trie[key] = nid
            self.states[cur].trans.push((lo, hi, nid))
            nid
          }
        }
        cur = nxt
      }
    }
  }
  (s, e)
}

///|
fn Nfa::compile(self : Nfa, re : Regex) -> (Int32, Int32) {
  match re {
    Empty => {
      let s = self.add_state()
      let e = self.add_state()
      self.states[s].eps.push(e)
      (s, e)
    }
    Byte(b) => {
      let s = self.add_state()
      let e = self.add_state()
      self.states[s].trans.push((b, b, e))
      (s, e)
    }
    Range(lo, hi) => {
      let s = self.add_state()
      let e = self.add_state()
      self.states[s].trans.push((lo, hi, e))
      (s, e)
    }
    NotRange(lo, hi) => {
      let s = self.add_state()
      let e = self.add_state()
      let clamped_lo = if lo < 0 { 0 } else if lo > 255 { 255 } else { lo }
      let clamped_hi = if hi < 0 { 0 } else if hi > 255 { 255 } else { hi }
      if clamped_lo > 0 {
        self.states[s].trans.push((0, clamped_lo - 1, e))
      }
      if clamped_hi < 255 {
        self.states[s].trans.push((clamped_hi + 1, 255, e))
      }
      (s, e)
    }
    UnicodeCat(name) => {
      let ranges = unicode_category_ranges(name)
      let seqs = utf8_byte_sequences(ranges)
      self.compile_utf8_seqs(seqs)
    }
    Trailing(main, _) => self.compile(main)
    Seq(items) => {
      if items.is_empty() {
        return self.compile(Empty)
      }
      let (s0, first_end) = self.compile(items[0])
      let mut prev_end = first_end
      for i in 1..<items.length() {
        let (si, ei) = self.compile(items[i])
        self.states[prev_end].eps.push(si)
        prev_end = ei
      }
      (s0, prev_end)
    }
    Alt(alts) => {
      let s = self.add_state()
      let e = self.add_state()
      for alt in alts {
        let (sa, ea) = self.compile(alt)
        self.states[s].eps.push(sa)
        self.states[ea].eps.push(e)
      }
      (s, e)
    }
    Star(inner) => {
      let s = self.add_state()
      let e = self.add_state()
      let (si, ei) = self.compile(inner)
      self.states[s].eps.push(si)
      self.states[s].eps.push(e)
      self.states[ei].eps.push(si)
      self.states[ei].eps.push(e)
      (s, e)
    }
    Plus(inner) => {
      let s = self.add_state()
      let e = self.add_state()
      let (si, ei) = self.compile(inner)
      self.states[s].eps.push(si)
      self.states[ei].eps.push(si)
      self.states[ei].eps.push(e)
      (s, e)
    }
    Opt(inner) => {
      let s = self.add_state()
      let e = self.add_state()
      let (si, ei) = self.compile(inner)
      self.states[s].eps.push(si)
      self.states[s].eps.push(e)
      self.states[ei].eps.push(e)
      (s, e)
    }
  }
}

///|
fn eps_closure(nfa : Nfa, seeds : Array[Int32]) -> Array[Int32] {
  let visited : Array[Bool] = Array::make(nfa.states.length(), false)
  let stack = seeds.copy()
  let out : Array[Int32] = []
  for s in seeds {
    visited[s] = true
    out.push(s)
  }
  while stack.pop() is Some(cur) {
    for nxt in nfa.states[cur].eps {
      if !visited[nxt] {
        visited[nxt] = true
        out.push(nxt)
        stack.push(nxt)
      }
    }
  }
  out.sort()
  out
}
