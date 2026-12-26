///|
fn make_v(maj : Int32, min : Int32, pat : Int32) -> @moonsver.Version {
  @moonsver.version(maj, min, pat)
}

///|
test "SV04: Version::total_cmp and free constructor sugar" {
  let v = @moonsver.version(1, 2, 3)
  assert_eq(v, @moonsver.Version::new(1, 2, 3))
  let a = parse_ok("1.0.0+build.1")
  let b = parse_ok("1.0.0+build.2")
  let c = parse_ok("1.0.0+build.10")
  assert_eq(a.precedence_cmp(b), 0)
  assert_true(a.total_cmp(b) < 0)
  assert_true(b.total_cmp(c) < 0)
  assert_eq(a.total_cmp(a), 0)
  let p = @moonsver.Version::from_parts(
    @bigint.BigInt::from_int(2),
    @bigint.BigInt::from_int(0),
    @bigint.BigInt::from_int(0),
    pre=[@moonsver.Identifier::alpha("rc"), @moonsver.Identifier::numeric(1)],
    build=["exp"],
  )
  assert_eq(p.to_string(), "2.0.0-rc.1+exp")
}

///|
test "SV05: Range Hash, Compare, and subscript indexing" {
  let r1 = range_ok("^1.2.3 || ^2.0.0")
  let r2 = range_ok("^1.2.3 || ^2.0.0")
  let r3 = range_ok("^3.0.0")
  assert_true(r1[0] == r1.sets()[0])
  assert_true(r1[1] == r1.sets()[1])
  assert_eq(r1.hash(), r2.hash())
  assert_eq(r1.compare(r2), 0)
  assert_true(r1.compare(r3) != 0)
  let m : Map[@moonsver.Range, String] = Map([])
  m[r1] = "ok"
  assert_eq(m.get(r2), Some("ok"))
}

///|
test "SV06: Syntax::resolve with @moonknob.Merge" {
  // Same value passed twice produces zero false clash.
  let warnings : Array[String] = []
  let cargo = @moonsver.Syntax::cargo()
  let same = @moonsver.Syntax::resolve(
    base=cargo,
    allow_v_prefix=false,
    default_op=Caret,
    clash=Warn(msg => warnings.push(msg)),
  )
  assert_true(same == cargo)
  assert_eq(warnings.length(), 0)

  // Conflicting override triggers Warn with callsite SourceLoc and wins=Extra.
  let overridden = @moonsver.Syntax::resolve(
    base=cargo,
    allow_v_prefix=true,
    prerelease_policy=Always,
    wins=Extra,
    clash=Warn(msg => warnings.push(msg)),
  )
  assert_true(overridden.allow_v_prefix)
  assert_eq(overridden.prerelease_policy, @moonsver.Always)
  assert_eq(warnings.length(), 1)
  assert_true(warnings[0].contains("allow_v_prefix"))
  assert_true(warnings[0].contains("interval_test.mbt"))

  // wins=Base keeps base settings while still reporting clash.
  let kept = @moonsver.Syntax::resolve(base=cargo, default_op=Exact, wins=Base)
  assert_true(kept.default_op == @moonsver.Caret)
}

///|
test "SV09: IntervalSet boolean algebra and endpoint inclusion" {
  let a = @moonsver.IntervalSet::range(
    Included(make_v(1, 0, 0)),
    Excluded(make_v(2, 0, 0)),
  )
  let b = @moonsver.IntervalSet::range(
    Included(make_v(2, 0, 0)),
    Included(make_v(3, 0, 0)),
  )
  let u = a | b
  assert_eq(u.spans().length(), 1)
  assert_true(u.contains(make_v(1, 0, 0)))
  assert_true(u.contains(make_v(2, 0, 0)))
  assert_true(u.contains(make_v(3, 0, 0)))
  assert_false(u.contains(make_v(0, 9, 9)))
  assert_false(u.contains(make_v(3, 0, 1)))
  assert_true(a.is_disjoint(b))
  assert_false(a.overlaps(b))
  assert_true(a.is_subset(u))
  assert_true(b.is_subset(u))

  // Endpoint inclusion vs exclusion at exact boundary
  let excl = @moonsver.IntervalSet::range(
    Excluded(make_v(1, 0, 0)),
    Excluded(make_v(2, 0, 0)),
  )
  assert_false(excl.contains(make_v(1, 0, 0)))
  assert_true(excl.contains(make_v(1, 0, 1)))
  assert_false(excl.contains(make_v(2, 0, 0)))

  // Complement and De Morgan laws
  assert_eq((a | b).complement(), a.complement() & b.complement())
  assert_eq((a & b).complement(), a.complement() | b.complement())
  assert_eq(a.complement().complement(), a)
  assert_eq(u - b, a)
  assert_true((u - u).is_empty())

  // Singleton hole: complement of {1.5.0} has two disjoint spans
  let hole = @moonsver.IntervalSet::singleton(make_v(1, 5, 0)).complement()
  assert_eq(hole.spans().length(), 2)
  assert_false(hole.contains(make_v(1, 5, 0)))
  assert_true(hole.contains(make_v(1, 4, 9)))
  assert_true(hole.contains(make_v(1, 5, 1)))
}

