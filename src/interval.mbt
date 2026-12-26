///|
/// An interval endpoint bound.
#derive(Eq, Compare, Hash, @debug.Debug)
pub(all) enum Bound[T] {
  Unbounded
  Included(T)
  Excluded(T)
}

///|
/// A single canonical non-empty interval over version precedence.
#derive(Eq, Compare, Hash, @debug.Debug)
pub(all) struct Span {
  lo : Bound[Version]
  hi : Bound[Version]
}

///|
/// Canonical union of sorted, disjoint, non-adjacent intervals over version precedence.
#derive(Eq, Compare, Hash, @debug.Debug)
pub struct IntervalSet {
  spans : Array[Span]
}

///|
fn norm_bound(b : Bound[Version]) -> Bound[Version] {
  match b {
    Unbounded => Unbounded
    Included(v) => Included(v.without_build())
    Excluded(v) => Excluded(v.without_build())
  }
}

///|
fn cmp_bound(a : Bound[Version], b : Bound[Version], lower : Bool) -> Int32 {
  let s = if lower { -1 } else { 1 }
  match (a, b) {
    (Unbounded, Unbounded) => 0
    (Unbounded, _) => s
    (_, Unbounded) => -s
    (Included(x), Included(y)) | (Excluded(x), Excluded(y)) =>
      x.precedence_cmp(y)
    (Included(x), Excluded(y)) =>
      match x.precedence_cmp(y) {
        0 => s
        c => c
      }
    (Excluded(x), Included(y)) =>
      match x.precedence_cmp(y) {
        0 => -s
        c => c
      }
  }
}

///|
fn span_nonempty(lo : Bound[Version], hi : Bound[Version]) -> Bool {
  match (lo, hi) {
    (Unbounded, _) | (_, Unbounded) => true
    (Included(a), Included(b)) => a.precedence_cmp(b) <= 0
    (Included(a) | Excluded(a), Included(b) | Excluded(b)) =>
      a.precedence_cmp(b) < 0
  }
}

///|
fn spans_mergeable(hi1 : Bound[Version], lo2 : Bound[Version]) -> Bool {
  match (hi1, lo2) {
    (Unbounded, _) | (_, Unbounded) => true
    (Excluded(a), Excluded(b)) => a.precedence_cmp(b) > 0
    (Included(a) | Excluded(a), Included(b) | Excluded(b)) =>
      a.precedence_cmp(b) >= 0
  }
}

///|
fn normalize_spans(raw : Array[Span]) -> IntervalSet {
  let valid : Array[Span] = []
  for s in raw {
    let (lo, hi) = (norm_bound(s.lo), norm_bound(s.hi))
    if span_nonempty(lo, hi) {
      valid.push({ lo, hi, })
    }
  }
  valid.sort_by((a, b) => {
    match cmp_bound(a.lo, b.lo, true) {
      0 => cmp_bound(a.hi, b.hi, false)
      c => c
    }
  })
  let merged : Array[Span] = []
  for s in valid {
    let n = merged.length()
    if n > 0 && spans_mergeable(merged[n - 1].hi, s.lo) {
      let last = merged[n - 1]
      let hi = if cmp_bound(last.hi, s.hi, false) >= 0 { last.hi } else { s.hi }
      merged[n - 1] = { lo: last.lo, hi, }
    } else {
      merged.push(s)
    }
  }
  { spans: merged, }
}

///|
pub fn IntervalSet::empty() -> IntervalSet {
  { spans: [], }
}

///|
pub fn IntervalSet::any() -> IntervalSet {
  { spans: [{ lo: Unbounded, hi: Unbounded, }], }
}

///|
pub fn IntervalSet::singleton(v : Version) -> IntervalSet {
  let u = v.without_build()
  { spans: [{ lo: Included(u), hi: Included(u), }], }
}

///|
pub fn IntervalSet::range(
  lo : Bound[Version],
  hi : Bound[Version],
) -> IntervalSet {
  normalize_spans([{ lo, hi, }])
}

///|
pub fn IntervalSet::spans(self : IntervalSet) -> ArrayView[Span] {
  self.spans[:]
}

///|
pub fn IntervalSet::is_empty(self : IntervalSet) -> Bool {
  self.spans.is_empty()
}

///|
pub fn IntervalSet::is_any(self : IntervalSet) -> Bool {
  self.spans.length() == 1 && self.spans[0] is { lo: Unbounded, hi: Unbounded, }
}

///|
pub fn IntervalSet::contains(self : IntervalSet, v : Version) -> Bool {
  self.spans.any(s => {
    let lo_ok = match s.lo {
      Unbounded => true
      Included(a) => v.precedence_cmp(a) >= 0
      Excluded(a) => v.precedence_cmp(a) > 0
    }
    lo_ok &&
    (match s.hi {
      Unbounded => true
      Included(b) => v.precedence_cmp(b) <= 0
      Excluded(b) => v.precedence_cmp(b) < 0
    })
  })
}

///|
pub fn IntervalSet::union(
  self : IntervalSet,
  other : IntervalSet,
) -> IntervalSet {
  let all = self.spans.copy()
  all.append(other.spans)
  normalize_spans(all)
}

