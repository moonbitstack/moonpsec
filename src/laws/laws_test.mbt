// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "parser combinator laws" {
  assert_true(@laws.law_match_span_ordered(2, 5, 10))
  assert_true(@laws.law_lookahead_zero_consume(4, 4))
  assert_true(@laws.law_rep_count_nonneg(3))
}
