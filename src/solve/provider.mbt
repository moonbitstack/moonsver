///|
/// A positive or negative version-set assertion about a package.
#derive(Eq, @debug.Debug)
pub(all) enum Term {
  Positive(@moonsver.IntervalSet)
  Negative(@moonsver.IntervalSet)
}

///|
pub fn Term::any() -> Term {
  Positive(@moonsver.IntervalSet::any())
}

///|
pub fn Term::empty() -> Term {
  Positive(@moonsver.IntervalSet::empty())
}

///|
pub fn Term::is_positive(self : Term) -> Bool {
  self is Positive(_)
}

///|
pub fn Term::is_empty(self : Term) -> Bool {
  match self {
    Positive(s) => s.is_empty()
    Negative(_) => false
  }
}

///|
pub fn Term::is_universal(self : Term) -> Bool {
  match self {
    Negative(s) => s.is_empty()
    Positive(_) => false
  }
}

///|
pub fn Term::negate(self : Term) -> Term {
  match self {
    Positive(s) => Negative(s)
    Negative(s) => Positive(s)
  }
}

///|
pub fn Term::contains(self : Term, v : @moonsver.Version) -> Bool {
  match self {
    Positive(s) => s.contains(v)
    Negative(s) => !s.contains(v)
  }
}

///|
/// Conjunction (`self ∩ other`).
pub fn Term::intersect(self : Term, other : Term) -> Term {
  match (self, other) {
    (Positive(a), Positive(b)) => Positive(a & b)
    (Positive(a), Negative(b)) => Positive(a - b)
    (Negative(a), Positive(b)) => Positive(b - a)
    (Negative(a), Negative(b)) => Negative(a | b)
  }
}

///|
/// Disjunction (`self ∪ other`).
pub fn Term::union(self : Term, other : Term) -> Term {
  match (self, other) {
    (Positive(a), Positive(b)) => Positive(a | b)
    (Positive(a), Negative(b)) => Negative(b - a)
    (Negative(a), Positive(b)) => Negative(a - b)
    (Negative(a), Negative(b)) => Negative(a & b)
  }
}

///|
pub fn Term::difference(self : Term, other : Term) -> Term {
  self.intersect(other.negate())
}

///|
pub fn Term::is_subset_of(self : Term, other : Term) -> Bool {
  self.difference(other).is_empty()
}

///|
pub fn Term::is_disjoint_from(self : Term, other : Term) -> Bool {
  self.intersect(other).is_empty()
}

///|
pub extend Term with Show::{to_string, output}

///|
pub impl Show for Term with fn output(self, logger) {
  match self {
    Positive(s) => logger.write_string(s.to_string())
    Negative(s) => logger.write_string("not(\{s})")
  }
}

///|
/// Version selection strategy: Cargo/npm highest vs Go MVS minimal.
#derive(Eq, Compare, Hash, @debug.Debug)
pub(all) enum ResolutionStrategy {
  Highest
  Minimal
}

///|
/// Resource limits preventing exponential blowup during dependency solving.
#derive(Eq, @debug.Debug)
pub(all) struct SolverLimits {
  max_steps : Int32
  max_clauses : Int32
}

///|
pub fn SolverLimits::default() -> SolverLimits {
  { max_steps: 10000, max_clauses: 10000, }
}

///|
/// Resolve a base `SolverLimits` against overrides via `@moonknob.Merge`.
#callsite(autofill(loc))
pub fn SolverLimits::resolve(
  base~ : SolverLimits = SolverLimits::default(),
  max_steps? : Int32,
  max_clauses? : Int32,
  wins~ : @moonknob.Wins = Extra,
  clash~ : @moonknob.OnClash[SolverLimits] = Ignore,
  loc~ : SourceLoc,
) -> SolverLimits {
  let m = @moonknob.Merge::new(wins)
  let merged : SolverLimits = {
    max_steps: m.pick("max_steps", base.max_steps, max_steps),
    max_clauses: m.pick("max_clauses", base.max_clauses, max_clauses),
  }
  m.settle(clash, base, merged, "SolverLimits::resolve (\{loc})", loc~)
}

///|
/// Errors raised by dependency resolution and certificate verification.
pub(all) suberror SolverError {
  Unsatisfiable(DerivationTree)
  Exceeded(String)
  Cancelled(String)
  ProviderFailed(String)
}

///|
pub extend SolverError with Show::{to_string, output}

///|
pub impl Show for SolverError with fn output(self, logger) {
  let msg = match self {
    Unsatisfiable(tree) => "unsatisfiable:\n\{tree}"
    Exceeded(m) => "exceeded: \{m}"
    Cancelled(m) => "cancelled: \{m}"
    ProviderFailed(m) => "provider failed: \{m}"
  }
  logger.write_string(msg)
}

///|
pub extend SolverError with @debug.Debug::{to_repr}

///|
pub impl @debug.Debug for SolverError with fn to_repr(self) {
  @debug.Repr(self.to_string())
}

