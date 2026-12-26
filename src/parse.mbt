///|
/// Parse a version under the selected grammar or ecosystem dialect.
///
/// The npm grammar is the default, so `v1.2.3`, `=1.2.3` and surrounding whitespace
/// are all fine. Pass `syntax=Syntax::strict()` to hold to the spec exactly.
pub fn Version::parse(
  s : String,
  syntax~ : Syntax = Syntax::npm(),
) -> Version raise Refused {
  match syntax.dialect {
    Standard => parse_version_full(s, syntax)
    Maven => parse_maven_version(s)
    Pep440 => parse_pep440_version(s)
    GoMod => parse_gomod_version(s)
    Custom(_, d) => d.parse_version(s[:])
  }
}

///|
fn parse_version_full(s : String, syn : Syntax) -> Version raise Refused {
  let cur = Cursor::new(s)
  if syn.trim {
    cur.skip_spaces()
  }
  if cur.eof() {
    fail(EmptyInput, "empty version string", 0)
  }
  let v = parse_version_at(cur, syn)
  if syn.trim {
    cur.skip_spaces()
  }
  if !cur.eof() {
    let what = cur.peek().map(describe_char).unwrap_or("end of input")
    fail(UnexpectedChar, "unexpected \{what} after the version", cur.pos)
  }
  v
}

///|
fn eat_dot(cur : Cursor, next : String) -> Unit raise Refused {
  if !cur.eat('.') {
    if cur.eof() {
      fail(
        UnexpectedEnd,
        "version ends early: expected '.' and \{next}",
        cur.pos,
      )
    }
    fail(UnexpectedChar, "expected '.' before \{next}", cur.pos)
  }
}

///|
fn parse_version_at(cur : Cursor, syn : Syntax) -> Version raise Refused {
  if syn.allow_v_prefix && (cur.peek() == Some('v') || cur.peek() == Some('V')) {
    cur.bump()
  }
  if syn.allow_equals_prefix {
    let _ = cur.eat('=')
  }
  let major = parse_number(cur, "major")
  eat_dot(cur, "minor")
  let minor = parse_number(cur, "minor")
  eat_dot(cur, "patch")
  let patch = parse_number(cur, "patch")
  let pre = if cur.eat('-') { parse_prerelease_ids(cur) } else { [] }
  let build = if cur.peek() == Some('+') {
    if !syn.allow_build_metadata {
      fail(
        UnsupportedSyntax,
        "this grammar does not accept build metadata",
        cur.pos,
      )
    }
    cur.bump()
    parse_build_ids(cur)
  } else {
    []
  }
  { major, minor, patch, pre, build, }
}

///|
fn parse_number(cur : Cursor, what : String) -> @bigint.BigInt raise Refused {
  let start = cur.pos
  while cur.peek().map(is_digit).unwrap_or(false) {
    cur.bump()
  }
  if cur.pos == start {
    fail(InvalidNumber, "expected a decimal \{what} number here", cur.pos)
  }
  let text = cur.slice(start, cur.pos)
  if text.length() > 1 && text.get_char(0) == Some('0') {
    fail(LeadingZero, "\{what} number has a leading zero: \{text}", start)
  }
  @string.parse_bigint(text) catch {
    _ => fail(InvalidNumber, "\{what} number is not a number: \{text}", start)
  }
}

///|
fn parse_id_segments(
  cur : Cursor,
  what : String,
) -> Array[(String, Int32)] raise Refused {
  let out : Array[(String, Int32)] = []
  while true {
    let start = cur.pos
    while cur.peek().map(is_identifier_char).unwrap_or(false) {
      cur.bump()
    }
    if cur.pos == start {
      fail(EmptyIdentifier, "\{what} identifier is empty", cur.pos)
    }
    out.push((cur.slice(start, cur.pos), start))
    if !cur.eat('.') {
      break
    }
  }
  out
}

///|
fn parse_prerelease_ids(cur : Cursor) -> Array[Identifier] raise Refused {
  let ids : Array[Identifier] = []
  for pair in parse_id_segments(cur, "prerelease") {
    let (text, pos) = pair
    if text.all(is_digit) {
      if text.length() > 1 && text.get_char(0) == Some('0') {
        fail(
          LeadingZero,
          "numeric prerelease identifier has a leading zero: \{text}",
          pos,
        )
      }
      ids.push(Identifier::Num(parse_big_digits(text, pos)))
    } else {
      ids.push(Identifier::Alpha(text))
    }
  }
  ids
}

///|
fn parse_build_ids(cur : Cursor) -> Array[String] raise Refused {
  parse_id_segments(cur, "build metadata").map(fn(p) { p.0 })
}

///|
priv struct Partial {
  major : @bigint.BigInt?
  minor : @bigint.BigInt?
  patch : @bigint.BigInt?
  pre : Array[Identifier]
  wild : Bool
}

