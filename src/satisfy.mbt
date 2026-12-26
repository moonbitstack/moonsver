///|
/// Does the version satisfy this one comparator, ignoring the prerelease policy?
fn comparator_satisfies(c : Comparator, v : Version) -> Bool {
  let d = v.precedence_cmp(c.version)
  match c.op {
    Eq => d == 0
    Ne => d != 0
    Gt => d > 0
    Ge => d >= 0
    Lt => d < 0
    Le => d <= 0
  }
}

///|
/// Does the version satisfy this comparator set, prerelease policy included?
fn comparator_set_satisfies(
  set : ComparatorSet,
  v : Version,
  policy : PrereleasePolicy,
) -> Bool {
  if v.is_prerelease() {
    match policy {
      Never => return false
      SameTuple => {
        let mut anchored = false
        for c in set.comparators {
          if c.version.is_prerelease() && c.version.same_core(v) {
            anchored = true
          }
        }
        if !anchored {
          return false
        }
      }
      Always => ()
    }
  }
  for c in set.comparators {
    if !comparator_satisfies(c, v) {
      return false
    }
  }
  true
}

///|
/// Does the version fall inside the range?
///
/// The prerelease policy comes from the `Syntax` used to parse the range.
pub fn Range::satisfies(self : Range, version : Version) -> Bool {
  self.satisfies_with(version, self.policy)
}

///|
/// Does the version fall inside the range, with the policy overridden for this call?
pub fn Range::satisfies_with(
  self : Range,
  version : Version,
  policy : PrereleasePolicy,
) -> Bool {
  for set in self.sets {
    if comparator_set_satisfies(set, version, policy) {
      return true
    }
  }
  false
}

///|
/// The highest satisfying version, by precedence, with build metadata breaking ties.
pub fn Range::max_satisfying(
  self : Range,
  versions : Array[Version],
) -> Version? {
  let mut best : Version? = None
  for v in versions {
    if self.satisfies(v) {
      match best {
        None => best = Some(v)
        Some(b) => if v.compare(b) > 0 { best = Some(v) }
      }
    }
  }
  best
}

///|
/// The lowest satisfying version.
pub fn Range::min_satisfying(
  self : Range,
  versions : Array[Version],
) -> Version? {
  let mut best : Version? = None
  for v in versions {
    if self.satisfies(v) {
      match best {
        None => best = Some(v)
        Some(b) => if v.compare(b) < 0 { best = Some(v) }
      }
    }
  }
  best
}

///|
/// Every satisfying version, sorted ascending by precedence.
pub fn Range::satisfying(
  self : Range,
  versions : Array[Version],
) -> Array[Version] {
  let out : Array[Version] = []
  for v in versions {
    if self.satisfies(v) {
      out.push(v)
    }
  }
  out.sort()
  out
}

///|
/// Convenience wrapper: parse two strings and check whether the version satisfies.
///
/// Both strings are read with the same grammar, the version through `Version::parse`.
pub fn satisfies(
  version : String,
  range : String,
  syntax~ : Syntax = Syntax::npm(),
) -> Bool raise Refused {
  Range::parse(range, syntax~).satisfies(Version::parse(version, syntax~))
}

///|
/// Range boolean algebra and set-relation methods over normalized intervals.
pub fn Range::union(self : Range, other : Range) -> Range {
  Range::of_intervals(
    self.to_intervals() | other.to_intervals(),
    policy=self.policy,
  )
}

///|
pub fn Range::intersect(self : Range, other : Range) -> Range {
  Range::of_intervals(
    self.to_intervals() & other.to_intervals(),
    policy=self.policy,
  )
}

///|
pub fn Range::complement(self : Range) -> Range {
  Range::of_intervals(self.to_intervals().complement(), policy=self.policy)
}

///|
pub fn Range::difference(self : Range, other : Range) -> Range {
  Range::of_intervals(
    self.to_intervals() - other.to_intervals(),
    policy=self.policy,
  )
}

///|
pub fn Range::is_empty(self : Range) -> Bool {
  self.to_intervals().is_empty()
}

///|
pub fn Range::is_disjoint(self : Range, other : Range) -> Bool {
  self.to_intervals().is_disjoint(other.to_intervals())
}

///|
pub fn Range::is_subset(self : Range, other : Range) -> Bool {
  self.to_intervals().is_subset(other.to_intervals())
}

///|
pub fn Range::overlaps(self : Range, other : Range) -> Bool {
  self.to_intervals().overlaps(other.to_intervals())
}

///|
pub impl BitOr for Range with fn lor(self, other) {
  self.union(other)
}

///|
pub impl BitAnd for Range with fn land(self, other) {
  self.intersect(other)
}

///|
pub impl Sub for Range with fn sub(self, other) {
  self.difference(other)
}

///|
fn format_maven_range(r : Range) -> String {
  let iv = r.to_intervals()
  if iv.is_empty() {
    return "(0.0.0,0.0.0)"
  }
  iv
  .spans()
  .map(fn(sp) {
    if sp.lo is Included(a) && sp.hi is Included(b) && a.precedence_cmp(b) == 0 {
      "[\{a}]"
    } else {
      let l = match sp.lo {
        Unbounded => "("
        Included(v) => "[\{v}"
        Excluded(v) => "(\{v}"
      }
      let u = match sp.hi {
        Unbounded => ")"
        Included(v) => "\{v}]"
        Excluded(v) => "\{v})"
      }
      "\{l},\{u}"
    }
  })
  .join(",")
}

///|
/// Synthesize the shortest valid range text (`^`, `~`, hyphen or exact) under `syntax`.
pub fn Range::format_short(
  self : Range,
  syntax~ : Syntax = Syntax::npm(),
) -> String {
  let simp = self.simplify(syntax~)
  simp.sets
  .map(fn(set) {
    let cs = set.comparators
    if cs.is_empty() {
      "*"
    } else if cs.length() == 1 && cs[0].op == Op::Eq {
      if syntax.default_op == Exact {
        cs[0].version.to_string()
      } else {
        "=\{cs[0].version}"
      }
    } else if cs.length() == 2 && cs[0].op == Op::Ge && cs[1].op == Op::Lt {
      let (lo, hi) = (cs[0].version, cs[1].version)
      let c_hi = if lo.major.compare_int(0) > 0 {
        mk(lo.major + one(), zero(), zero())
      } else if lo.minor.compare_int(0) > 0 {
        mk(zero(), lo.minor + one(), zero())
      } else {
        mk(zero(), zero(), lo.patch + one())
      }
      if syntax.allow_caret && hi.precedence_cmp(c_hi) == 0 {
        if syntax.default_op == Caret {
          lo.to_string()
        } else {
          "^\{lo}"
        }
      } else if syntax.allow_tilde &&
        hi.precedence_cmp(mk(lo.major, lo.minor + one(), zero())) == 0 {
        "~\{lo}"
      } else {
        set.to_string()
      }
    } else if syntax.allow_hyphen_range &&
      cs.length() == 2 &&
      cs[0].op == Op::Ge &&
      cs[1].op == Op::Le {
      "\{cs[0].version} - \{cs[1].version}"
    } else {
      set.to_string()
    }
  })
  .join(" || ")
}
