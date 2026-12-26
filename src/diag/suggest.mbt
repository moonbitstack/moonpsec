// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Computes the optimal string alignment (restricted Damerau-Levenshtein)
/// distance between two strings for "did you mean ...?" suggestions.
pub fn damerau_levenshtein(a : StringView, b : StringView) -> Int32 {
  let m = a.length()
  let n = b.length()
  if m == 0 {
    return n
  }
  if n == 0 {
    return m
  }
  let cols = n + 1
  let dp = Array::make((m + 1) * cols, 0)
  for i in 0..<=m {
    dp[i * cols] = i
  }
  for j in 0..<=n {
    dp[j] = j
  }
  for i in 1..<=m {
    for j in 1..<=n {
      let cost = if a.unsafe_get(i - 1) == b.unsafe_get(j - 1) { 0 } else { 1 }
      let del = dp[(i - 1) * cols + j] + 1
      let ins = dp[i * cols + (j - 1)] + 1
      let sub = dp[(i - 1) * cols + (j - 1)] + cost
      let mut best = if del < ins { del } else { ins }
      if sub < best {
        best = sub
      }
      if i > 1 &&
        j > 1 &&
        a.unsafe_get(i - 1) == b.unsafe_get(j - 2) &&
        a.unsafe_get(i - 2) == b.unsafe_get(j - 1) {
        let trans = dp[(i - 2) * cols + (j - 2)] + 1
        if trans < best {
          best = trans
        }
      }
      dp[i * cols + j] = best
    }
  }
  dp[m * cols + n]
}

///|
/// Returns the closest candidate within `max_dist` (default 2), or `None`.
pub fn did_you_mean(
  unknown : StringView,
  candidates : ArrayView[String],
  max_dist~ : Int32 = 2,
) -> String? {
  let mut best : String? = None
  let mut best_d = max_dist + 1
  for cand in candidates {
    let d = damerau_levenshtein(unknown, cand[:])
    if d < best_d {
      best_d = d
      best = Some(cand)
    }
  }
  best
}
