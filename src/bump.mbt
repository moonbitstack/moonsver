///|
/// The kind of bump to apply.
///
/// Several corners are easy to miss:
/// the major bump of `1.0.0-pre` is `1.0.0`.
pub(all) enum Release {
  /// `1.2.3` → `2.0.0`；`1.0.0-pre` → `1.0.0`
  Major
  /// `1.2.3` → `1.3.0`；`1.2.0-pre` → `1.2.0`
  Minor
  /// `1.2.3` → `1.2.4`；`1.2.3-pre` → `1.2.3`
  Patch
  /// `1.2.3` → `2.0.0-0`
  PreMajor
  /// `1.2.3` → `1.3.0-0`
  PreMinor
  /// `1.2.3` → `1.2.4-0`
  PrePatch
  /// Bump the last numeric identifier, or raise the patch and append `-0` if there is none
  Prerelease
  /// Drop the prerelease, leaving the numbers alone
  Stable
}

///|
fn with_pre(v : Version, pre : Array[Identifier]) -> Version {
  { major: v.major, minor: v.minor, patch: v.patch, pre, build: [], }
}

///|
fn bump_prerelease(v : Version) -> Version {
  let pre = v.pre.copy()
  let mut i = pre.length() - 1
  let mut bumped = false
  while i >= 0 {
    if pre[i] is Num(n) {
      pre[i] = Num(n + one())
      bumped = true
      break
    }
    i = i - 1
  }
  if !bumped {
    pre.push(Identifier::numeric(0))
  }
  with_pre(v, pre)
}

///|
/// Apply a bump.
pub fn Version::inc(self : Version, release : Release) -> Version {
  match release {
    Major => {
      let major = if !self.minor.is_zero() ||
        !self.patch.is_zero() ||
        self.pre.is_empty() {
        self.major + one()
      } else {
        self.major
      }
      mk(major, zero(), zero())
    }
    Minor => {
      let minor = if !self.patch.is_zero() || self.pre.is_empty() {
        self.minor + one()
      } else {
        self.minor
      }
      mk(self.major, minor, zero())
    }
    Patch =>
      mk(
        self.major,
        self.minor,
        if self.pre.is_empty() {
          self.patch + one()
        } else {
          self.patch
        },
      )
    PreMajor =>
      with_pre(mk(self.major + one(), zero(), zero()), [Identifier::numeric(0)])
    PreMinor =>
      with_pre(mk(self.major, self.minor + one(), zero()), [
        Identifier::numeric(0),
      ])
    PrePatch =>
      with_pre(mk(self.major, self.minor, self.patch + one()), [
        Identifier::numeric(0),
      ])
    Prerelease =>
      if self.pre.is_empty() {
        with_pre(mk(self.major, self.minor, self.patch + one()), [
          Identifier::numeric(0),
        ])
      } else {
        bump_prerelease(self)
      }
    Stable => mk(self.major, self.minor, self.patch)
  }
}

///|
/// Parse a bump name, as config files and the command line write it.
pub fn Release::parse(name : String) -> Release raise Refused {
  match name {
    "major" => Major
    "minor" => Minor
    "patch" => Patch
    "premajor" => PreMajor
    "preminor" => PreMinor
    "prepatch" => PrePatch
    "prerelease" | "pre" => Prerelease
    "stable" | "release" => Stable
    _ => fail(UnexpectedChar, "unknown bump kind: \{name}", 0)
  }
}

///|
pub extend Release with @debug.Debug::{to_repr}

///|
pub impl @debug.Debug for Release with fn to_repr(self : Release) -> @debug.Repr {
  @debug.Repr(self.to_string())
}

///|
pub extend Release with Show::{to_string, output}

///|
pub impl Show for Release with fn to_string(self : Release) -> String {
  match self {
    Major => "major"
    Minor => "minor"
    Patch => "patch"
    PreMajor => "premajor"
    PreMinor => "preminor"
    PrePatch => "prepatch"
    Prerelease => "prerelease"
    Stable => "stable"
  }
}

///|
fn wild_info(
  p : Partial,
) -> (Int32, @bigint.BigInt, @bigint.BigInt, @bigint.BigInt) {
  let wl = if p.major is None {
    1
  } else if p.minor is None {
    2
  } else if p.patch is None {
    3
  } else {
    4
  }
  (
    wl,
    p.major.unwrap_or(zero()),
    p.minor.unwrap_or(zero()),
    p.patch.unwrap_or(zero()),
  )
}

