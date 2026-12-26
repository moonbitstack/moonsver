///|
/// Origin of an incompatibility clause in the PubGrub solver.
#derive(Eq, @debug.Debug)
pub(all) enum IncompatCause {
  Root(String, @moonsver.Version)
  NoVersions(String, @moonsver.IntervalSet)
  Dep(String, @moonsver.IntervalSet, String, @moonsver.IntervalSet)
  Custom(String, @moonsver.IntervalSet, String)
  Derived(Incompatibility, Incompatibility)
}

///|
/// A set of package terms that cannot all hold simultaneously.
#derive(Eq, @debug.Debug)
pub(all) struct Incompatibility {
  terms : Map[String, Term]
  cause : IncompatCause
}

///|
pub fn Incompatibility::from_root(
  pkg : String,
  ver : @moonsver.Version,
) -> Incompatibility {
  {
    terms: Map([(pkg, Negative(@moonsver.IntervalSet::singleton(ver)))]),
    cause: Root(pkg, ver),
  }
}

///|
pub fn Incompatibility::from_no_versions(
  pkg : String,
  set : @moonsver.IntervalSet,
) -> Incompatibility {
  { terms: Map([(pkg, Positive(set))]), cause: NoVersions(pkg, set), }
}

///|
pub fn Incompatibility::from_dependency(
  pkg : String,
  pset : @moonsver.IntervalSet,
  dep : String,
  dset : @moonsver.IntervalSet,
) -> Incompatibility {
  let terms : Map[String, Term] = if pkg == dep {
    Map([(pkg, Positive(pset - dset))])
  } else {
    Map([(pkg, Positive(pset)), (dep, Negative(dset))])
  }
  { terms, cause: Dep(pkg, pset, dep, dset), }
}

///|
pub fn Incompatibility::from_custom(
  pkg : String,
  set : @moonsver.IntervalSet,
  reason : String,
) -> Incompatibility {
  { terms: Map([(pkg, Positive(set))]), cause: Custom(pkg, set, reason), }
}

///|
pub fn Incompatibility::from_derived(
  terms : Map[String, Term],
  c1 : Incompatibility,
  c2 : Incompatibility,
) -> Incompatibility {
  { terms, cause: Derived(c1, c2), }
}

///|
fn range_to_allowed_set(
  provider : &DependencyProvider,
  dep_pkg : String,
  dep_range : @moonsver.Range,
) -> @moonsver.IntervalSet raise SolverError {
  let mut set = dep_range.to_intervals()
  if dep_range.policy() != Always {
    for v in provider.list_versions(dep_pkg) {
      if v.is_prerelease() && set.contains(v) && !dep_range.satisfies(v) {
        set = set - @moonsver.IntervalSet::singleton(v)
      }
    }
  }
  set
}

///|
/// Binary set resolution combining two incompatibilities on `pivot`.
fn resolve_incompats(
  inc : Incompatibility,
  prior : Incompatibility,
  pivot : String,
) -> Incompatibility {
  let terms : Map[String, Term] = Map([])
  for q, t in inc.terms {
    if q != pivot {
      terms[q] = t
    }
  }
  for q, t in prior.terms {
    if q != pivot {
      terms[q] = match terms.get(q) {
        Some(prev) => prev.intersect(t)
        None => t
      }
    }
  }
  if inc.terms.get(pivot) is Some(t1) && prior.terms.get(pivot) is Some(t2) {
    let u = t1.union(t2)
    if !u.is_universal() {
      terms[pivot] = u
    }
  }
  Incompatibility::from_derived(terms, inc, prior)
}

///|
/// Independently verify a solved lock map against the provider's original
/// unsimplified `Range` constraints (`P11` solution certificate check).
pub fn verify_solution(
  provider : &DependencyProvider,
  root : String,
  root_version : @moonsver.Version,
  solution : Map[String, @moonsver.Version],
) -> Unit raise SolverError {
  match solution.get(root) {
    Some(v) if v.precedence_cmp(root_version) == 0 => ()
    Some(v) =>
      raise ProviderFailed(
        "solution certificate invalid: root \{root} selected \{v}, expected \{root_version}",
      )
    None =>
      raise ProviderFailed(
        "solution certificate invalid: missing root package \{root}",
      )
  }
  for pkg, ver in solution {
    if pkg != root {
      let avail = provider.list_versions(pkg)
      if !avail.is_empty() && !avail.any(fn(v) { v.precedence_cmp(ver) == 0 }) {
        raise ProviderFailed(
          "solution certificate invalid: \{pkg} \{ver} is not an available version",
        )
      }
    }
    let deps = provider.get_dependencies(pkg, ver)
    for dep_pkg, dep_range in deps {
      match solution.get(dep_pkg) {
        None =>
          raise ProviderFailed(
            "solution certificate invalid: \{pkg} \{ver} requires \{dep_pkg} \{dep_range}, which is absent",
          )
        Some(dep_ver) =>
          if !dep_range.satisfies(dep_ver) {
            raise ProviderFailed(
              "solution certificate invalid: \{pkg} \{ver} requires \{dep_pkg} \{dep_range}, but \{dep_ver} fails satisfies",
            )
          }
      }
    }
  }
}

