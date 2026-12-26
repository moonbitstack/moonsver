///|
/// A comparison operator.
#derive(Compare, Hash)
pub(all) enum Op {
  /// Equals `=`
  Eq
  /// Not equal `!=`, which only grammars such as `Syntax::ruby()` accept
  Ne
  /// Greater than `>`
  Gt
  /// Greater than or equal `>=`
  Ge
  /// Less than `<`
  Lt
  /// Less than or equal `<=`
  Le
}

///|
/// One comparator: an operator and a full version.
///
/// Build metadata is dropped from comparators (`>=1.2.3+build` is `>=1.2.3`),
/// since it takes no part in precedence.
#derive(Compare, Hash)
pub(all) struct Comparator {
  op : Op
  version : Version
}

///|
/// A conjunction (AND) of comparators. An empty list means "any version".
#derive(Compare, Hash)
pub(all) struct ComparatorSet {
  comparators : Array[Comparator]
}

///|
/// A version range: a disjunction (OR) of comparator sets.
///
/// A `Range` is the parsed, normalised structure rather than the original string.
/// `^1.2.3`, for instance, becomes the set `>=1.2.3`, `<2.0.0`.
#derive(Compare, Hash)
pub struct Range {
  sets : Array[ComparatorSet]
  policy : PrereleasePolicy
}

///|
/// A range matching any stable version, the same as `*`.
pub fn Range::any() -> Range {
  { sets: [{ comparators: [], }], policy: SameTuple, }
}

///|
/// The disjuncts, one per `||` branch.
pub fn Range::sets(self : Range) -> ArrayView[ComparatorSet] {
  self.sets[:]
}

///|
/// Access the `index`-th comparator set (`range[index]`).
#alias("_[_]")
pub fn Range::at(self : Range, index : Int32) -> ComparatorSet {
  self.sets[index]
}

///|
/// The prerelease policy this range was parsed with.
pub fn Range::policy(self : Range) -> PrereleasePolicy {
  self.policy
}

///|
/// Whether this is equivalent to "any version".
pub fn Range::is_any(self : Range) -> Bool {
  self.sets.all(fn(s) { s.comparators.is_empty() })
}

///|
/// Parse a version range under the selected grammar or ecosystem dialect.
///
/// npm's grammar is the default; pass `syntax=` for Cargo, Ruby, strict or ecosystem dialects.
pub fn Range::parse(
  s : String,
  syntax~ : Syntax = Syntax::npm(),
) -> Range raise Refused {
  match syntax.dialect {
    Standard => parse_range_full(s, syntax)
    Maven => parse_maven_range(s)
    Pep440 => parse_pep440_range(s)
    GoMod => parse_gomod_range(s)
    Custom(_, d) => d.parse_range(s[:])
  }
}

///|
/// Format a `Range` according to the given `Syntax` dialect.
pub fn Range::format_with(self : Range, syntax : Syntax) -> String {
  match syntax.dialect {
    Standard => self.to_string()
    Maven => format_maven_range(self)
    Pep440 =>
      self.sets
      .map(fn(s) {
        s.comparators
        .map(fn(c) {
          (if c.op == Op::Eq { "==" } else { op_symbol(c.op) }) +
          c.version.to_string()
        })
        .join(",")
      })
      .join(" || ")
    GoMod =>
      self.sets
      .map(fn(s) {
        s.comparators
        .map(fn(c) { "\{op_symbol(c.op)}v\{c.version}" })
        .join(", ")
      })
      .join(" || ")
    Custom(_, d) => d.format_range(self)
  }
}

///|
fn parse_range_full(s : String, syn : Syntax) -> Range raise Refused {
  let cur = Cursor::new(s)
  if syn.trim {
    cur.skip_spaces()
  }
  if cur.eof() {
    if !syn.allow_empty {
      fail(EmptyInput, "empty range", 0)
    }
    return { sets: [{ comparators: [], }], policy: syn.prerelease_policy, }
  }
  let sets : Array[ComparatorSet] = []
  while true {
    sets.push(parse_comparator_set(cur, syn))
    if syn.trim {
      cur.skip_spaces()
    }
    if cur.eof() {
      break
    }
    match cur.peek() {
      Some('|') => {
        if !syn.allow_or {
          fail(UnsupportedSyntax, "this grammar does not support '||'", cur.pos)
        }
        cur.bump()
        if !cur.eat('|') {
          fail(UnexpectedChar, "'|' must come in pairs ('||')", cur.pos)
        }
      }
      Some(c) =>
        fail(
          UnexpectedChar,
          "unexpected \{describe_char(c)} in the range",
          cur.pos,
        )
      None => break
    }
  }
  { sets, policy: syn.prerelease_policy, }
}

