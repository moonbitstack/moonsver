///|
priv struct Assignment {
  pkg : String
  term : Term
  decision_level : Int32
  cause : Incompatibility?
}

///|
priv struct State {
  root : String
  root_ver : @moonsver.Version
  strategy : ResolutionStrategy
  limits : SolverLimits
  mut level : Int32
  mut steps : Int32
  mut clauses : Int32
  assignments : Array[Assignment]
  incompats : Map[String, Array[Incompatibility]]
  decisions : Map[String, @moonsver.Version]
  terms : Map[String, Term]
  fetched : Map[String, Map[@moonsver.Version, Bool]]
}

///|
fn State::tick(
  self : State,
  provider : &DependencyProvider,
) -> Unit raise SolverError {
  self.steps = self.steps + 1
  if self.steps > self.limits.max_steps {
    raise Exceeded("solver step limit exceeded (\{self.limits.max_steps})")
  }
  if provider.should_cancel() {
    raise Cancelled("dependency resolution cancelled by provider")
  }
}

///|
fn State::add_incompat(
  self : State,
  inc : Incompatibility,
) -> Unit raise SolverError {
  self.clauses = self.clauses + 1
  if self.clauses > self.limits.max_clauses {
    raise Exceeded("solver clause limit exceeded (\{self.limits.max_clauses})")
  }
  for pkg, _ in inc.terms {
    self.incompats.get_or_init(pkg, () => []).push(inc)
  }
}

///|
fn State::record(self : State, a : Assignment) -> Unit {
  self.terms[a.pkg] = match self.terms.get(a.pkg) {
    Some(prev) => prev.intersect(a.term)
    None => a.term
  }
  if a.cause is None && a.term is Positive(s) && s.spans().length() == 1 {
    if s.spans()[0].lo is Included(v) {
      self.decisions[a.pkg] = v
    }
  }
}

///|
fn State::assign(
  self : State,
  pkg : String,
  term : Term,
  cause : Incompatibility?,
) -> Unit {
  let a : Assignment = { pkg, term, decision_level: self.level, cause, }
  self.assignments.push(a)
  self.record(a)
}

///|
fn State::backtrack(self : State, target_level : Int32) -> Unit {
  self.level = target_level
  while !self.assignments.is_empty() &&
        self.assignments[self.assignments.length() - 1].decision_level >
        target_level {
    let _ = self.assignments.pop()
  }
  self.decisions.clear()
  self.terms.clear()
  for a in self.assignments {
    self.record(a)
  }
}

///|
priv enum IncompatRel {
  Satisfied
  Almost(String, Term)
  NoneMatch
}

///|
fn State::relation(self : State, inc : Incompatibility) -> IncompatRel {
  let mut unsat : (String, Term)? = None
  for pkg, req in inc.terms {
    match self.terms.get(pkg) {
      Some(cur) if cur.is_subset_of(req) => continue
      Some(cur) if cur.is_disjoint_from(req) => return NoneMatch
      _ => {
        if !(unsat is None) {
          return NoneMatch
        }
        unsat = Some((pkg, req))
      }
    }
  }
  match unsat {
    Some((p, t)) => Almost(p, t)
    None => Satisfied
  }
}

///|
/// Find earliest assignment index in `[0, limit)` whose accumulated term (intersected with `extra`) satisfies `req`.
fn State::find_satisfier(
  self : State,
  pkg : String,
  req : Term,
  limit : Int32,
  extra : Term?,
) -> Int32? {
  let mut acc = extra
  for i in 0..<limit {
    let a = self.assignments[i]
    if a.pkg == pkg {
      let next = match acc {
        Some(prev) => prev.intersect(a.term)
        None => a.term
      }
      acc = Some(next)
      if next.is_subset_of(req) {
        return Some(i)
      }
    }
  }
  None
}

///|
fn State::is_root_failure(self : State, inc : Incompatibility) -> Bool {
  inc.terms.is_empty() ||
  (
    inc.terms.length() == 1 &&
    inc.terms.get(self.root) is Some(Positive(s)) &&
    s.contains(self.root_ver)
  )
}

///|
/// 1-UIP conflict resolution with clause learning and non-chronological backjumping.
fn State::resolve_conflict(
  self : State,
  initial : Incompatibility,
  provider : &DependencyProvider,
) -> String raise SolverError {
  let mut cur = initial
  while !self.is_root_failure(cur) {
    self.tick(provider)
    let mut most_pkg = ""
    let mut sat_idx = -1
    let idx_map : Map[String, Int32] = Map([])
    for pkg, req in cur.terms {
      let idx = self
        .find_satisfier(pkg, req, self.assignments.length(), None)
        .unwrap_or(0)
      idx_map[pkg] = idx
      if idx > sat_idx {
        sat_idx = idx
        most_pkg = pkg
      }
    }
    let sat = self.assignments[sat_idx]
    let mut prev_level = 0
    let mut has_other = false
    for pkg, idx in idx_map {
      if pkg != most_pkg {
        let lvl = self.assignments[idx].decision_level
        if !has_other || lvl > prev_level {
          prev_level = lvl
          has_other = true
        }
      }
    }
    if cur.terms.get(most_pkg) is Some(req) && !sat.term.is_subset_of(req) {
      if self.find_satisfier(most_pkg, req, sat_idx, Some(sat.term))
        is Some(pidx) {
        let lvl = self.assignments[pidx].decision_level
        if !has_other || lvl > prev_level {
          prev_level = lvl
          has_other = true
        }
      }
    }
    let stop = sat.cause is None ||
      (has_other && prev_level < sat.decision_level) ||
      (!has_other && sat.decision_level > 0)
    if stop {
      self.backtrack(if has_other { prev_level } else { 0 })
      self.add_incompat(cur)
      if cur.terms.get(most_pkg) is Some(req) {
        self.assign(most_pkg, req.negate(), Some(cur))
      }
      return most_pkg
    }
    match sat.cause {
      Some(prior) => cur = resolve_incompats(cur, prior, most_pkg)
      None => break
    }
  }
  raise Unsatisfiable(DerivationTree::from_incompatibility(cur))
}

