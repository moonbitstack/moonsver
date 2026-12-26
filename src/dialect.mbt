///|
/// Open contract for custom ecosystem version and range dialects.
#must_implement_one(parse_version, parse_range)
pub(open) trait VersionDialect {
  fn parse_version(Self, StringView) -> Version raise Refused = _
  fn parse_range(Self, StringView) -> Range raise Refused = _
  fn format_range(Self, Range) -> String = _
}

///|
impl VersionDialect with fn parse_version(_, input) {
  parse_version_full(input.to_owned(), Syntax::npm())
}

///|
impl VersionDialect with fn parse_range(_, input) {
  parse_range_full(input.to_owned(), Syntax::npm())
}

///|
impl VersionDialect with fn format_range(_, range) {
  range.to_string()
}

///|
fn parse_maven_version(raw : String) -> Version raise Refused {
  let s = raw.trim().to_owned()
  if s.is_empty() {
    fail(EmptyInput, "empty Maven version", 0)
  }
  let parts = split_alnum(ascii_lower(s))
  let (nums, idx) = parse_nums_prefix(parts, 3)
  if nums.is_empty() {
    fail(InvalidNumber, "Maven version must start with a number: \{s}", 0)
  }
  let maj = nums[0]
  let min = if nums.length() > 1 { nums[1] } else { zero() }
  let pat = if nums.length() > 2 { nums[2] } else { zero() }
  if idx >= parts.length() || parts[idx] is ("final" | "ga" | "release") {
    return mk(maj, min, pat)
  }
  let qual = parts[idx]
  let (rank, label, sp) = match qual {
    "a" | "alpha" => (1, "alpha", false)
    "b" | "beta" => (2, "beta", false)
    "m" | "milestone" => (3, "milestone", false)
    "rc" | "cr" => (4, "rc", false)
    "snapshot" => (5, "snapshot", false)
    "sp" => (0, "sp", true)
    _ => (6, qual, false)
  }
  let pre : Array[Identifier] = [
    Identifier::numeric(rank),
    Identifier::alpha(label),
  ]
  for r in parts[idx + 1:] {
    pre.push(
      if r.all(is_digit) {
        Identifier::Num(parse_big_digits(r, 0))
      } else {
        Identifier::Alpha(r)
      },
    )
  }
  {
    major: maj,
    minor: min,
    patch: if sp {
      pat + one()
    } else {
      pat
    },
    pre,
    build: [],
  }
}

///|
fn parse_maven_range(raw : String) -> Range raise Refused {
  let s = raw.trim().to_owned()
  if s.is_empty() {
    fail(EmptyInput, "empty Maven range", 0)
  }
  let chars = s.to_array()
  if chars[0] != '[' && chars[0] != '(' {
    return {
      sets: [{ comparators: [cmp(Op::Eq, parse_maven_version(s))], }],
      policy: Always,
    }
  }
  let sets : Array[ComparatorSet] = []
  let mut i = 0
  while i < chars.length() {
    while i < chars.length() && (is_space(chars[i]) || chars[i] == ',') {
      i = i + 1
    }
    if i >= chars.length() {
      break
    }
    let open = chars[i]
    if open != '[' && open != '(' {
      fail(UnexpectedChar, "expected '[' or '(' in Maven range", i)
    }
    let start = i + 1
    i = start
    while i < chars.length() && chars[i] != ']' && chars[i] != ')' {
      i = i + 1
    }
    if i >= chars.length() {
      fail(UnexpectedEnd, "unclosed bracket in Maven range", i)
    }
    let close = chars[i]
    let halves = String::from_array(chars[start:i])
      .split(",")
      .map(fn(p) { p.trim().to_owned() })
      .collect()
    i = i + 1
    let cs : Array[Comparator] = []
    if halves.length() == 1 {
      if open != '[' || close != ']' || halves[0].is_empty() {
        fail(InvalidRange, "single Maven version requires [v]", start)
      }
      cs.push(cmp(Op::Eq, parse_maven_version(halves[0])))
    } else if halves.length() == 2 {
      if !halves[0].is_empty() {
        cs.push(
          cmp(
            if open == '[' {
              Op::Ge
            } else {
              Op::Gt
            },
            parse_maven_version(halves[0]),
          ),
        )
      }
      if !halves[1].is_empty() {
        cs.push(
          cmp(
            if close == ']' {
              Op::Le
            } else {
              Op::Lt
            },
            parse_maven_version(halves[1]),
          ),
        )
      }
    } else {
      fail(InvalidRange, "too many commas in Maven bracket range", start)
    }
    sets.push({ comparators: cs, })
  }
  { sets, policy: Always, }
}

