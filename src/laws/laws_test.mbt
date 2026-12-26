// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "semver precedence, interval algebra, and unit-prop laws" {
  assert_true(@laws.law_bump_major_strict(1, 2, 3))
  assert_true(@laws.law_bump_minor_strict(1, 2, 3))
  assert_true(@laws.law_precedence_transitive(1, 0, 0, 1, 2, 0, 2, 0, 0))
  assert_true(@laws.law_demorgan_union(5, 1, 4, 6, 9))
  assert_true(@laws.law_demorgan_intersect(3, 1, 4, 2, 6))
  assert_true(@laws.law_intersect_satisfies(3, 1, 5, 2, 6))
  assert_true(@laws.law_interval_difference(1, 0, 10, 3, 7))
  assert_true(@laws.law_unit_prop_monotone(4, 1, 10, 3, 8))
  assert_true(@laws.law_subset_transitive(2, 5, 1, 8, 0, 10))
}