///|
fn next_rng(seed : Ref[UInt64]) -> Int32 {
  seed.val = seed.val * 6364136223846793005UL + 1442695040888963407UL
  ((seed.val >> 33) & 0x7FFFFFFFUL).to_int()
}

///|
fn rand_bound(
  seed : Ref[UInt64],
  pool : Array[@moonsver.Version],
) -> @moonsver.Bound[@moonsver.Version] {
  let k = next_rng(seed) % 5
  if k == 0 {
    @moonsver.Unbounded
  } else {
    let v = pool[next_rng(seed) % pool.length()]
    if k % 2 == 1 {
      @moonsver.Included(v)
    } else {
      @moonsver.Excluded(v)
    }
  }
}

///|
fn rand_interval_set(
  seed : Ref[UInt64],
  pool : Array[@moonsver.Version],
) -> @moonsver.IntervalSet {
  let count = 1 + next_rng(seed) % 3
  let mut acc = @moonsver.IntervalSet::empty()
  for _ in 0..<count {
    acc = acc |
      @moonsver.IntervalSet::range(
        rand_bound(seed, pool),
        rand_bound(seed, pool),
      )
  }
  acc
}

///|
test "SV09: 10000 randomized (A | B) - C checks matching Range::satisfies" {
  let pool : Array[@moonsver.Version] = [
    parse_ok("0.0.0"),
    parse_ok("0.1.0-alpha"),
    parse_ok("0.1.0"),
    parse_ok("1.0.0-alpha"),
    parse_ok("1.0.0"),
    parse_ok("1.2.0"),
    parse_ok("1.2.3"),
    parse_ok("1.5.0-rc.1"),
    parse_ok("2.0.0"),
    parse_ok("3.0.0"),
  ]
  let seed : Ref[UInt64] = { val: 0xC0FFEE123456789UL, }
  for _ in 0..<10000 {
    let a = rand_interval_set(seed, pool)
    let b = rand_interval_set(seed, pool)
    let c = rand_interval_set(seed, pool)
    let expr = (a | b) - c
    let ra = @moonsver.Range::of_intervals(a, policy=Always)
    let rb = @moonsver.Range::of_intervals(b, policy=Always)
    let rc = @moonsver.Range::of_intervals(c, policy=Always)
    let rexpr = (ra | rb) - rc
    // Check De Morgan & membership homomorphism on a sampled point each trial
    let v = pool[next_rng(seed) % pool.length()]
    let want = (a.contains(v) || b.contains(v)) && !c.contains(v)
    assert_eq(expr.contains(v), want)
    assert_eq(rexpr.satisfies(v), want)
    assert_eq(rexpr.to_intervals(), expr)
  }
}

///|
test "SV10: Range::simplify and format_short preserve satisfaction" {
  let probes : Array[@moonsver.Version] = [
    parse_ok("0.9.9"),
    parse_ok("1.0.0"),
    parse_ok("1.2.3-alpha"),
    parse_ok("1.2.3-beta"),
    parse_ok("1.2.3"),
    parse_ok("1.5.0"),
    parse_ok("2.0.0"),
    parse_ok("2.5.0"),
    parse_ok("3.0.0"),
  ]
  let cases = [
    ">=1.0.0 <2.0.0 || >=2.0.0 <3.0.0", ">=1.0.0 >=1.2.3 <3.0.0 <2.0.0", "1.2.3 || 1.2.3",
    ">=1.0.0 <2.0.0 || >=1.5.0 <2.5.0", ">=1.0.0 <2.0.0 || >=1.2.3-alpha <1.3.0",
    "<2.0.0 || >=1.0.0",
  ]
  for text in cases {
    let r = range_ok(text)
    let simp = r.simplify()
    for v in probes {
      assert_eq(simp.satisfies(v), r.satisfies(v), msg="\{text} on \{v}")
    }
    let c_orig = r.sets().fold(init=0, (a, s) => a + s.comparators.length())
    let c_simp = simp.sets().fold(init=0, (a, s) => a + s.comparators.length())
    assert_true(c_simp <= c_orig)
  }
  assert_eq(range_ok(">=1.2.3 <2.0.0").format_short(), "^1.2.3")
  assert_eq(range_ok(">=1.2.3 <1.3.0").format_short(), "~1.2.3")
  assert_eq(range_ok(">=1.2.3 <=2.3.4").format_short(), "1.2.3 - 2.3.4")
  assert_eq(
    range_ok(">=1.2.3 <2.0.0").format_short(syntax=@moonsver.Syntax::cargo()),
    "1.2.3",
  )
  // Ruby != collapse
  let ne_range = range_ok("<1.2.3 || >1.2.3")
  let ruby_simp = ne_range.simplify(syntax=@moonsver.Syntax::ruby())
  assert_eq(ruby_simp.to_string(), "!=1.2.3")
}
