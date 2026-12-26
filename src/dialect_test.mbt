///|
test "SV11: Maven qualifier precedence and bracket ranges" {
  let syn = @moonsver.Syntax::maven()
  assert_true(@moonsver.Syntax::from_name("maven") == Some(syn))
  assert_eq(syn.name(), Some("maven"))
  let chain = [
    "1.0-alpha", "1.0-alpha-1", "1.0-beta", "1.0-milestone-1", "1.0-rc-1", "1.0-SNAPSHOT",
    "1.0", "1.0-sp", "1.0-sp-1", "1.0.1-alpha", "1.0.1",
  ]
  for i in 0..<(chain.length() - 1) {
    let lo = @moonsver.Version::parse(chain[i], syntax=syn)
    let hi = @moonsver.Version::parse(chain[i + 1], syntax=syn)
    assert_true(
      lo.precedence_cmp(hi) < 0,
      msg="Maven order failed: \{chain[i]} < \{chain[i + 1]}",
    )
  }
  // Equivalent final qualifiers
  assert_eq(
    @moonsver.Version::parse("1.0-final", syntax=syn).precedence_cmp(
      @moonsver.Version::parse("1.0-GA", syntax=syn),
    ),
    0,
  )
  // Bracket ranges
  assert_true(@moonsver.satisfies("1.0", "[1.0,2.0)", syntax=syn))
  assert_true(@moonsver.satisfies("1.9", "[1.0,2.0)", syntax=syn))
  assert_false(@moonsver.satisfies("2.0", "[1.0,2.0)", syntax=syn))
  assert_true(@moonsver.satisfies("0.9", "(,1.0]", syntax=syn))
  assert_true(@moonsver.satisfies("1.0", "(,1.0]", syntax=syn))
  assert_false(@moonsver.satisfies("1.1", "(,1.0]", syntax=syn))
  assert_true(@moonsver.satisfies("1.0", "[1.0]", syntax=syn))
  assert_false(@moonsver.satisfies("1.0.1", "[1.0]", syntax=syn))
  assert_true(@moonsver.satisfies("0.5", "(,1.0],[1.2,)", syntax=syn))
  assert_false(@moonsver.satisfies("1.1", "(,1.0],[1.2,)", syntax=syn))
  assert_true(@moonsver.satisfies("1.5", "(,1.0],[1.2,)", syntax=syn))
  let r = @moonsver.Range::parse("[1.0,2.0)", syntax=syn)
  assert_eq(r.format_with(syn), "[1.0.0,2.0.0)")
}

///|
test "SV11: PEP 440 epochs, dev/pre/post ordering and specifiers" {
  let syn = @moonsver.Syntax::pep440()
  assert_true(@moonsver.Syntax::from_name("pep440") == Some(syn))
  assert_eq(syn.name(), Some("pep440"))
  let chain = [
    "1.0.dev0", "1.0.dev1", "1.0a0.dev0", "1.0a0", "1.0a0.post0", "1.0b1", "1.0rc1",
    "1.0", "1.0.post0.dev0", "1.0.post0", "1.0.post1", "1.0.1.dev0", "1.0.1", "1!0.1.0",
  ]
  for i in 0..<(chain.length() - 1) {
    let lo = @moonsver.Version::parse(chain[i], syntax=syn)
    let hi = @moonsver.Version::parse(chain[i + 1], syntax=syn)
    assert_true(
      lo.precedence_cmp(hi) < 0,
      msg="PEP 440 order failed: \{chain[i]} < \{chain[i + 1]}",
    )
  }
  // Compatible release ~=
  assert_true(@moonsver.satisfies("1.4.2", "~=1.4.2", syntax=syn))
  assert_true(@moonsver.satisfies("1.4.9", "~=1.4.2", syntax=syn))
  assert_false(@moonsver.satisfies("1.5.0", "~=1.4.2", syntax=syn))
  assert_true(@moonsver.satisfies("1.9.0", "~=1.4", syntax=syn))
  assert_false(@moonsver.satisfies("2.0.0", "~=1.4", syntax=syn))
  // ~=1 with single segment must fail
  assert_true(
    attempt(() => @moonsver.Range::parse("~=1", syntax=syn)) is Failed(_),
  )
  // Arbitrary equality === and wildcard == / !=
  assert_true(@moonsver.satisfies("1.4.2", "===1.4.2", syntax=syn))
  assert_true(@moonsver.satisfies("1.4.7", "==1.4.*", syntax=syn))
  assert_false(@moonsver.satisfies("1.5.0", "==1.4.*", syntax=syn))
  assert_true(@moonsver.satisfies("1.5.0", ">=1.0, !=1.4.*, <2.0", syntax=syn))
  assert_false(@moonsver.satisfies("1.4.3", ">=1.0, !=1.4.*, <2.0", syntax=syn))
}

