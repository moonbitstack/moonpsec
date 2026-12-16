// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "bench moonpsec many(satisfy)" (b : @bench.T) {
  let p = @moonpsec.satisfy(fn(c) { c >= 'a' && c <= 'z' }).many()
  b.bench(fn() { b.keep(@moonpsec.run(p, "abcdefghij")) })
}

///|
test "Diagnostic::error_at captures caller SourceLoc" {
  let d = @moonpsec.Diagnostic::error_at("bad token", code="E1001")
  assert_eq(d.notes.length(), 1)
  assert_true(d.notes[0].contains("psec_bench_test.mbt"))
}
