///|
fn v(s : String) -> @moonsver.Version raise {
  @moonsver.Version::parse(s)
}

///|
test "SV14+SV15: Highest vs Go MVS Minimal strategy divergence on diamond graph" {
  let p = @solve.OfflineDependencyProvider::new()
  p.add_str("root", "1.0.0", Map([("a", ">=1.0.0"), ("b", ">=1.0.0")]))
  p.add_str("a", "1.0.0", Map([("c", ">=1.1.0, <2.0.0")]))
  p.add_str("a", "1.2.0", Map([("c", ">=1.1.0, <2.0.0")]))
  p.add_str("b", "1.0.0", Map([("c", ">=1.2.0, <2.0.0")]))
  p.add_str("b", "1.3.0", Map([("c", ">=1.2.0, <2.0.0")]))
  p.add_str("c", "1.0.0", Map([]))
  p.add_str("c", "1.1.0", Map([]))
  p.add_str("c", "1.2.0", Map([]))
  p.add_str("c", "1.5.0", Map([]))

  // Cargo/npm Highest strategy picks newest compatible versions
  let hi = @solve.resolve(p, "root", v("1.0.0"), strategy=Highest)
  @solve.verify_solution(p, "root", v("1.0.0"), hi)
  assert_eq(hi["a"].to_string(), "1.2.0")
  assert_eq(hi["b"].to_string(), "1.3.0")
  assert_eq(hi["c"].to_string(), "1.5.0")

  // Go MVS Minimal strategy converges to oldest compatible lower bound
  let lo = @solve.resolve(p, "root", v("1.0.0"), strategy=Minimal)
  @solve.verify_solution(p, "root", v("1.0.0"), lo)
  assert_eq(lo["a"].to_string(), "1.0.0")
  assert_eq(lo["b"].to_string(), "1.0.0")
  assert_eq(lo["c"].to_string(), "1.2.0")
}

///|
test "SV15: PubGrub CDCL backjumping on diamond conflict and prerelease backtracking" {
  // Backtrack from a@2.0.0 -> a@1.0.0 because a@2.0.0 conflicts with b@1.0.0 on c
  let p = @solve.OfflineDependencyProvider::new()
  p.add_str("root", "1.0.0", Map([("a", ">=1.0.0"), ("b", "=1.0.0")]))
  p.add_str("a", "2.0.0", Map([("c", "^2.0.0")]))
  p.add_str("a", "1.0.0", Map([("c", "^1.0.0")]))
  p.add_str("b", "1.0.0", Map([("c", "^1.0.0")]))
  p.add_str("c", "1.5.0", Map([]))
  p.add_str("c", "2.0.0", Map([]))
  let sol = @solve.resolve(p, "root", v("1.0.0"))
  @solve.verify_solution(p, "root", v("1.0.0"), sol)
  assert_eq(sol["a"].to_string(), "1.0.0")
  assert_eq(sol["c"].to_string(), "1.5.0")

  // Prerelease policy SameTuple: a@2.0.0 requires b ^1.0.0, but b only has 1.2.0-beta!
  // Solver must reject 1.2.0-beta and backtrack to a@1.0.0 which uses b@0.9.0.
  let p2 = @solve.OfflineDependencyProvider::new()
  p2.add_str("root", "1.0.0", Map([("a", ">=1.0.0")]))
  p2.add_str("a", "2.0.0", Map([("b", "^1.0.0")]))
  p2.add_str("a", "1.0.0", Map([("b", "^0.9.0")]))
  p2.add_str("b", "1.2.0-beta", Map([]))
  p2.add_str("b", "0.9.1", Map([]))
  let sol2 = @solve.resolve(p2, "root", v("1.0.0"))
  @solve.verify_solution(p2, "root", v("1.0.0"), sol2)
  assert_eq(sol2["a"].to_string(), "1.0.0")
  assert_eq(sol2["b"].to_string(), "0.9.1")
}

