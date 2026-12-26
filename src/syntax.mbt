///|
/// What a bare version means when no operator is given.
pub(all) enum DefaultOp {
  /// Exact: `1.2.3` means `=1.2.3`, which is how npm and Ruby read it.
  Exact
  /// Caret: `1.2.3` means `^1.2.3`, Cargo's default.
  Caret
  /// Tilde: `1.2.3` means `~1.2.3`.
  Tilde
}

///|
/// How `~` and `~>` work out their upper bound.
pub(all) enum TildeBump {
  /// npm and Cargo: bump the minor if one was written, otherwise bump the major.
  ///
  /// - `~1.2.3` → `>=1.2.3 <1.3.0`
  /// - `~1.2`   → `>=1.2.0 <1.3.0`
  /// - `~1`     → `>=1.0.0 <2.0.0`
  Patch
  /// Ruby's `~>`: drop the last segment, then bump whatever is left.
  ///
  /// - `~> 1.2.3` → `>=1.2.3 <1.3.0`
  /// - `~> 1.2`   → `>=1.2.0 <2.0.0`
  /// - `~> 1`     → `>=1.0.0 <2.0.0`
  LastSpecified
}

///|
/// How prereleases are matched against a range.
///
/// The spec only orders prereleases against each other; it says nothing about how a
/// range should treat them, so every ecosystem settled on its own convention.
#derive(Compare, Hash)
pub(all) enum PrereleasePolicy {
  /// The npm and Cargo convention: a prerelease can only satisfy a set when some
  /// comparator carries a prerelease with the same `major.minor.patch`.
  ///
  /// So `>=1.2.3-alpha` takes `1.2.3-beta` but not `1.2.4-beta`, and `*` takes no
  /// prerelease at all.
  SameTuple
  /// Treat prereleases as ordinary versions (npm's `includePrerelease`).
  Always
  /// Prereleases never match anything, for when only stable releases will do.
  Never
}

///|
/// Ecosystem grammar family attached to a `Syntax`.
pub enum Dialect {
  Standard
  Maven
  Pep440
  GoMod
  Custom(String, &VersionDialect)
}

///|
pub fn Dialect::semver() -> Dialect {
  Standard
}

///|
pub extend Dialect with Show::{to_string, output}

///|
pub impl Show for Dialect with fn to_string(self) {
  match self {
    Standard => "semver"
    Maven => "maven"
    Pep440 => "pep440"
    GoMod => "go_mod"
    Custom(n, _) => "custom(\{n})"
  }
}

///|
pub extend Dialect with Eq::{equal, not_equal}

///|
pub impl Eq for Dialect with fn equal(self, other) {
  match (self, other) {
    (Standard, Standard) | (Maven, Maven) | (Pep440, Pep440) | (GoMod, GoMod) =>
      true
    (Custom(a, _), Custom(b, _)) => a == b
    _ => false
  }
}

///|
/// Range grammar and dialect settings.
///
/// A version has one spelling in SemVer 2.0.0, but ranges are not in the spec, and
/// different ecosystems settled on different rules. Their differences are settings
/// here, so one parser can read several grammars.
///
/// Switches that govern version literals:
/// - `allow_v_prefix`: accept `v1.2.3`
/// - `allow_equals_prefix`: accept `=1.2.3` as a version literal
/// - `allow_build_metadata`: accept a `+build` segment
/// - `trim`: allow whitespace around a version literal
///
/// Switches that govern range syntax:
/// - `default_op`: what a bare version means (npm `Exact`, Cargo `Caret`)
/// - `allow_caret`: accept `^`
/// - `allow_tilde` / `allow_tilde_arrow`: accept `~` / `~>`
/// - `tilde_bump`: which segment `~` and `~>` bump
/// - `allow_ne`: accept `!=`
/// - `allow_or`: accept `||`
/// - `allow_hyphen_range`: accept `1.2.3 - 2.0.0`
/// - `allow_xrange`: accept the shorthand forms `1.x`, `1.2.*` and bare `1.2`
/// - `allow_empty`: whether an empty string means "any version"
/// - `prerelease_policy`: how prereleases are matched
pub(all) struct Syntax {
  allow_v_prefix : Bool
  allow_equals_prefix : Bool
  allow_build_metadata : Bool
  trim : Bool
  default_op : DefaultOp
  tilde_bump : TildeBump
  allow_caret : Bool
  allow_tilde : Bool
  allow_tilde_arrow : Bool
  allow_ne : Bool
  allow_or : Bool
  allow_hyphen_range : Bool
  allow_xrange : Bool
  allow_empty : Bool
  prerelease_policy : PrereleasePolicy
  dialect : Dialect
}

///|
/// Strict SemVer 2.0.0 spelling: only `= > >= < <=`, joined by commas or spaces,
/// with no `^`, `~`, `||`, hyphen ranges, `1.x` shorthand or `v` prefix.
///
/// The one exception is `*`, which always means "any version": it is what
/// `Range::to_string` prints for an empty range, so refusing it would break the round trip.
pub fn Syntax::strict() -> Syntax {
  {
    allow_v_prefix: false,
    allow_equals_prefix: false,
    allow_build_metadata: true,
    trim: false,
    default_op: Exact,
    tilde_bump: Patch,
    allow_caret: false,
    allow_tilde: false,
    allow_tilde_arrow: false,
    allow_ne: false,
    allow_or: false,
    allow_hyphen_range: false,
    allow_xrange: false,
    allow_empty: false,
    prerelease_policy: SameTuple,
    dialect: Standard,
  }
}

