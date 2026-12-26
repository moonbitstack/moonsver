---
name: moonsver
description: "Parse, compare and bump SemVer 2.0.0 versions, evaluate half-open interval algebra, parse Maven/PEP 440/Go/custom dialects, enforce API bump guards, and run Sans-I/O PubGrub CDCL dependency solving in MoonBit with moonbitstack/moonsver."
---

# moonsver

```bash
moon add moonbitstack/moonsver
```

```moonbit
// moon.pkg
import {
  "moonbitstack/moonsver",
  "moonbitstack/moonsver/solve",
}
```

Parsing and bump-guard failures raise `@moonsver.Refused` (`at()`, `message()`); dependency resolution raises `@solve.SolverError` (`Unsatisfiable(DerivationTree)`, `Exceeded`, `Cancelled`, `ProviderFailed`).

## Parse, compare and bump

```moonbit
fn fits_and_bump(version : String, constraint : String) -> (Bool, String) raise @moonsver.Refused {
  let v = @moonsver.Version::parse(version)
  let ok = @moonsver.Range::parse(constraint).satisfies(v)
  (ok, v.inc(@moonsver.Minor).to_string())
}
```

## Interval algebra and simplification

```moonbit
fn combine_ranges(a : String, b : String) -> String raise @moonsver.Refused {
  let ra = @moonsver.Range::parse(a)
  let rb = @moonsver.Range::parse(b)
  (ra & rb).simplify().format_short()
}
```

## Ecosystem dialects and custom `VersionDialect`

Built-in presets: `Syntax::npm()`, `Syntax::cargo()`, `Syntax::ruby()`, `Syntax::strict()`, `Syntax::maven()`, `Syntax::pep440()`, `Syntax::go_mod()`. Use `Syntax::resolve(base=..., ...)` for `@moonknob.Merge` overrides, or `Syntax::custom(&my_dialect)` for custom `VersionDialect` implementations.

```moonbit
fn check_ecosystem() -> Bool raise @moonsver.Refused {
  @moonsver.satisfies("1.5", "[1.0,2.0)", syntax=@moonsver.Syntax::maven()) &&
  @moonsver.satisfies("1.4.9", "~=1.4.2", syntax=@moonsver.Syntax::pep440()) &&
  @moonsver.satisfies("v1.5.0", "v1.2.0", syntax=@moonsver.Syntax::go_mod())
}
```

## API compatibility bump guard

```moonbit
fn guard_release(cur : String, next : String) -> Unit raise @moonsver.Refused {
  let c = @moonsver.Version::parse(cur)
  let p = @moonsver.Version::parse(next)
  @moonsver.verify_bump_guard(c, p, [@moonsver.RemovedSymbol])
}
```

## PubGrub CDCL dependency solving (`@solve`)

```moonbit
fn solve_deps() -> Map[String, @moonsver.Version] raise {
  let prov = @solve.OfflineDependencyProvider::new()
  prov.add_str("app", "1.0.0", Map([("lib", "^1.0.0")]))
  prov.add_str("lib", "1.0.0", Map([]))
  prov.add_str("lib", "1.3.0", Map([]))
  let rv = @moonsver.version(1, 0, 0)
  let sol = @solve.resolve(prov, "app", rv, strategy=Highest)
  @solve.verify_solution(prov, "app", rv, sol)
  sol
}
```

Use `strategy=Minimal` for Go MVS minimal fixed-point selection, `LockedProvider::new(inner, locked, upgrade_targets=[...])` for minimal lock-file perturbation, and `verify_unsat_tree(tree)` to independently validate any `Unsatisfiable(tree)` conflict certificate.
