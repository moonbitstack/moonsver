// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
#proof_pure
fn prec_lt(
  a1 : Int32,
  a2 : Int32,
  a3 : Int32,
  b1 : Int32,
  b2 : Int32,
  b3 : Int32,
) -> Bool {
  a1 < b1 || (a1 == b1 && a2 < b2) || (a1 == b1 && a2 == b2 && a3 < b3)
}

///|
#proof_pure
fn in_span(x : Int32, lo : Int32, hi : Int32) -> Bool {
  lo <= x && x < hi
}

///|
#proof_pure
fn bool_iff(a : Bool, b : Bool) -> Bool {
  (a && b) || (!a && !b)
}

///|
#proof_pure
fn max_i32(a : Int32, b : Int32) -> Int32 {
  if a >= b {
    a
  } else {
    b
  }
}

///|
#proof_pure
fn min_i32(a : Int32, b : Int32) -> Int32 {
  if a <= b {
    a
  } else {
    b
  }
}

///|
/// 1. Bumping major strictly increases precedence and resets minor and patch.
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
/// 2. Bumping minor strictly increases precedence and preserves major.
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
/// 3. Semantic version triple precedence is transitive.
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
  proof_require: prec_lt(a1, a2, a3, b1, b2, b3) &&
  prec_lt(b1, b2, b3, c1, c2, c3),
  proof_ensure: res => res == true,
} {
  prec_lt(a1, a2, a3, c1, c2, c3)
}

///|
/// 4. De Morgan union complement law over half-open intervals.
pub fn law_demorgan_union(
  x : Int32,
  a_lo : Int32,
  a_hi : Int32,
  b_lo : Int32,
  b_hi : Int32,
) -> Bool where {
  proof_ensure: res => res == true,
} {
  let in_a = in_span(x, a_lo, a_hi)
  let in_b = in_span(x, b_lo, b_hi)
  bool_iff(!(in_a || in_b), !in_a && !in_b)
}

///|
/// 5. De Morgan intersection complement law over half-open intervals.
pub fn law_demorgan_intersect(
  x : Int32,
  a_lo : Int32,
  a_hi : Int32,
  b_lo : Int32,
  b_hi : Int32,
) -> Bool where {
  proof_ensure: res => res == true,
} {
  let in_a = in_span(x, a_lo, a_hi)
  let in_b = in_span(x, b_lo, b_hi)
  bool_iff(!(in_a && in_b), !in_a || !in_b)
}

///|
/// 6. Half-open interval intersection is equivalent to dual `satisfies`.
pub fn law_intersect_satisfies(
  x : Int32,
  a_lo : Int32,
  a_hi : Int32,
  b_lo : Int32,
  b_hi : Int32,
) -> Bool where {
  proof_ensure: res => res == true,
} {
  let lo = max_i32(a_lo, b_lo)
  let hi = min_i32(a_hi, b_hi)
  bool_iff(in_span(x, lo, hi), in_span(x, a_lo, a_hi) && in_span(x, b_lo, b_hi))
}

///|
/// 7. Half-open interval difference splits into left and right residual spans.
pub fn law_interval_difference(
  x : Int32,
  a_lo : Int32,
  a_hi : Int32,
  b_lo : Int32,
  b_hi : Int32,
) -> Bool where {
  proof_require: a_lo <= a_hi && b_lo <= b_hi,
  proof_ensure: res => res == true,
} {
  let lhs = in_span(x, a_lo, a_hi) && !in_span(x, b_lo, b_hi)
  let left = in_span(x, a_lo, min_i32(a_hi, b_lo))
  let right = in_span(x, max_i32(a_lo, b_hi), a_hi)
  bool_iff(lhs, left || right)
}

///|
/// 8. CDCL unit-propagation narrowing is monotone: bounds tighten and membership shrinks.
pub fn law_unit_prop_monotone(
  x : Int32,
  cur_lo : Int32,
  cur_hi : Int32,
  add_lo : Int32,
  add_hi : Int32,
) -> Bool where {
  proof_ensure: res => res == true,
} {
  let new_lo = max_i32(cur_lo, add_lo)
  let new_hi = min_i32(cur_hi, add_hi)
  let bounds_tight = new_lo >= cur_lo && new_hi <= cur_hi
  let subset_ok = !in_span(x, new_lo, new_hi) || in_span(x, cur_lo, cur_hi)
  bounds_tight && subset_ok
}

///|
/// 9. Subset inclusion over non-empty half-open intervals is transitive.
pub fn law_subset_transitive(
  a_lo : Int32,
  a_hi : Int32,
  b_lo : Int32,
  b_hi : Int32,
  c_lo : Int32,
  c_hi : Int32,
) -> Bool where {
  proof_require: a_lo < a_hi &&
  b_lo <= a_lo &&
  a_hi <= b_hi &&
  c_lo <= b_lo &&
  b_hi <= c_hi,
  proof_ensure: res => res == true,
} {
  c_lo <= a_lo && a_hi <= c_hi
}