///|
/// Open Sans-I/O dependency provider contract for PubGrub solving.
#must_implement_one(list_versions, choose_version)
pub(open) trait DependencyProvider {
  fn prioritize(Self, String, @moonsver.IntervalSet) -> Int32 = _
  fn list_versions(Self, String) -> Array[@moonsver.Version] raise SolverError = _
  fn choose_version(Self, String, @moonsver.IntervalSet, ResolutionStrategy) -> @moonsver.Version? raise SolverError = _
  fn get_dependencies(Self, String, @moonsver.Version) -> Map[
    String,
    @moonsver.Range,
  ] raise SolverError
  fn should_cancel(Self) -> Bool = _
}

///|
impl DependencyProvider with fn prioritize(_, _, _) {
  0
}

///|
impl DependencyProvider with fn list_versions(_, _) {
  []
}

///|
impl DependencyProvider with fn should_cancel(_) {
  false
}

///|
impl DependencyProvider with fn choose_version(self, pkg, allowed, strategy) {
  let matching = self.list_versions(pkg).filter(v => allowed.contains(v))
  if matching.is_empty() {
    return None
  }
  matching.sort()
  Some(
    match strategy {
      Highest => matching[matching.length() - 1]
      Minimal => matching[0]
    },
  )
}

///|
/// Pure in-memory dependency provider for offline resolution and testing.
pub struct OfflineDependencyProvider {
  packages : Map[String, Map[@moonsver.Version, Map[String, @moonsver.Range]]]
}

///|
pub fn OfflineDependencyProvider::new() -> OfflineDependencyProvider {
  { packages: Map([]), }
}

///|
pub fn OfflineDependencyProvider::add(
  self : OfflineDependencyProvider,
  pkg : String,
  version : @moonsver.Version,
  deps : Map[String, @moonsver.Range],
) -> Unit {
  let vers = self.packages.get_or_init(pkg, () => Map([]))
  vers[version] = deps
}

///|
pub fn OfflineDependencyProvider::add_str(
  self : OfflineDependencyProvider,
  pkg : String,
  version : String,
  deps : Map[String, String],
  syntax~ : @moonsver.Syntax = @moonsver.Syntax::npm(),
) -> Unit raise @moonsver.Refused {
  let parsed : Map[String, @moonsver.Range] = Map([])
  for d, r in deps {
    parsed[d] = @moonsver.Range::parse(r, syntax~)
  }
  self.add(pkg, @moonsver.Version::parse(version, syntax~), parsed)
}

///|
pub impl DependencyProvider for OfflineDependencyProvider with fn prioritize(
  self,
  pkg,
  allowed,
) {
  let mut count = 0
  if self.packages.get(pkg) is Some(vers) {
    for v, _ in vers {
      if allowed.contains(v) {
        count = count + 1
      }
    }
  }
  if count == 0 {
    1000000
  } else {
    100000 - count
  }
}

///|
pub impl DependencyProvider for OfflineDependencyProvider with fn list_versions(
  self,
  pkg,
) {
  let out : Array[@moonsver.Version] = []
  if self.packages.get(pkg) is Some(vers) {
    for v, _ in vers {
      out.push(v)
    }
  }
  out.sort()
  out
}

///|
pub impl DependencyProvider for OfflineDependencyProvider with fn get_dependencies(
  self,
  pkg,
  version,
) {
  match self.packages.get(pkg) {
    Some(vers) => vers.get(version).unwrap_or(Map([]))
    None => Map([])
  }
}

///|
/// Decorator preferring previously locked versions except for explicit upgrade targets.
pub struct LockedProvider {
  inner : &DependencyProvider
  locked : Map[String, @moonsver.Version]
  upgrade : Map[String, Bool]
}

///|
pub fn LockedProvider::new(
  inner : &DependencyProvider,
  locked : Map[String, @moonsver.Version],
  upgrade_targets~ : ArrayView[String] = [],
) -> LockedProvider {
  let upgrade : Map[String, Bool] = Map([])
  for t in upgrade_targets {
    upgrade[t] = true
  }
  { inner, locked, upgrade, }
}

///|
pub impl DependencyProvider for LockedProvider with fn prioritize(self, p, a) {
  self.inner.prioritize(p, a)
}

///|
pub impl DependencyProvider for LockedProvider with fn list_versions(self, p) {
  self.inner.list_versions(p)
}

///|
pub impl DependencyProvider for LockedProvider with fn get_dependencies(
  self,
  p,
  v,
) {
  self.inner.get_dependencies(p, v)
}

///|
pub impl DependencyProvider for LockedProvider with fn should_cancel(self) {
  self.inner.should_cancel()
}

///|
pub impl DependencyProvider for LockedProvider with fn choose_version(
  self,
  pkg,
  allowed,
  strategy,
) {
  if !(self.upgrade.get(pkg) is Some(true)) {
    if self.locked.get(pkg) is Some(pin) && allowed.contains(pin) {
      let avail = self.inner.list_versions(pkg)
      if avail.is_empty() || avail.any(v => v.precedence_cmp(pin) == 0) {
        return Some(pin)
      }
    }
  }
  self.inner.choose_version(pkg, allowed, strategy)
}
