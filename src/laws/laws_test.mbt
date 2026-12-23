// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "semver precedence laws" {
  assert_true(@laws.law_bump_major_strict(1, 2, 3))
  assert_true(@laws.law_bump_minor_strict(1, 2, 3))
  assert_true(@laws.law_precedence_transitive(1, 0, 0, 1, 2, 0, 2, 0, 0))
}
