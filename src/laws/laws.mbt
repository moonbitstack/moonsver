// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Bumping major strictly increases precedence and resets minor and patch.
pub fn law_bump_major_strict(
  maj : Int32,
  min : Int32,
  pat : Int32,
) -> Bool where {
  proof_require: maj >= 0 && maj < 2147483647 && min >= 0 && pat >= 0,
  proof_ensure: res => res == true,
} {
  let nm = maj + 1
  nm > maj || (nm == maj && 0 > min) || (nm == maj && 0 == min && 0 > pat)
}

///|
/// Bumping minor strictly increases precedence and preserves major.
pub fn law_bump_minor_strict(
  maj : Int32,
  min : Int32,
  pat : Int32,
) -> Bool where {
  proof_require: maj >= 0 && min >= 0 && min < 2147483647 && pat >= 0,
  proof_ensure: res => res == true,
} {
  let nmin = min + 1
  maj > maj ||
  (maj == maj && nmin > min) ||
  (maj == maj && nmin == min && 0 > pat)
}

///|
/// Semantic version triple precedence is transitive.
pub fn law_precedence_transitive(
  a1 : Int32,
  a2 : Int32,
  a3 : Int32,
  b1 : Int32,
  b2 : Int32,
  b3 : Int32,
  c1 : Int32,
  c2 : Int32,
  c3 : Int32,
) -> Bool where {
  proof_require: (
    a1 < b1 || (a1 == b1 && a2 < b2) || (a1 == b1 && a2 == b2 && a3 < b3)
  ) &&
  (b1 < c1 || (b1 == c1 && b2 < c2) || (b1 == c1 && b2 == c2 && b3 < c3)),
  proof_ensure: res => res == true,
} {
  a1 < c1 || (a1 == c1 && a2 < c2) || (a1 == c1 && a2 == c2 && a3 < c3)
}
