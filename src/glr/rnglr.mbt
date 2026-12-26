// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Telemetry returned by `CfgGrammar::parse_rnglr_with_stats`.
#derive(Eq, Debug)
pub(all) struct RnglrStats {
  gss_nodes : Int32
  gss_merges : Int32
  sppf_nodes : Int32
}

///|
pub extend RnglrStats with Eq::{equal, not_equal}

///|
pub extend RnglrStats with Debug::{to_repr}

///|
priv struct GssNode {
  state : Int32
  level : Int32
  edges : Array[(Int32, SppfRef)]
}

///|
/// Table-driven right-nulled-safe RNGLR parser (Scott & Johnstone 2006) with
/// Tomita Graph-Structured Stack (GSS) merging and SPPF sharing.
pub fn CfgGrammar::parse_rnglr_with_stats(
  self : CfgGrammar,
  tokens : ArrayView[(String, String)],
  file~ : @psec.FileId = { id: 0, },
) -> (@psec.ParseOutput[ParseForest], RnglrStats) {
  let n = tokens.length()
  let (nullable, _, follow) = compute_cfg_sets(self.start, self.rules)
  let table = build_rnglr_table(self.start, self.rules, nullable, follow)

  let sppf_nodes : Array[SppfNode] = []
  let sppf_map : Map[String, Int32] = Map([])

  fn intern_sppf(
    label : String,
    is_token : Bool,
    token_text : String,
    start : Int32,
    end : Int32,
  ) -> SppfRef {
    let key = "\{label}:\{is_token}:\{start}:\{end}:\{token_text}"
    match sppf_map.get(key) {
      Some(id) => { id, }
      None => {
        let id = sppf_nodes.length()
        sppf_map[key] = id
        sppf_nodes.push({
          label,
          is_token,
          token_text,
          start,
          end,
          alternatives: [],
        })
        { id, }
      }
    }
  }

  fn build_eps_sppf(
    nt : String,
    pos : Int32,
    visiting : Array[String],
  ) -> SppfRef {
    let sym_ref = intern_sppf(nt, false, "", pos, pos)
    if visiting.contains(nt) {
      return sym_ref
    }
    visiting.push(nt)
    for r in self.rules {
      if r.lhs == nt {
        let mut all_null = true
        for s in r.rhs {
          match s {
            Term(_) => {
              all_null = false
              break
            }
            NonTerm(sub) =>
              if !nullable.get(sub).unwrap_or(false) {
                all_null = false
                break
              }
          }
        }
        if all_null {
          let kids : Array[SppfRef] = []
          for s in r.rhs {
            if s is NonTerm(sub) {
              kids.push(build_eps_sppf(sub, pos, visiting))
            }
          }
          let packed : PackedNode = {
            rule_id: r.id,
            priority: r.priority,
            children: kids,
          }
          if !sppf_nodes[sym_ref.id].alternatives.contains(packed) {
            sppf_nodes[sym_ref.id].alternatives.push(packed)
          }
        }
      }
    }
    let _ = visiting.pop()
    sym_ref
  }

  let gss : Array[GssNode] = [{ state: 0, level: 0, edges: [], }]
  let levels : Array[Map[Int32, Int32]] = []
  for _ in 0..<=n {
    levels.push(Map([]))
  }
  levels[0][0] = 0
  let mut merges : Int32 = 0

  fn get_or_create_gss(level : Int32, state : Int32) -> (Int32, Bool) {
    match levels[level].get(state) {
      Some(id) => (id, false)
      None => {
        let id = gss.length()
        gss.push({ state, level, edges: [], })
        levels[level][state] = id
        (id, true)
      }
    }
  }

  fn walk_paths(
    cur_gid : Int32,
    rem : Int32,
    acc_rev : Array[SppfRef],
    out : Array[(Int32, Array[SppfRef])],
  ) -> Unit {
    if rem == 0 {
      let fwd : Array[SppfRef] = []
      let mut k = acc_rev.length() - 1
      while k >= 0 {
        fwd.push(acc_rev[k])
        k = k - 1
      }
      out.push((cur_gid, fwd))
      return
    }
    for edge in gss[cur_gid].edges {
      let next_acc = acc_rev.copy()
      next_acc.push(edge.1)
      walk_paths(edge.0, rem - 1, next_acc, out)
    }
  }

  let mut max_pos : Int32 = 0
  for i in 0..<=n {
    let la = if i < n { tokens[i].0 } else { "$" }
    let rqueue : Array[(Int32, Int32, Int32, Int32, SppfRef?)] = []
    let rseen : Map[String, Bool] = Map([])
    let squeue : Array[(Int32, Int32)] = []
    let sseen : Map[String, Bool] = Map([])

    fn enqueue_node(gid : Int32) -> Unit {
      let st = gss[gid].state
      if i < n {
        if table[st].shifts.get(la) is Some(nxt) {
          let sk = "\{gid}:\{nxt}"
          if !sseen.contains(sk) {
            sseen[sk] = true
            squeue.push((gid, nxt))
          }
        }
      }
      if table[st].reduces.get(la) is Some(reds) {
        for pair in reds {
          let (rid, plen) = pair
          if plen == 0 {
            let rk = "\{gid}:\{rid}:0:-1"
            if !rseen.contains(rk) {
              rseen[rk] = true
              rqueue.push((gid, rid, 0, -1, None))
            }
          } else {
            for edge in gss[gid].edges {
              let rk = "\{gid}:\{rid}:\{plen}:\{edge.0}:\{edge.1.id}"
              if !rseen.contains(rk) {
                rseen[rk] = true
                rqueue.push((gid, rid, plen, edge.0, Some(edge.1)))
              }
            }
          }
        }
      }
    }

    for _, gid in levels[i] {
      enqueue_node(gid)
    }

    let mut rhead : Int32 = 0
    while rhead < rqueue.length() {
      let (gid, rid, plen, fparent, fsppf) = rqueue[rhead]
      rhead = rhead + 1
      let rule = self.rules[rid]
      let paths : Array[(Int32, Array[SppfRef])] = []
      if plen == 0 {
        paths.push((gid, []))
      } else {
        match fsppf {
          Some(sref) => walk_paths(fparent, plen - 1, [sref], paths)
          None => ()
        }
      }
      for path in paths {
        let (origin_gid, kids) = path
        let full_kids = kids.copy()
        for k in plen..<rule.rhs.length() {
          if rule.rhs[k] is NonTerm(nt) {
            full_kids.push(build_eps_sppf(nt, i, []))
          }
        }
        let sym_ref = intern_sppf(rule.lhs, false, "", gss[origin_gid].level, i)
        let packed : PackedNode = {
          rule_id: rule.id,
          priority: rule.priority,
          children: full_kids,
        }
        if !sppf_nodes[sym_ref.id].alternatives.contains(packed) {
          sppf_nodes[sym_ref.id].alternatives.push(packed)
        }
        if table[gss[origin_gid].state].gotos.get(rule.lhs) is Some(gst) {
          let (dst_gid, created) = get_or_create_gss(i, gst)
          let edge = (origin_gid, sym_ref)
          if !gss[dst_gid].edges.contains(edge) {
            if !created && !gss[dst_gid].edges.is_empty() {
              merges = merges + 1
            }
            gss[dst_gid].edges.push(edge)
            if created {
              enqueue_node(dst_gid)
            } else if table[gst].reduces.get(la) is Some(reds) {
              for pair in reds {
                let (rrid, rplen) = pair
                if rplen > 0 {
                  let rk = "\{dst_gid}:\{rrid}:\{rplen}:\{origin_gid}:\{sym_ref.id}"
                  if !rseen.contains(rk) {
                    rseen[rk] = true
                    rqueue.push(
                      (dst_gid, rrid, rplen, origin_gid, Some(sym_ref)),
                    )
                  }
                }
              }
            }
          }
        }
      }
    }

    if i < n && !squeue.is_empty() {
      let tok_ref = intern_sppf(tokens[i].0, true, tokens[i].1, i, i + 1)
      max_pos = i + 1
      for sh in squeue {
        let (from_gid, next_st) = sh
        let (dst_gid, created) = get_or_create_gss(i + 1, next_st)
        let edge = (from_gid, tok_ref)
        if !gss[dst_gid].edges.contains(edge) {
          if !created && !gss[dst_gid].edges.is_empty() {
            merges = merges + 1
          }
          gss[dst_gid].edges.push(edge)
        }
      }
    }
  }

  let mut accepted = false
  for st, _ in levels[n] {
    if table[st].accepts {
      accepted = true
      break
    }
  }
  let stats : RnglrStats = {
    gss_nodes: gss.length(),
    gss_merges: merges,
    sppf_nodes: sppf_nodes.length(),
  }
  let root_key = "\{self.start}:false:0:\{n}:"
  match (accepted, sppf_map.get(root_key)) {
    (true, Some(rid)) =>
      (
        {
          value: Some({ nodes: sppf_nodes, root: Some({ id: rid, }), }),
          diagnostics: [],
        },
        stats,
      )
    _ => {
      let span = @psec.Span::new(file, max_pos, max_pos + 1)
      let diag = @psec.Diagnostic::error(
        "RNGLR parse failed near token offset \{max_pos}",
        code="G0002",
      ).with_label(span, "unexpected token")
      ({ value: None, diagnostics: [diag], }, stats)
    }
  }
}

///|
/// Table-driven right-nulled-safe RNGLR parser returning an SPPF `ParseForest`.
pub fn CfgGrammar::parse_rnglr(
  self : CfgGrammar,
  tokens : ArrayView[(String, String)],
  file~ : @psec.FileId = { id: 0, },
) -> @psec.ParseOutput[ParseForest] {
  self.parse_rnglr_with_stats(tokens, file~).0
}