///|
fn parse_partial_at(cur : Cursor, syn : Syntax) -> Partial raise Refused {
  let start = cur.pos
  if syn.allow_v_prefix && (cur.peek() == Some('v') || cur.peek() == Some('V')) {
    cur.bump()
  }
  let major = parse_segment(cur, "major")
  let mut wild = major is None
  let mut minor : @bigint.BigInt? = None
  let mut patch : @bigint.BigInt? = None
  if cur.eat('.') {
    minor = parse_segment(cur, "minor")
    if minor is None {
      wild = true
    }
    if cur.eat('.') {
      patch = parse_segment(cur, "patch")
      if patch is None {
        wild = true
      }
      if cur.peek() == Some('.') {
        fail(InvalidRange, "a version has three segments at most", cur.pos)
      }
    }
  }
  if (major is None && (!(minor is None) || !(patch is None))) ||
    (minor is None && !(patch is None)) {
    fail(InvalidRange, "no concrete segment may follow a wildcard", start)
  }
  let full = !(major is None) && !(minor is None) && !(patch is None)
  let pre = if cur.peek() == Some('-') {
    if !full {
      fail(
        InvalidIdentifier,
        "a prerelease only follows a complete version",
        cur.pos,
      )
    }
    cur.bump()
    parse_prerelease_ids(cur)
  } else {
    []
  }
  if cur.peek() == Some('+') {
    if !syn.allow_build_metadata {
      fail(
        UnsupportedSyntax,
        "this grammar does not accept build metadata",
        cur.pos,
      )
    }
    if !full {
      fail(
        InvalidIdentifier,
        "build metadata only follows a complete version",
        cur.pos,
      )
    }
    cur.bump()
    let _ = parse_build_ids(cur)
  }
  { major, minor, patch, pre, wild, }
}

///|
fn parse_segment(cur : Cursor, what : String) -> @bigint.BigInt? raise Refused {
  match cur.peek() {
    Some(c) if is_wildcard(c) => {
      cur.bump()
      None
    }
    Some(_) => Some(parse_number(cur, what))
    None =>
      fail(
        UnexpectedEnd,
        "incomplete version: expected a \{what} number",
        cur.pos,
      )
  }
}

///|
/// Resolve a base `Syntax` against flat overrides using `@moonknob.Merge` precedence.
#callsite(autofill(loc))
pub fn Syntax::resolve(
  base~ : Syntax = Syntax::npm(),
  allow_v_prefix? : Bool,
  default_op? : DefaultOp,
  tilde_bump? : TildeBump,
  prerelease_policy? : PrereleasePolicy,
  wins~ : @moonknob.Wins = Extra,
  clash~ : @moonknob.OnClash[Syntax] = Ignore,
  loc~ : SourceLoc,
) -> Syntax {
  let m = @moonknob.Merge::new(wins)
  let merged : Syntax = {
    ..base,
    allow_v_prefix: m.pick(
      "allow_v_prefix",
      base.allow_v_prefix,
      allow_v_prefix,
    ),
    default_op: m.pick("default_op", base.default_op, default_op),
    tilde_bump: m.pick("tilde_bump", base.tilde_bump, tilde_bump),
    prerelease_policy: m.pick(
      "prerelease_policy",
      base.prerelease_policy,
      prerelease_policy,
    ),
  }
  m.settle(clash, base, merged, "Syntax::resolve (\{loc})", loc~)
}

///|
pub extend Syntax with Default::{default}

///|
pub impl Default for Syntax with fn default() -> Syntax {
  Syntax::npm()
}

///|
pub extend Syntax with Show::{to_string, output}

///|
pub impl Show for Syntax with fn to_string(self : Syntax) -> String {
  let op = match self.default_op {
    Exact => "exact"
    Caret => "caret"
    Tilde => "tilde"
  }
  let tb = match self.tilde_bump {
    Patch => "patch"
    LastSpecified => "last-specified"
  }
  let pr = match self.prerelease_policy {
    SameTuple => "same-tuple"
    Always => "always"
    Never => "never"
  }
  let dl = match self.dialect {
    Standard => ""
    d => ", dialect=\{d}"
  }
  "Syntax{default_op=\{op}, tilde_bump=\{tb}, or=\{self.allow_or}, hyphen=\{self.allow_hyphen_range}, xrange=\{self.allow_xrange}, prerelease=\{pr}\{dl}}"
}

///|
/// Look up a preset by name, for the CLI and config files.
pub fn Syntax::from_name(name : String) -> Syntax? {
  match name {
    "npm" => Some(Syntax::npm())
    "cargo" => Some(Syntax::cargo())
    "ruby" => Some(Syntax::ruby())
    "strict" | "semver" => Some(Syntax::strict())
    "maven" => Some(Syntax::maven())
    "pep440" | "python" => Some(Syntax::pep440())
    "go" | "go_mod" | "gomod" => Some(Syntax::go_mod())
    _ => None
  }
}

///|
/// The preset name for this syntax, or `None` for a custom mix.
pub fn Syntax::name(self : Syntax) -> String? {
  if self == Syntax::npm() {
    Some("npm")
  } else if self == Syntax::cargo() {
    Some("cargo")
  } else if self == Syntax::ruby() {
    Some("ruby")
  } else if self == Syntax::strict() {
    Some("strict")
  } else if self == Syntax::maven() {
    Some("maven")
  } else if self == Syntax::pep440() {
    Some("pep440")
  } else if self == Syntax::go_mod() {
    Some("go_mod")
  } else {
    None
  }
}
