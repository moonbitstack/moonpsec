// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
pub fn law_match_span_ordered(
  start : Int32,
  end_pos : Int32,
  len : Int32,
) -> Bool where {
  proof_require: start >= 0 && start <= end_pos && end_pos <= len,
  proof_ensure: res => res == true,
} {
  start <= end_pos && end_pos <= len
}

///|
pub fn law_lookahead_zero_consume(
  pos : Int32,
  next_pos : Int32,
) -> Bool where {
  proof_require: pos >= 0 && next_pos == pos,
  proof_ensure: res => res == true,
} {
  next_pos == pos
}

///|
pub fn law_rep_count_nonneg(
  count : Int32,
) -> Bool where {
  proof_require: count >= 0,
  proof_ensure: res => res == true,
} {
  count >= 0
}

///|
pub fn law_choice_branch_valid(
  idx : Int32,
  num_alts : Int32,
) -> Bool where {
  proof_require: num_alts >= 1 && idx >= 0 && idx < num_alts,
  proof_ensure: res => res == true,
} {
  idx >= 0 && idx < num_alts
}

///|
pub fn law_memo_offset_nonneg(
  pos : Int32,
) -> Bool where {
  proof_require: pos >= 0,
  proof_ensure: res => res == true,
} {
  pos >= 0
}

///|
pub fn law_input_commit_monotonic(
  committed : Int32,
  restored : Int32,
  len : Int32,
) -> Bool where {
  proof_require: committed >= 0 && restored >= committed && restored <= len,
  proof_ensure: res => res == true,
} {
  restored >= committed && restored <= len
}

///|
pub fn law_hopcroft_partition_bound(
  min_states : Int32,
  unmin_states : Int32,
) -> Bool where {
  proof_require: min_states >= 1 && min_states <= unmin_states,
  proof_ensure: res => res == true,
} {
  min_states >= 1 && min_states <= unmin_states
}

///|
pub fn law_cst_len_additive(
  left_len : Int32,
  right_len : Int32,
  total_len : Int32,
) -> Bool where {
  proof_require: left_len >= 0 &&
  right_len >= 0 &&
  total_len == left_len + right_len,
  proof_ensure: res => res == true,
} {
  total_len == left_len + right_len
}

///|
pub fn law_sppf_span_contained(
  parent_start : Int32,
  child_start : Int32,
  child_end : Int32,
  parent_end : Int32,
) -> Bool where {
  proof_require: parent_start >= 0 &&
  parent_start <= child_start &&
  child_start <= child_end &&
  child_end <= parent_end,
  proof_ensure: res => res == true,
} {
  parent_start <= child_start && child_end <= parent_end
}