///|
fn parse_pep440_version(raw : String) -> Version raise Refused {
  let mut s = ascii_lower(raw.trim().to_owned())
  if s.is_empty() {
    fail(EmptyInput, "empty PEP 440 version", 0)
  }
  if s.has_prefix("v") {
    s = s[1:].to_owned()
  }
  let build = match s.find("+") {
    Some(p) => {
      let loc = s[p + 1:].to_owned()
      if loc.is_empty() {
        fail(EmptyIdentifier, "empty PEP 440 local", p)
      }
      s = s[:p].to_owned()
      [loc]
    }
    None => []
  }
  let epoch = match s.find("!") {
    Some(b) => {
      let e = parse_big_digits(s[:b].to_owned(), 0)
      s = s[b + 1:].to_owned()
      e
    }
    None => zero()
  }
  let parts = split_alnum(s)
  let (nums, start_idx) = parse_nums_prefix(parts, 99)
  if nums.is_empty() {
    fail(InvalidNumber, "invalid PEP 440 release: \{raw}", 0)
  }
  let stride = @string.parse_bigint("1000000000000000000") catch { _ => one() }
  let maj = epoch * stride + nums[0]
  let min = if nums.length() > 1 { nums[1] } else { zero() }
  let mut pat = if nums.length() > 2 { nums[2] } else { zero() }
  let mut idx = start_idx
  let mut pre_tag : (Int32, String, @bigint.BigInt)? = None
  let mut post_num : @bigint.BigInt? = None
  let mut dev_num : @bigint.BigInt? = None
  while idx < parts.length() {
    let tok = parts[idx]
    idx = idx + 1
    let num = if idx < parts.length() && parts[idx].all(is_digit) {
      let v = parse_big_digits(parts[idx], 0)
      idx = idx + 1
      v
    } else {
      zero()
    }
    match tok {
      "a" | "alpha" => pre_tag = Some((1, "a", num))
      "b" | "beta" => pre_tag = Some((2, "b", num))
      "rc" | "c" | "pre" | "preview" => pre_tag = Some((3, "rc", num))
      "post" | "rev" | "r" => post_num = Some(num)
      "dev" => dev_num = Some(num)
      _ => fail(InvalidIdentifier, "unknown PEP 440 tag: \{tok}", 0)
    }
  }
  let pre : Array[Identifier] = []
  let dt = match dev_num {
    Some(n) => [Identifier::numeric(0), Identifier::Num(n)]
    None => [Identifier::numeric(1)]
  }
  match pre_tag {
    Some((rk, lbl, n)) => {
      pre.append([
        Identifier::numeric(rk),
        Identifier::alpha(lbl),
        Identifier::Num(n),
      ])
      if post_num is Some(p) {
        pre.append([Identifier::numeric(2), Identifier::Num(p)])
      }
      pre.append(dt)
    }
    None =>
      if post_num is Some(p) {
        pat = pat + one()
        pre.append([
          Identifier::numeric(0),
          Identifier::numeric(0),
          Identifier::alpha("post"),
          Identifier::Num(p),
        ])
        pre.append(dt)
      } else if dev_num is Some(d) {
        pre.append([
          Identifier::numeric(0),
          Identifier::alpha("dev"),
          Identifier::Num(d),
        ])
      }
  }
  { major: maj, minor: min, patch: pat, pre, build, }
}