///|
test "SV16: LockedProvider minimal upgrade perturbation and SolverLimits cutoff" {
  let base = @solve.OfflineDependencyProvider::new()
  base.add_str("root", "1.0.0", Map([("a", "^1.0.0"), ("b", "^1.0.0")]))
  base.add_str("a", "1.0.0", Map([]))
  base.add_str("a", "1.5.0", Map([]))
  base.add_str("b", "1.0.0", Map([]))
  base.add_str("b", "1.9.0", Map([]))

  let locked : Map[String, @moonsver.Version] = Map([
    ("a", v("1.0.0")),
    ("b", v("1.0.0")),
  ])
  let dec = @solve.LockedProvider::new(base, locked, upgrade_targets=["a"])
  let sol = @solve.resolve(dec, "root", v("1.0.0"))
  @solve.verify_solution(base, "root", v("1.0.0"), sol)
  assert_eq(sol["a"].to_string(), "1.5.0")
  assert_eq(sol["b"].to_string(), "1.0.0")

  // SolverLimits::resolve via @moonknob.Merge
  let warns : Array[String] = []
  let lim = @solve.SolverLimits::resolve(
    max_steps=5,
    max_clauses=20,
    clash=Warn(m => warns.push(m)),
  )
  assert_eq(lim.max_steps, 5)
  assert_eq(lim.max_clauses, 20)
  assert_eq(warns.length(), 1)

  // Adversarial pigeonhole-like conflicting chain exceeds max_steps=5 cleanly
  let bomb = @solve.OfflineDependencyProvider::new()
  bomb.add_str("root", "1.0.0", Map([("p0", ">=1.0.0")]))
  for i in 0..<8 {
    let cur = "p\{i}"
    let nxt = "p\{i + 1}"
    for ver in 1..<=4 {
      bomb.add_str(cur, "\{ver}.0.0", Map([(nxt, ">=1.0.0")]))
    }
  }
  bomb.add_str("p8", "1.0.0", Map([("missing", "^9.0.0")]))
  let hit = try {
    let _ = @solve.resolve(bomb, "root", v("1.0.0"), limits=lim)
    false
  } catch {
    @solve.Exceeded(_) => true
    _ => false
  }
  assert_true(hit)
}

///|
struct CustomJsonFormatter {}

///|
impl @solve.ConflictFormatter for CustomJsonFormatter with fn format_external(
  _,
  cause,
  _,
) {
  match cause {
    Root(p, _) => "EXT:root:\{p}"
    NoVersions(p, _) => "EXT:novers:\{p}"
    Dep(p, _, d, _) => "EXT:dep:\{p}->\{d}"
    Custom(p, _, r) => "EXT:custom:\{p}:\{r}"
    Derived(_, _) => "EXT:derived"
  }
}

///|
test "SV17+SV18: Unsatisfiable DerivationTree, formatters, and dual-certificate verification" {
  // Shared-conflict diamond: root depends on left and right, both conflict on core
  let p = @solve.OfflineDependencyProvider::new()
  p.add_str("root", "1.0.0", Map([("left", "^1.0.0"), ("right", "^1.0.0")]))
  p.add_str("left", "1.0.0", Map([("core", "^1.0.0")]))
  p.add_str("right", "1.0.0", Map([("core", "^2.0.0")]))
  p.add_str("core", "1.0.0", Map([]))
  p.add_str("core", "2.0.0", Map([]))

  let tree : @solve.DerivationTree = try {
    let _ = @solve.resolve(p, "root", v("1.0.0"))
    fail("expected Unsatisfiable")
  } catch {
    @solve.Unsatisfiable(t) => t
    e => fail("unexpected error: \{e}")
  }

  // Independent UNSAT certificate check must PASS on genuine derivation tree
  @solve.verify_unsat_tree(tree, root="root", root_version=v("1.0.0"))

  // English, Bilingual (zh), Tree, JSON, and custom ConflictFormatter
  let en = tree.format_with(@solve.EnglishFormatter::new())
  let zh = tree.format_with(@solve.BilingualFormatter::new(lang="zh"))
  let tr = tree.format_with(@solve.TreeFormatter::new())
  let custom = tree.format_with(
    (CustomJsonFormatter::{ } : CustomJsonFormatter),
  )
  assert_true(en.contains("Because"))
  assert_true(zh.contains("因为"))
  assert_true(tr.contains("├──") || tr.contains("└──"))
  assert_true(custom.contains("EXT:"))
  assert_true(Json::stringify(tree.to_json()).contains("\"derived\""))

  // SV18 tamper detection #1: forged solution with bad version MUST be rejected
  let good = @solve.OfflineDependencyProvider::new()
  good.add_str("root", "1.0.0", Map([("lib", "^1.0.0")]))
  good.add_str("lib", "1.2.0", Map([]))
  good.add_str("lib", "2.0.0", Map([]))
  let forged_sol : Map[String, @moonsver.Version] = Map([
    ("root", v("1.0.0")),
    ("lib", v("2.0.0")),
  ])
  let sol_rejected = try {
    @solve.verify_solution(good, "root", v("1.0.0"), forged_sol)
    false
  } catch {
    @solve.ProviderFailed(_) => true
    _ => false
  }
  assert_true(sol_rejected)

  // SV18 tamper detection #2: forged DerivationTree with shrunken NoVersions leaf MUST be rejected
  let bad_leaf = @solve.External(
    NoVersions("core", @moonsver.IntervalSet::singleton(v("1.0.0"))),
    Map([("core", Positive(@moonsver.IntervalSet::singleton(v("1.0.0"))))]),
  )
  let dep_leaf = @solve.External(
    Dep(
      "left",
      @moonsver.IntervalSet::singleton(v("1.0.0")),
      "core",
      @moonsver.Range::parse("^1.0.0").to_intervals(),
    ),
    Map([
      ("left", Positive(@moonsver.IntervalSet::singleton(v("1.0.0")))),
      ("core", Negative(@moonsver.Range::parse("^1.0.0").to_intervals())),
    ]),
  )
  let forged_tree = @solve.DerivationTree::Derived({
    terms: Map([
      (
        "left",
        @solve.Term::Positive(@moonsver.IntervalSet::singleton(v("1.0.0"))),
      ),
    ]),
    cause1: bad_leaf,
    cause2: dep_leaf,
    shared_id: None,
  })
  let unsat_rejected = try {
    @solve.verify_unsat_tree(forged_tree)
    false
  } catch {
    @solve.ProviderFailed(_) => true
    _ => false
  }
  assert_true(unsat_rejected)
}

