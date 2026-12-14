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