///|
fn partial_low(p : Partial) -> Version {
  {
    major: p.major.unwrap_or(zero()),
    minor: p.minor.unwrap_or(zero()),
    patch: p.patch.unwrap_or(zero()),
    pre: p.pre.copy(),
    build: [],
  }
}

///|
fn next_wild(
  wl : Int32,
  major : @bigint.BigInt,
  minor : @bigint.BigInt,
) -> Version {
  if wl == 2 {
    mk(major + one(), zero(), zero())
  } else {
    mk(major, minor + one(), zero())
  }
}

///|
/// Desugar a parsed operator and partial version into canonical comparators.
fn desugar(
  op : TokenOp,
  p : Partial,
  syn : Syntax,
  pos : Int32,
) -> Array[Comparator] raise Refused {
  let (wl, major, minor, patch) = wild_info(p)
  let eff = match op {
    TNone =>
      if p.wild {
        TEq
      } else {
        match syn.default_op {
          Exact => TEq
          Caret => TCaret
          Tilde => TTilde
        }
      }
    x => x
  }
  if wl == 1 {
    return if eff is (TGt | TLt) {
      [cmp(Op::Lt, mk(zero(), zero(), zero()))]
    } else {
      []
    }
  }
  match eff {
    TNe =>
      if wl != 4 {
        fail(UnsupportedSyntax, "'!=' needs a complete version", pos)
      } else {
        [cmp(Op::Ne, partial_low(p))]
      }
    TEq =>
      if wl == 4 {
        [cmp(Op::Eq, partial_low(p))]
      } else if !syn.allow_xrange {
        fail(
          UnsupportedSyntax,
          "this grammar does not allow omitted segments",
          pos,
        )
      } else {
        [cmp(Op::Ge, partial_low(p)), cmp(Op::Lt, next_wild(wl, major, minor))]
      }
    TGt | TGe | TLt | TLe =>
      if wl == 4 {
        [
          cmp(
            match eff {
              TGt => Op::Gt
              TGe => Op::Ge
              TLt => Op::Lt
              _ => Op::Le
            },
            partial_low(p),
          ),
        ]
      } else if !syn.allow_xrange {
        fail(
          UnsupportedSyntax,
          "this grammar does not allow omitted segments",
          pos,
        )
      } else {
        let lo_v = if wl == 2 {
          mk(major, zero(), zero())
        } else {
          mk(major, minor, zero())
        }
        [
          cmp(
            if eff is (TGt | TGe) {
              Op::Ge
            } else {
              Op::Lt
            },
            if eff is (TGt | TLe) {
              next_wild(wl, major, minor)
            } else {
              lo_v
            },
          ),
        ]
      }
    TCaret => {
      let hi = if major.compare_int(0) > 0 {
        mk(major + one(), zero(), zero())
      } else if wl == 2 {
        mk(one(), zero(), zero())
      } else if minor.compare_int(0) > 0 {
        mk(zero(), minor + one(), zero())
      } else if wl == 3 {
        mk(zero(), one(), zero())
      } else {
        mk(zero(), zero(), patch + one())
      }
      [cmp(Op::Ge, partial_low(p)), cmp(Op::Lt, hi)]
    }
    TTilde => {
      let hi = if syn.tilde_bump == LastSpecified && wl != 4 {
        mk(major + one(), zero(), zero())
      } else {
        next_wild(wl, major, minor)
      }
      [cmp(Op::Ge, partial_low(p)), cmp(Op::Lt, hi)]
    }
    TNone => []
  }
}

///|
fn hyphen_range(low : Partial, high : Partial) -> Array[Comparator] {
  let out : Array[Comparator] = []
  let (lwl, _, _, _) = wild_info(low)
  let (hwl, hmaj, hmin, _) = wild_info(high)
  if lwl != 1 {
    out.push(cmp(Op::Ge, partial_low(low)))
  }
  if hwl == 4 {
    out.push(cmp(Op::Le, partial_low(high)))
  } else if hwl != 1 {
    out.push(cmp(Op::Lt, next_wild(hwl, hmaj, hmin)))
  }
  out
}
