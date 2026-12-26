///|
/// A SemVer 2.0.0 version.
///
/// The three numbers are arbitrary-precision integers, so `18446744073709551616.0.0`
/// parses, prints and compares exactly, well past 64 bits.
///
/// The fields are private and only `Version::new` / `Version::parse` can build one,
/// so a version never carries a leading zero or a malformed identifier list.
pub struct Version {
  major : @bigint.BigInt
  minor : @bigint.BigInt
  patch : @bigint.BigInt
  pre : Array[Identifier]
  build : Array[String]
}

///|
fn zero() -> @bigint.BigInt {
  @bigint.BigInt::from_int(0)
}

///|
fn one() -> @bigint.BigInt {
  @bigint.BigInt::from_int(1)
}

///|
fn mk(
  major : @bigint.BigInt,
  minor : @bigint.BigInt,
  patch : @bigint.BigInt,
) -> Version {
  { major, minor, patch, pre: [], build: [], }
}

///|
/// Build a version from three `Int`s, with no prerelease and no build metadata.
#as_free_fn(version)
pub fn Version::new(major : Int32, minor : Int32, patch : Int32) -> Version {
  mk(
    @bigint.BigInt::from_int(major),
    @bigint.BigInt::from_int(minor),
    @bigint.BigInt::from_int(patch),
  )
}

///|
/// Build a version from three arbitrary-precision integers.
pub fn Version::from_bigint(
  major : @bigint.BigInt,
  minor : @bigint.BigInt,
  patch : @bigint.BigInt,
) -> Version {
  mk(major, minor, patch)
}

///|
/// Build a version from explicit core numbers, prerelease and build identifiers.
pub fn Version::from_parts(
  major : @bigint.BigInt,
  minor : @bigint.BigInt,
  patch : @bigint.BigInt,
  pre~ : Array[Identifier] = [],
  build~ : Array[String] = [],
) -> Version {
  { major, minor, patch, pre: pre.copy(), build: build.copy(), }
}

///|
/// The major number.
pub fn Version::major(self : Version) -> @bigint.BigInt {
  self.major
}

///|
/// The minor number.
pub fn Version::minor(self : Version) -> @bigint.BigInt {
  self.minor
}

///|
/// The patch number.
pub fn Version::patch(self : Version) -> @bigint.BigInt {
  self.patch
}

///|
/// The prerelease identifiers: `["alpha", 1]` for `1.2.3-alpha.1`.
pub fn Version::prerelease(self : Version) -> ArrayView[Identifier] {
  self.pre[:]
}

///|
/// The build metadata identifiers: `["build", "5"]` for `1.2.3+build.5`.
pub fn Version::build(self : Version) -> ArrayView[String] {
  self.build[:]
}

///|
/// Whether the version carries a prerelease.
pub fn Version::is_prerelease(self : Version) -> Bool {
  !self.pre.is_empty()
}

///|
/// Whether this is a stable release. Build metadata does not make it unstable.
pub fn Version::is_stable(self : Version) -> Bool {
  self.pre.is_empty()
}

///|
/// Whether the three numbers match, ignoring prerelease and build metadata.
pub fn Version::same_core(self : Version, other : Version) -> Bool {
  self.major == other.major &&
  self.minor == other.minor &&
  self.patch == other.patch
}

///|
/// Keep the three numbers only, dropping prerelease and build metadata.
pub fn Version::core(self : Version) -> Version {
  mk(self.major, self.minor, self.patch)
}

///|
fn Version::without_build(self : Version) -> Version {
  if self.build.is_empty() {
    self
  } else {
    Version::from_parts(self.major, self.minor, self.patch, pre=self.pre)
  }
}

///|
/// The `major.minor.patch` form, without prerelease or build metadata.
pub fn Version::core_string(self : Version) -> String {
  "\{self.major}.\{self.minor}.\{self.patch}"
}

