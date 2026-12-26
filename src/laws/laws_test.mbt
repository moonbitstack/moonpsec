// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "parser combinator and frontend formal laws (13/13)" {
  assert_true(@laws.law_match_span_ordered(2, 5, 10))
  assert_true(@laws.law_lookahead_zero_consume(4, 4))
  assert_true(@laws.law_rep_count_nonneg(3))
  assert_true(@laws.law_choice_branch_valid(1, 3))
  assert_true(@laws.law_memo_offset_nonneg(0))
  assert_true(@laws.law_input_commit_monotonic(2, 4, 10))
  assert_true(@laws.law_hopcroft_partition_bound(3, 5))
  assert_true(@laws.law_cst_len_additive(4, 6, 10))
  assert_true(@laws.law_sppf_span_contained(0, 2, 5, 8))
  assert_true(@laws.law_tarjan_yao_no_collision(1, 2, 1))
  assert_true(@laws.law_wagner_graham_offset_shift(20, 35, 5, 10, 12))
  assert_true(@laws.law_fuel_depth_termination(100, 10, 256))
  assert_true(@laws.law_cpct_cost_nonneg(1, 1, 3))
}