///|
fn check_external_leaf(
  cause : IncompatCause,
  terms : Map[String, Term],
) -> Unit raise SolverError {
  match cause {
    Root(p, v) => {
      let want = Negative(@moonsver.IntervalSet::singleton(v))
      if terms.length() != 1 || terms.get(p) != Some(want) {
        raise ProviderFailed("unsat certificate invalid: malformed Root leaf")
      }
    }
    NoVersions(p, s) =>
      if s.is_empty() ||
        terms.length() != 1 ||
        terms.get(p) != Some(Positive(s)) {
        raise ProviderFailed(
          "unsat certificate invalid: malformed NoVersions leaf",
        )
      }
    Dep(p, ps, d, ds) =>
      if p == d {
        if terms.length() != 1 || terms.get(p) != Some(Positive(ps - ds)) {
          raise ProviderFailed(
            "unsat certificate invalid: malformed self-Dep leaf",
          )
        }
      } else if terms.length() != 2 ||
        terms.get(p) != Some(Positive(ps)) ||
        terms.get(d) != Some(Negative(ds)) {
        raise ProviderFailed("unsat certificate invalid: malformed Dep leaf")
      }
    Custom(p, ps, _) =>
      if terms.length() != 1 || terms.get(p) != Some(Positive(ps)) {
        raise ProviderFailed("unsat certificate invalid: malformed Custom leaf")
      }
    Derived(_, _) =>
      raise ProviderFailed(
        "unsat certificate invalid: Derived cause inside External leaf",
      )
  }
}

///|
/// Check whether every term required by `expected` is implied by `actual`.
fn clause_subsumes(
  expected : Map[String, Term],
  actual : Map[String, Term],
) -> Bool {
  for pkg, exp_term in expected {
    match actual.get(pkg) {
      None => return false
      Some(act_term) => if !act_term.is_subset_of(exp_term) { return false }
    }
  }
  true
}

///|
fn valid_binary_resolution(
  t1 : Map[String, Term],
  t2 : Map[String, Term],
  concl : Map[String, Term],
) -> Bool {
  for pivot, term1 in t1 {
    guard t2.get(pivot) is Some(term2) else { continue }
    let resolved : Map[String, Term] = Map([])
    let mut vacuous = false
    for q, a in t1 {
      if q != pivot {
        resolved[q] = a
      }
    }
    for q, b in t2 {
      if q != pivot {
        let combined = match resolved.get(q) {
          Some(a) => a.intersect(b)
          None => b
        }
        if combined.is_empty() {
          vacuous = true
          break
        }
        resolved[q] = combined
      }
    }
    if vacuous {
      continue
    }
    let u = term1.union(term2)
    if !u.is_universal() {
      resolved[pivot] = u
    }
    if clause_subsumes(resolved, concl) {
      return true
    }
  }
  false
}

///|
fn verify_node(node : DerivationTree) -> Map[String, Term] raise SolverError {
  match node {
    External(cause, terms) => {
      check_external_leaf(cause, terms)
      terms
    }
    Derived(d) => {
      let t1 = verify_node(d.cause1)
      let t2 = verify_node(d.cause2)
      if !valid_binary_resolution(t1, t2, d.terms) {
        raise ProviderFailed(
          "unsat certificate invalid: binary set resolution step does not entail conclusion",
        )
      }
      d.terms
    }
  }
}

///|
/// Independently validate every binary set-resolution step in a `DerivationTree`
/// (`P11` UNSAT certificate check).
pub fn verify_unsat_tree(
  tree : DerivationTree,
  root? : String,
  root_version? : @moonsver.Version,
) -> Unit raise SolverError {
  let concl = verify_node(tree)
  if concl.is_empty() {
    return
  }
  if concl.length() != 1 {
    raise ProviderFailed(
      "unsat certificate invalid: root conclusion must contain at most 1 term",
    )
  }
  match (root, root_version) {
    (Some(r), Some(rv)) =>
      match concl.get(r) {
        Some(t) if t.contains(rv) => ()
        _ =>
          raise ProviderFailed(
            "unsat certificate invalid: conclusion does not refute root \{r} \{rv}",
          )
      }
    _ =>
      for _, t in concl {
        match t {
          Positive(s) if !s.is_empty() => ()
          _ =>
            raise ProviderFailed(
              "unsat certificate invalid: non-positive root conclusion",
            )
        }
      }
  }
}