///|
fn State::propagate(
  self : State,
  initial : String,
  provider : &DependencyProvider,
) -> Unit raise SolverError {
  let changed : Array[String] = [initial]
  while !changed.is_empty() {
    self.tick(provider)
    let pkg = changed.pop().unwrap()
    guard self.incompats.get(pkg) is Some(raw) else { continue }
    let list = raw.copy()
    let mut i = list.length() - 1
    while i >= 0 {
      match self.relation(list[i]) {
        Satisfied => {
          let back = self.resolve_conflict(list[i], provider)
          changed.clear()
          changed.push(back)
          break
        }
        Almost(u_pkg, u_term) => {
          self.assign(u_pkg, u_term.negate(), Some(list[i]))
          changed.push(u_pkg)
        }
        NoneMatch => ()
      }
      i = i - 1
    }
  }
}

///|
fn State::choose_next(
  self : State,
  provider : &DependencyProvider,
) -> String? raise SolverError {
  let mut best : (String, Int32, @moonsver.IntervalSet)? = None
  for pkg, term in self.terms {
    if !(self.decisions.get(pkg) is None) {
      continue
    }
    if term is Positive(allowed) {
      let prio = if pkg == self.root {
        2000000
      } else {
        provider.prioritize(pkg, allowed)
      }
      let take = match best {
        None => true
        Some((bp, bpr, _)) => prio > bpr || (prio == bpr && pkg < bp)
      }
      if take {
        best = Some((pkg, prio, allowed))
      }
    }
  }
  guard best is Some((pkg, _, allowed)) else { return None }
  let chosen = if pkg == self.root {
    if allowed.contains(self.root_ver) {
      Some(self.root_ver)
    } else {
      None
    }
  } else {
    provider.choose_version(pkg, allowed, self.strategy)
  }
  guard chosen is Some(ver) else {
    self.add_incompat(Incompatibility::from_no_versions(pkg, allowed))
    return Some(pkg)
  }
  let seen = self.fetched.get_or_init(pkg, () => Map([]))
  let mut conflict = false
  if !(seen.get(ver) is Some(true)) {
    seen[ver] = true
    let vset = @moonsver.IntervalSet::singleton(ver)
    for dep_pkg, dep_range in provider.get_dependencies(pkg, ver) {
      if dep_pkg == pkg {
        if !dep_range.satisfies(ver) {
          self.add_incompat(
            Incompatibility::from_custom(
              pkg, vset, "unsatisfied self-dependency",
            ),
          )
          conflict = true
        }
        continue
      }
      let dset = range_to_allowed_set(provider, dep_pkg, dep_range)
      self.add_incompat(
        Incompatibility::from_dependency(pkg, vset, dep_pkg, dset),
      )
      if self.terms.get(dep_pkg) is Some(cur) &&
        cur.is_subset_of(Negative(dset)) {
        conflict = true
      }
    }
  } else if self.incompats.get(pkg) is Some(list) {
    for inc in list {
      if inc.cause is Dep(p, ps, d, ds) &&
        p == pkg &&
        ps.contains(ver) &&
        self.terms.get(d) is Some(cur) &&
        cur.is_subset_of(Negative(ds)) {
        conflict = true
      }
    }
  }
  if !conflict {
    self.level = self.level + 1
    self.assign(pkg, Positive(@moonsver.IntervalSet::singleton(ver)), None)
  }
  Some(pkg)
}

///|
/// Resolve dependencies for `root` at `root_version` using Nex3 PubGrub CDCL.
pub fn resolve(
  provider : &DependencyProvider,
  root : String,
  root_version : @moonsver.Version,
  strategy~ : ResolutionStrategy = Highest,
  limits~ : SolverLimits = SolverLimits::default(),
) -> Map[String, @moonsver.Version] raise SolverError {
  let state : State = {
    root,
    root_ver: root_version,
    strategy,
    limits,
    level: 0,
    steps: 0,
    clauses: 0,
    assignments: [],
    incompats: Map([]),
    decisions: Map([]),
    terms: Map([]),
    fetched: Map([]),
  }
  state.add_incompat(Incompatibility::from_root(root, root_version))
  let mut next : String? = Some(root)
  while next is Some(pkg) {
    state.propagate(pkg, provider)
    next = state.choose_next(provider)
  }
  state.decisions
}
