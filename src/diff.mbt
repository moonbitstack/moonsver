///|
/// Semantic API change categories for SemVer compatibility classification.
#derive(Eq, Compare, Hash, @debug.Debug)
pub(all) enum ApiChange {
  /// A public type, function, method or variant was removed.
  RemovedSymbol
  /// A public function, method or type signature changed incompatibly.
  IncompatibleSig
  /// A new required parameter was added to an existing public API.
  AddedRequiredParam
  /// A `pub(open)` trait gained a required method without a default body.
  OpenTraitBreaking
  /// A new public symbol was added without breaking existing callers.
  AddedSymbol
  /// A new optional parameter with a default value was appended.
  AddedOptionalParam
  /// Internal bugfix or implementation change with no public surface change.
  PatchOnly
}

///|
/// Parse an API change name for CLI and automation pipelines.
pub fn ApiChange::parse(name : String) -> ApiChange raise Refused {
  match name {
    "removed" | "removed-symbol" | "RemovedSymbol" => RemovedSymbol
    "incompatible" | "incompatible-sig" | "IncompatibleSig" => IncompatibleSig
    "required-param" | "added-required-param" | "AddedRequiredParam" =>
      AddedRequiredParam
    "open-trait" | "open-trait-breaking" | "OpenTraitBreaking" =>
      OpenTraitBreaking
    "added" | "added-symbol" | "AddedSymbol" => AddedSymbol
    "optional-param" | "added-optional-param" | "AddedOptionalParam" =>
      AddedOptionalParam
    "patch" | "patch-only" | "PatchOnly" => PatchOnly
    _ => fail(UnexpectedChar, "unknown API change kind: \{name}", 0)
  }
}

///|
/// Whether this change breaks backward compatibility for callers.
pub fn ApiChange::is_breaking(self : ApiChange) -> Bool {
  match self {
    RemovedSymbol | IncompatibleSig | AddedRequiredParam | OpenTraitBreaking =>
      true
    AddedSymbol | AddedOptionalParam | PatchOnly => false
  }
}

///|
/// Whether this change adds new public API surface.
pub fn ApiChange::is_additive(self : ApiChange) -> Bool {
  match self {
    AddedSymbol | AddedOptionalParam => true
    _ => false
  }
}

///|
pub extend ApiChange with Show::{to_string, output}

///|
pub impl Show for ApiChange with fn to_string(self : ApiChange) -> String {
  match self {
    RemovedSymbol => "removed-symbol"
    IncompatibleSig => "incompatible-sig"
    AddedRequiredParam => "added-required-param"
    OpenTraitBreaking => "open-trait-breaking"
    AddedSymbol => "added-symbol"
    AddedOptionalParam => "added-optional-param"
    PatchOnly => "patch-only"
  }
}

///|
/// Determine the minimum legal SemVer `Release` bump required for `changes`.
///
/// With `cargo_zero_rule=true` (default), `0.y.z` (`y > 0`) maps breaking changes
/// to `Minor` and additive changes to `Patch`, while `0.0.z` maps all changes to `Patch`.
pub fn classify_bump(
  current : Version,
  changes : ArrayView[ApiChange],
  cargo_zero_rule~ : Bool = true,
) -> Release {
  let mut breaking = false
  let mut additive = false
  for ch in changes {
    if ch.is_breaking() {
      breaking = true
    } else if ch.is_additive() {
      additive = true
    }
  }
  if current.major.is_zero() && cargo_zero_rule {
    if current.minor.is_zero() {
      Patch
    } else if breaking {
      Minor
    } else {
      Patch
    }
  } else if breaking {
    Major
  } else if additive {
    Minor
  } else {
    Patch
  }
}

///|
/// Guard a release against under-bumping by checking `proposed` against `changes`.
///
/// Raises `Refused::Range` when `proposed` fails to strictly advance or falls below
/// the minimum version required by `classify_bump`.
pub fn verify_bump_guard(
  current : Version,
  proposed : Version,
  changes : ArrayView[ApiChange],
  cargo_zero_rule~ : Bool = true,
) -> Unit raise Refused {
  if proposed.precedence_cmp(current) <= 0 {
    fail(
      InvalidRange,
      "proposed version \{proposed} must be strictly greater than \{current}",
      0,
    )
  }
  let required = classify_bump(current, changes, cargo_zero_rule~)
  let minimum = current.inc(required)
  if proposed.precedence_cmp(minimum) < 0 {
    fail(
      InvalidRange,
      "proposed version \{proposed} violates \{required} bump guard from \{current} (minimum \{minimum})",
      0,
    )
  }
}