///|
/// npm grammar: a bare version is exact, with `^`, `~` and `~>`, `||`, hyphen
/// ranges, `1.x` shorthand, a `v` prefix, and the empty string for "any".
pub fn Syntax::npm() -> Syntax {
  {
    ..Syntax::strict(),
    allow_v_prefix: true,
    allow_equals_prefix: true,
    trim: true,
    allow_caret: true,
    allow_tilde: true,
    allow_tilde_arrow: true,
    allow_or: true,
    allow_hyphen_range: true,
    allow_xrange: true,
    allow_empty: true,
  }
}

///|
/// Cargo grammar: a bare version carries a caret (`1.2.3` is `^1.2.3`), with `,` or
/// space for conjunctions and `*` / `1.*` wildcards; no `||`, no hyphen ranges, no `v`.
pub fn Syntax::cargo() -> Syntax {
  {
    ..Syntax::strict(),
    allow_equals_prefix: true,
    trim: true,
    default_op: Caret,
    allow_caret: true,
    allow_tilde: true,
    allow_xrange: true,
  }
}

///|
/// Ruby grammar: `~>` is the pessimistic operator (drop the last segment, then bump),
/// and `!=` is allowed; no bare `~`, no `^`, `||`, hyphen ranges or shorthand.
pub fn Syntax::ruby() -> Syntax {
  {
    ..Syntax::strict(),
    allow_equals_prefix: true,
    trim: true,
    tilde_bump: LastSpecified,
    allow_tilde_arrow: true,
    allow_ne: true,
  }
}

///|
/// Build a `Syntax` backed by a user-defined `VersionDialect`.
pub fn Syntax::custom(
  dialect : &VersionDialect,
  name~ : String = "custom",
) -> Syntax {
  {
    ..Syntax::npm(),
    prerelease_policy: Always,
    dialect: Custom(name, dialect),
  }
}

///|
/// Apache Maven dialect: `[1.0,2.0)`/`(,1.0]`/`[1.0]` bracket ranges and qualifier ordering.
pub fn Syntax::maven() -> Syntax {
  {
    ..Syntax::strict(),
    trim: true,
    allow_or: true,
    prerelease_policy: Always,
    dialect: Maven,
  }
}

///|
/// Python PEP 440 dialect: `N!` epochs, `~=`, `===`, `.devN`/`aN`/`bN`/`rcN`/`.postN`.
pub fn Syntax::pep440() -> Syntax {
  {
    ..Syntax::strict(),
    allow_v_prefix: true,
    trim: true,
    allow_ne: true,
    prerelease_policy: Always,
    dialect: Pep440,
  }
}

///|
/// Go Modules dialect: mandatory lowercase `v` prefix, `+incompatible` and pseudo-versions.
pub fn Syntax::go_mod() -> Syntax {
  {
    ..Syntax::strict(),
    allow_v_prefix: true,
    trim: true,
    prerelease_policy: Always,
    dialect: GoMod,
  }
}

///|
pub extend Syntax with Eq::{equal, not_equal}

///|
pub impl Eq for Syntax with fn equal(self : Syntax, other : Syntax) -> Bool {
  self.allow_v_prefix == other.allow_v_prefix &&
  self.allow_equals_prefix == other.allow_equals_prefix &&
  self.allow_build_metadata == other.allow_build_metadata &&
  self.trim == other.trim &&
  self.default_op == other.default_op &&
  self.tilde_bump == other.tilde_bump &&
  self.allow_caret == other.allow_caret &&
  self.allow_tilde == other.allow_tilde &&
  self.allow_tilde_arrow == other.allow_tilde_arrow &&
  self.allow_ne == other.allow_ne &&
  self.allow_or == other.allow_or &&
  self.allow_hyphen_range == other.allow_hyphen_range &&
  self.allow_xrange == other.allow_xrange &&
  self.allow_empty == other.allow_empty &&
  self.prerelease_policy == other.prerelease_policy &&
  self.dialect == other.dialect
}

///|
pub extend DefaultOp with Eq::{equal, not_equal}

///|
pub impl Eq for DefaultOp with fn equal(self, other) {
  match (self, other) {
    (Exact, Exact) | (Caret, Caret) | (Tilde, Tilde) => true
    _ => false
  }
}

///|
pub extend TildeBump with Eq::{equal, not_equal}

///|
pub impl Eq for TildeBump with fn equal(self, other) {
  match (self, other) {
    (Patch, Patch) | (LastSpecified, LastSpecified) => true
    _ => false
  }
}

///|
pub extend PrereleasePolicy with @debug.Debug::{to_repr}

///|
pub impl @debug.Debug for PrereleasePolicy with fn to_repr(self) {
  @debug.Repr(
    match self {
      SameTuple => "SameTuple"
      Always => "Always"
      Never => "Never"
    },
  )
}

///|
pub extend PrereleasePolicy with Eq::{equal, not_equal}

///|
pub impl Eq for PrereleasePolicy with fn equal(self, other) {
  match (self, other) {
    (SameTuple, SameTuple) | (Always, Always) | (Never, Never) => true
    _ => false
  }
}