///|
pub fn IntervalSet::intersect(
  self : IntervalSet,
  other : IntervalSet,
) -> IntervalSet {
  let out : Array[Span] = []
  let mut i = 0
  let mut j = 0
  while i < self.spans.length() && j < other.spans.length() {
    let (a, b) = (self.spans[i], other.spans[j])
    let lo = if cmp_bound(a.lo, b.lo, true) >= 0 { a.lo } else { b.lo }
    let hi = if cmp_bound(a.hi, b.hi, false) <= 0 { a.hi } else { b.hi }
    if span_nonempty(lo, hi) {
      out.push({ lo, hi, })
    }
    if cmp_bound(a.hi, b.hi, false) <= 0 {
      i = i + 1
    } else {
      j = j + 1
    }
  }
  { spans: out, }
}

///|
fn flip_bound(b : Bound[Version]) -> Bound[Version] {
  match b {
    Unbounded => Unbounded
    Included(v) => Excluded(v)
    Excluded(v) => Included(v)
  }
}

///|
pub fn IntervalSet::complement(self : IntervalSet) -> IntervalSet {
  if self.spans.is_empty() {
    return IntervalSet::any()
  }
  let out : Array[Span] = []
  let mut cur : Bound[Version] = Unbounded
  for s in self.spans {
    if !(s.lo is Unbounded) {
      let hi = flip_bound(s.lo)
      if span_nonempty(cur, hi) {
        out.push({ lo: cur, hi, })
      }
    }
    if s.hi is Unbounded {
      return { spans: out, }
    }
    cur = flip_bound(s.hi)
  }
  out.push({ lo: cur, hi: Unbounded, })
  { spans: out, }
}

///|
pub fn IntervalSet::difference(
  self : IntervalSet,
  other : IntervalSet,
) -> IntervalSet {
  self.intersect(other.complement())
}

///|
pub fn IntervalSet::is_disjoint(
  self : IntervalSet,
  other : IntervalSet,
) -> Bool {
  self.intersect(other).is_empty()
}

///|
pub fn IntervalSet::is_subset(self : IntervalSet, other : IntervalSet) -> Bool {
  self.difference(other).is_empty()
}

///|
pub fn IntervalSet::overlaps(self : IntervalSet, other : IntervalSet) -> Bool {
  !self.is_disjoint(other)
}

///|
pub impl BitOr for IntervalSet with fn lor(self, other) {
  self.union(other)
}

///|
pub impl BitAnd for IntervalSet with fn land(self, other) {
  self.intersect(other)
}

///|
pub impl Sub for IntervalSet with fn sub(self, other) {
  self.difference(other)
}

///|
pub extend IntervalSet with Show::{to_string, output}

///|
pub impl Show for IntervalSet with fn to_string(self) {
  Range::of_intervals(self, policy=Always).to_string()
}

///|
/// Convert a `Range` into its canonical disjoint `IntervalSet`.
pub fn Range::to_intervals(self : Range) -> IntervalSet {
  if self.sets.is_empty() {
    return IntervalSet::any()
  }
  self.sets.fold(init=IntervalSet::empty(), (acc, set) => {
    acc |
    set.comparators.fold(init=IntervalSet::any(), (p, c) => {
      p & op_to_interval(c.op, c.version)
    })
  })
}

///|
/// Reconstruct a canonical `Range` from an `IntervalSet`.
pub fn Range::of_intervals(
  set : IntervalSet,
  policy~ : PrereleasePolicy = SameTuple,
) -> Range {
  if set.is_empty() {
    let z = Version::new(0, 0, 0)
    return {
      sets: [{ comparators: [cmp(Op::Lt, z), cmp(Op::Gt, z)], }],
      policy,
    }
  }
  let sets = set.spans.map(fn(s) {
    let cs : Array[Comparator] = []
    if s.lo is Included(a) && s.hi is Included(b) && a.precedence_cmp(b) == 0 {
      cs.push(cmp(Op::Eq, a))
    } else {
      if s.lo is Included(v) {
        cs.push(cmp(Op::Ge, v))
      }
      if s.lo is Excluded(v) {
        cs.push(cmp(Op::Gt, v))
      }
      if s.hi is Included(v) {
        cs.push(cmp(Op::Le, v))
      }
      if s.hi is Excluded(v) {
        cs.push(cmp(Op::Lt, v))
      }
    }
    ({ comparators: cs, } : ComparatorSet)
  })
  { sets, policy, }
}

///|
/// Minimize a `Range` into canonical minimal comparators while preserving satisfaction.
pub fn Range::simplify(self : Range, syntax~ : Syntax = Syntax::npm()) -> Range {
  let iv = self.to_intervals()
  let mut cand = Range::of_intervals(iv, policy=self.policy)
  if syntax.allow_ne &&
    iv.spans.length() == 2 &&
    iv.spans[0] is { lo: Unbounded, hi: Excluded(a), } &&
    iv.spans[1] is { lo: Excluded(b), hi: Unbounded, } &&
    a.precedence_cmp(b) == 0 {
    cand = { sets: [{ comparators: [cmp(Op::Ne, a)], }], policy: self.policy, }
  }
  let lost = self.policy == SameTuple &&
    self.sets.any(s => {
      s.comparators.any(c => {
        c.version.is_prerelease() &&
        (
          self.satisfies(c.version) != cand.satisfies(c.version) ||
          self.satisfies(c.version.inc(Prerelease)) !=
          cand.satisfies(c.version.inc(Prerelease))
        )
      })
    })
  let cnt = (r : Range) => {
    r.sets.fold(init=0, (a, s) => a + s.comparators.length())
  }
  if lost || cnt(cand) > cnt(self) {
    self
  } else {
    cand
  }
}