///|
/// Compare precedence as laid out in SemVer 2.0.0 §11.
///
/// Returns `-1`, `0` or `1`. **Build metadata takes no part**: `1.0.0+a` and
/// `1.0.0+b` share the same precedence.
pub fn Version::precedence_cmp(self : Version, other : Version) -> Int32 {
  let c = self.major.compare(other.major)
  if c != 0 {
    return c
  }
  let c = self.minor.compare(other.minor)
  if c != 0 {
    return c
  }
  let c = self.patch.compare(other.patch)
  if c != 0 {
    c
  } else {
    compare_identifiers(self.pre, other.pre)
  }
}

///|
/// Deterministic total order: SemVer precedence first, then `+build` tie-breaking.
pub fn Version::total_cmp(self : Version, other : Version) -> Int32 {
  let c = self.precedence_cmp(other)
  if c != 0 {
    return c
  }
  let (a, b) = (self.build, other.build)
  if a.is_empty() || b.is_empty() {
    return a.length().compare(b.length())
  }
  let n = if a.length() < b.length() { a.length() } else { b.length() }
  for i in 0..<n {
    let an = !a[i].is_empty() &&
      a[i].all(is_digit) &&
      (a[i].length() == 1 || a[i].get_char(0) != Some('0'))
    let bn = !b[i].is_empty() &&
      b[i].all(is_digit) &&
      (b[i].length() == 1 || b[i].get_char(0) != Some('0'))
    let d = if an && bn {
      if a[i].length() != b[i].length() {
        a[i].length().compare(b[i].length())
      } else {
        a[i].compare(b[i])
      }
    } else if an {
      -1
    } else if bn {
      1
    } else {
      a[i].lexical_compare(b[i])
    }
    if d != 0 {
      return d
    }
  }
  a.length().compare(b.length())
}

///|
pub extend Version with Show::{to_string, output}

///|
pub impl Show for Version with fn to_string(self : Version) -> String {
  let pre_s = if self.pre.is_empty() {
    ""
  } else {
    "-" + self.pre.map(fn(x) { x.to_string() }).join(".")
  }
  let bld_s = if self.build.is_empty() {
    ""
  } else {
    "+" + self.build.join(".")
  }
  "\{self.major}.\{self.minor}.\{self.patch}\{pre_s}\{bld_s}"
}

///|
pub extend Version with @debug.Debug::{to_repr}

///|
pub impl @debug.Debug for Version with fn to_repr(self : Version) -> @debug.Repr {
  @debug.Repr(self.to_string())
}

///|
pub extend Version with Eq::{equal, not_equal}

///|
pub impl Eq for Version with fn equal(self : Version, other : Version) -> Bool {
  self.major == other.major &&
  self.minor == other.minor &&
  self.patch == other.patch &&
  self.pre == other.pre &&
  self.build == other.build
}

///|
pub extend Version with Compare::{compare, lt, le, gt, ge}

///|
pub impl Compare for Version with fn compare(self : Version, other : Version) -> Int32 {
  self.total_cmp(other)
}

///|
pub extend Version with Hash::{hash_combine, hash}

///|
pub impl Hash for Version with fn hash_combine(self : Version, hasher : Hasher) -> Unit {
  hasher.combine_string(self.to_string())
}

///|
pub extend Version with @json.ToJson::{to_json}

///|
pub impl @json.ToJson for Version with fn to_json(self : Version) -> Json {
  Json::string(self.to_string())
}

///|
pub extend Version with @json.FromJson::{from_json}

///|
pub impl @json.FromJson for Version with fn from_json(
  json : Json,
  path : @json.JsonPath,
) -> Version raise @json.JsonDecodeError {
  guard json is String(s) else {
    raise @json.JsonDecodeError((path, "moonsver: a version must be a string"))
  }
  Version::parse(s) catch {
    e => raise @json.JsonDecodeError((path, "moonsver: " + e.to_string()))
  }
}