///|
fn parse_comparator_set(
  cur : Cursor,
  syn : Syntax,
) -> ComparatorSet raise Refused {
  let tokens = scan_conjunct_tokens(cur)
  if tokens.is_empty() {
    if !syn.allow_empty {
      fail(EmptyInput, "expected a version range here", cur.pos)
    }
    return { comparators: [], }
  }
  if tokens.length() == 3 && tokens[1].text == "-" {
    if !syn.allow_hyphen_range {
      fail(
        UnsupportedSyntax,
        "this grammar does not support hyphen ranges (A - B)",
        tokens[1].start,
      )
    }
    return {
      comparators: hyphen_range(
        parse_endpoint(cur, tokens[0], syn),
        parse_endpoint(cur, tokens[2], syn),
      ),
    }
  }
  let comps : Array[Comparator] = []
  for tok in tokens {
    let sub = cur.sub(tok.start, tok.end)
    let op = detect_operator(sub, syn)
    sub.skip_spaces()
    let p = parse_partial_at(sub, syn)
    if !sub.eof() {
      fail(UnexpectedChar, "unexpected trailing input in comparator", sub.pos)
    }
    for c in desugar(op, p, syn, tok.start) {
      comps.push(c)
    }
  }
  { comparators: comps, }
}

///|
fn parse_endpoint(
  cur : Cursor,
  tok : Token,
  syn : Syntax,
) -> Partial raise Refused {
  let sub = cur.sub(tok.start, tok.end)
  if sub.peek() is Some('>' | '<' | '=' | '^' | '~' | '!') {
    fail(
      InvalidRange,
      "a hyphen range endpoint cannot carry an operator",
      sub.pos,
    )
  }
  let p = parse_partial_at(sub, syn)
  if !sub.eof() {
    fail(
      UnexpectedChar,
      "unexpected trailing input in hyphen endpoint",
      sub.pos,
    )
  }
  p
}

///|
fn cmp(op : Op, version : Version) -> Comparator {
  { op, version, }
}

///|
fn op_symbol(op : Op) -> String {
  match op {
    Eq => "="
    Ne => "!="
    Gt => ">"
    Ge => ">="
    Lt => "<"
    Le => "<="
  }
}

///|
pub extend Range with Show::{to_string, output}

///|
pub impl Show for Range with fn to_string(self) {
  if self.sets.is_empty() {
    "*"
  } else {
    self.sets.map(fn(s) { s.to_string() }).join(" || ")
  }
}

///|
pub extend Range with @debug.Debug::{to_repr}

///|
pub impl @debug.Debug for Range with fn to_repr(self) {
  @debug.Repr(self.to_string())
}

///|
pub extend Comparator with Show::{to_string, output}

///|
pub impl Show for Comparator with fn to_string(self) {
  "\{op_symbol(self.op)}\{self.version}"
}

///|
pub extend Comparator with @debug.Debug::{to_repr}

///|
pub impl @debug.Debug for Comparator with fn to_repr(self) {
  @debug.Repr(self.to_string())
}

///|
pub extend ComparatorSet with Show::{to_string, output}

///|
pub impl Show for ComparatorSet with fn to_string(self) {
  if self.comparators.is_empty() {
    "*"
  } else {
    self.comparators.map(fn(c) { c.to_string() }).join(", ")
  }
}

///|
pub extend Op with Show::{to_string, output}

///|
pub impl Show for Op with fn to_string(self) {
  op_symbol(self)
}

///|
pub extend Op with @debug.Debug::{to_repr}

///|
pub impl @debug.Debug for Op with fn to_repr(self) {
  @debug.Repr(op_symbol(self))
}

///|
pub extend Op with Eq::{equal, not_equal}

///|
pub impl Eq for Op with fn equal(self, other) {
  op_symbol(self) == op_symbol(other)
}

///|
pub extend Comparator with Eq::{equal, not_equal}

///|
pub impl Eq for Comparator with fn equal(self, other) {
  self.op == other.op && self.version == other.version
}

///|
pub extend ComparatorSet with Eq::{equal, not_equal}

///|
pub impl Eq for ComparatorSet with fn equal(self, other) {
  self.comparators == other.comparators
}

///|
pub extend Range with Eq::{equal, not_equal}

///|
pub extend Range with Compare::{compare, lt, le, gt, ge}

///|
pub extend Range with Hash::{hash_combine, hash}

///|
pub impl Eq for Range with fn equal(self, other) {
  self.sets == other.sets && self.policy == other.policy
}

///|
pub extend Range with @json.ToJson::{to_json}

///|
pub impl @json.ToJson for Range with fn to_json(self) {
  Json::string(self.to_string())
}

///|
pub extend Range with @json.FromJson::{from_json}

///|
pub impl @json.FromJson for Range with fn from_json(json, path) {
  guard json is String(s) else {
    raise @json.JsonDecodeError((path, "moonsver: a range must be a string"))
  }
  Range::parse(s) catch {
    e => raise @json.JsonDecodeError((path, "moonsver: " + e.to_string()))
  }
}