///|
fn bump_pep_upper(lo : Version, segs : Int32) -> Version {
  if segs <= 1 {
    mk(lo.major + one(), zero(), zero())
  } else {
    mk(lo.major, lo.minor + one(), zero())
  }
}

///|
fn parse_pep440_range(raw : String) -> Range raise Refused {
  let s = raw.trim().to_owned()
  if s.is_empty() {
    fail(EmptyInput, "empty PEP 440 specifier", 0)
  }
  let ops = ["===", "~=", "==", "!=", ">=", "<=", ">", "<"]
  let mut acc = IntervalSet::any()
  for raw_clause in s.split(",") {
    let clause = raw_clause.trim().to_owned()
    if clause.is_empty() {
      continue
    }
    let (op, rest) = match split_op_prefix(clause, ops) {
      Some(p) => p
      None =>
        fail(InvalidRange, "PEP 440 specifier needs an operator: \{clause}", 0)
    }
    let part = if op == "~=" {
      let lo = parse_pep440_version(rest)
      let base = match rest.find("!") {
        Some(i) => rest[i + 1:].to_owned()
        None => rest
      }
      let (ns, _) = parse_nums_prefix(split_alnum(ascii_lower(base)), 99)
      if ns.length() < 2 {
        fail(InvalidRange, "PEP 440 '~=' needs >= 2 release segments", 0)
      }
      IntervalSet::range(
        Included(lo),
        Excluded(bump_pep_upper(lo, ns.length() - 1)),
      )
    } else if (op == "==" || op == "!=") && rest.has_suffix(".*") {
      let prefix = rest[:rest.length() - 2].to_owned()
      let lo = parse_pep440_version(prefix)
      let iv = IntervalSet::range(
        Included(lo),
        Excluded(bump_pep_upper(lo, prefix.split(".").count())),
      )
      if op == "==" {
        iv
      } else {
        iv.complement()
      }
    } else {
      op_to_interval(parse_op_sym(op), parse_pep440_version(rest))
    }
    acc = acc & part
  }
  Range::of_intervals(acc, policy=Always)
}

///|
fn parse_gomod_version(raw : String) -> Version raise Refused {
  let s = raw.trim().to_owned()
  if s.is_empty() {
    fail(EmptyInput, "empty Go module version", 0)
  }
  if !s.has_prefix("v") {
    fail(
      UnsupportedSyntax,
      "Go module version requires lowercase 'v' prefix",
      0,
    )
  }
  let cur = Cursor::new(s[1:].to_owned())
  let major = parse_number(cur, "major")
  let minor = if cur.eat('.') { parse_number(cur, "minor") } else { zero() }
  let patch = if cur.eat('.') { parse_number(cur, "patch") } else { zero() }
  let pre = if cur.eat('-') { parse_prerelease_ids(cur) } else { [] }
  let build = if cur.eat('+') { parse_build_ids(cur) } else { [] }
  if !cur.eof() {
    fail(
      UnexpectedChar,
      "unexpected trailing character in Go version",
      cur.pos + 1,
    )
  }
  { major, minor, patch, pre, build, }
}

///|
fn parse_gomod_range(raw : String) -> Range raise Refused {
  let s = raw.trim().to_owned()
  if s.is_empty() {
    fail(EmptyInput, "empty Go module range", 0)
  }
  let ops = [">=", "<=", "!=", ">", "<", "="]
  let comps : Array[Comparator] = []
  for part in s.split(",") {
    let tok = part.trim().to_owned()
    if tok.is_empty() {
      continue
    }
    let (op, vs) = match split_op_prefix(tok, ops) {
      Some((sym, r)) => (parse_op_sym(sym), r)
      None => (Op::Ge, tok)
    }
    comps.push(cmp(op, parse_gomod_version(vs).without_build()))
  }
  { sets: [{ comparators: comps, }], policy: Always, }
}