///|
struct SolveCalVer {}

///|
impl @moonsver.VersionDialect for SolveCalVer with fn parse_version(_, input) {
  let parts : Array[String] = []
  for seg in input.trim().to_owned().split(".") {
    parts.push(seg.to_owned())
  }
  if parts.length() != 2 {
    raise @moonsver.Refused::Range(at=0, "expected YYYY.MM")
  }
  let parse2 = fn(s : String) -> Int32 raise @moonsver.Refused {
    let mut n = 0
    for c in s {
      if c < '0' || c > '9' {
        raise @moonsver.Refused::Number(at=0, "bad digit")
      }
      n = n * 10 + (c.to_int() - '0'.to_int())
    }
    n
  }
  @moonsver.Version::new(parse2(parts[0]), parse2(parts[1]), 0)
}

///|
impl @moonsver.VersionDialect for SolveCalVer with fn parse_range(self, input) {
  let s = input.trim().to_owned()
  if s.has_prefix(">=") {
    let lo = @moonsver.VersionDialect::parse_version(self, s[2:])
    return @moonsver.Range::of_intervals(
      @moonsver.IntervalSet::range(Included(lo), Unbounded),
      policy=Always,
    )
  }
  let v = @moonsver.VersionDialect::parse_version(self, s[:])
  @moonsver.Range::of_intervals(
    @moonsver.IntervalSet::singleton(v),
    policy=Always,
  )
}

///|
test "SV12+SV17: custom CalVerDialect solves end-to-end and shared branch numbers" {
  let syn = @moonsver.Syntax::custom(
    (SolveCalVer::{ } : SolveCalVer),
    name="calver",
  )
  let p = @solve.OfflineDependencyProvider::new()
  p.add_str("app", "2026.01", Map([("tz", ">=2026.02")]), syntax=syn)
  p.add_str("tz", "2026.01", Map([]), syntax=syn)
  p.add_str("tz", "2026.06", Map([]), syntax=syn)
  let rv = @moonsver.Version::parse("2026.01", syntax=syn)
  let sol = @solve.resolve(p, "app", rv)
  @solve.verify_solution(p, "app", rv, sol)
  assert_eq(sol["tz"].to_string(), "2026.6.0")

  // Shared-branch numbering in DerivationTree when same lemma feeds two parents
  let leaf1 = @solve.Incompatibility::from_no_versions(
    "z",
    @moonsver.IntervalSet::singleton(v("1.0.0")),
  )
  let leaf2 = @solve.Incompatibility::from_dependency(
    "shared",
    @moonsver.IntervalSet::singleton(v("1.0.0")),
    "z",
    @moonsver.IntervalSet::singleton(v("1.0.0")),
  )
  let shared = @solve.Incompatibility::from_derived(
    Map([("shared", Positive(@moonsver.IntervalSet::singleton(v("1.0.0"))))]),
    leaf1,
    leaf2,
  )
  let top = @solve.Incompatibility::from_derived(
    Map([("root", Positive(@moonsver.IntervalSet::singleton(v("1.0.0"))))]),
    shared,
    shared,
  )
  let tree = @solve.DerivationTree::from_incompatibility(top)
  let rendered = tree.format_with(@solve.EnglishFormatter::new())
  assert_true(rendered.contains("(1)"))
}