///|
test "SV11: Go Modules mandatory v prefix, +incompatible, and pseudo-versions" {
  let syn = @moonsver.Syntax::go_mod()
  assert_true(@moonsver.Syntax::from_name("go_mod") == Some(syn))
  assert_eq(syn.name(), Some("go_mod"))
  // Mandatory lowercase v prefix
  assert_true(
    attempt(() => @moonsver.Version::parse("1.2.3", syntax=syn)) is Failed(_),
  )
  assert_true(
    attempt(() => @moonsver.Version::parse("V1.2.3", syntax=syn)) is Failed(_),
  )
  let inc = @moonsver.Version::parse("v2.0.0+incompatible", syntax=syn)
  assert_eq(inc.build().to_owned(), ["incompatible"])
  assert_eq(
    inc.precedence_cmp(@moonsver.Version::parse("v2.0.0", syntax=syn)),
    0,
  )
  // Pseudo-version timestamp ordering
  let p1 = @moonsver.Version::parse(
    "v0.0.0-20191109021931-daa7c04131f5",
    syntax=syn,
  )
  let p2 = @moonsver.Version::parse(
    "v0.0.0-20200101000000-0123456789ab",
    syntax=syn,
  )
  let rel = @moonsver.Version::parse("v0.0.1", syntax=syn)
  assert_true(p1.precedence_cmp(p2) < 0)
  assert_true(p2.precedence_cmp(rel) < 0)
  // Bare v1.2.3 in Go MVS means >=v1.2.3
  assert_true(@moonsver.satisfies("v1.5.0", "v1.2.3", syntax=syn))
  assert_false(@moonsver.satisfies("v1.2.2", "v1.2.3", syntax=syn))
  let r = @moonsver.Range::parse(">=v1.2.0, <v2.0.0", syntax=syn)
  assert_eq(r.format_with(syn), ">=v1.2.0, <v2.0.0")
}

///|
/// External user-defined CalVer dialect (`YYYY.MM` / `YYYY.MM.MICRO` and `[A..B)`).
struct CalVerDialect {}

///|
impl @moonsver.VersionDialect for CalVerDialect with fn parse_version(_, input) {
  let s = input.trim().to_owned()
  let parts : Array[String] = []
  for seg in s.split(".") {
    parts.push(seg.to_owned())
  }
  if parts.length() < 2 || parts.length() > 3 {
    raise @moonsver.Refused::Range(at=0, "expected CalVer YYYY.MM[.MICRO]")
  }
  let y = @string.parse_int(parts[0]) catch {
    _ => raise @moonsver.Refused::Number(at=0, "bad CalVer year")
  }
  let m = @string.parse_int(parts[1]) catch {
    _ => raise @moonsver.Refused::Number(at=0, "bad CalVer month")
  }
  let p = if parts.length() == 3 {
    @string.parse_int(parts[2]) catch {
      _ => raise @moonsver.Refused::Number(at=0, "bad CalVer micro")
    }
  } else {
    0
  }
  if m < 1 || m > 12 {
    raise @moonsver.Refused::Range(at=0, "CalVer month must be 1..12")
  }
  @moonsver.Version::new(y, m, p)
}

///|
impl @moonsver.VersionDialect for CalVerDialect with fn parse_range(self, input) {
  let s = input.trim().to_owned()
  if s.has_prefix("[") && s.has_suffix(")") {
    let body = s[1:s.length() - 1].to_owned()
    match body.find("..") {
      Some(idx) => {
        let lo = @moonsver.VersionDialect::parse_version(self, body[:idx])
        let hi = @moonsver.VersionDialect::parse_version(self, body[idx + 2:])
        let iv = @moonsver.IntervalSet::range(Included(lo), Excluded(hi))
        return @moonsver.Range::of_intervals(iv, policy=Always)
      }
      None => ()
    }
  }
  let v = @moonsver.VersionDialect::parse_version(self, s[:])
  @moonsver.Range::of_intervals(
    @moonsver.IntervalSet::singleton(v),
    policy=Always,
  )
}

///|
impl @moonsver.VersionDialect for CalVerDialect with fn format_range(_, range) {
  let spans = range.to_intervals().spans()
  if spans.length() == 1 {
    if spans[0] is { lo: Included(a), hi: Excluded(b), } {
      return "[\{a.major()}.\{a.minor()}..\{b.major()}.\{b.minor()})"
    }
  }
  range.to_string()
}

///|
test "SV12: custom CalVerDialect integrates with parse, IntervalSet, and format" {
  let syn = @moonsver.Syntax::custom(
    (CalVerDialect::{ } : CalVerDialect),
    name="calver",
  )
  assert_eq(syn.name(), None)
  let v = @moonsver.Version::parse("2026.04.2", syntax=syn)
  assert_eq(v.to_string(), "2026.4.2")
  let r1 = @moonsver.Range::parse("[2026.01..2026.07)", syntax=syn)
  let r2 = @moonsver.Range::parse("[2026.04..2026.12)", syntax=syn)
  let inter = r1 & r2
  assert_true(inter.satisfies(v))
  assert_false(inter.satisfies(@moonsver.Version::parse("2026.02", syntax=syn)))
  assert_false(inter.satisfies(@moonsver.Version::parse("2026.07", syntax=syn)))
  assert_eq(inter.format_with(syn), "[2026.4..2026.7)")
  assert_true(
    attempt(() => @moonsver.Version::parse("2026.13", syntax=syn)) is Failed(_),
  )
}
