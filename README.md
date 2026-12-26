<div align="center">
  <img src="docs/assets/logo.svg" width="76" height="76" alt="moonsver logo">
  <h1>moonsver</h1>
  <p><strong><a href="https://semver.org/spec/v2.0.0.html">Semantic Versioning 2.0.0</a>, interval algebra, ecosystem dialects and PubGrub CDCL solving for MoonBit.</strong></p>

  <p>
    <a href="https://moonbitstack.github.io/moonsver/"><b>Home</b></a> &nbsp;·&nbsp;
    <a href="https://moonbitstack.github.io/moonsver/guide.html"><b>Guide</b></a> &nbsp;·&nbsp;
    <a href="https://moonbitstack.github.io/moonsver/api.html"><b>API</b></a> &nbsp;·&nbsp;
    <a href="https://mooncakes.io/docs/#/moonbitstack/moonsver"><b>Mooncakes</b></a>
  </p>

  <sub>SemVer 2.0.0 · arbitrary precision · IntervalSet · PubGrub CDCL · Apache-2.0</sub>
</div>

---

**moonsver** is a pure, zero-I/O semantic versioning and dependency resolution toolkit for MoonBit across all four targets (`wasm`, `wasm-gc`, `js`, `native`).

- **Arbitrary-precision SemVer 2.0.0.** Core numbers and numeric prerelease identifiers use `BigInt`; `precedence_cmp` follows §11 and `total_cmp` breaks ties on `+build`.
- **Canonical interval boolean algebra.** `IntervalSet` and `Range` support `|`, `&`, `-`, `complement`, `is_subset`, `is_disjoint`, `overlaps`, `simplify` and `format_short`.
- **Multi-ecosystem dialects & open extension.** Built-in `npm`, `cargo`, `ruby`, `strict`, `maven`, `pep440` and `go_mod` presets, `@moonknob.Merge` `Syntax::resolve`, plus `pub(open) trait VersionDialect` via `Syntax::custom`.
- **API bump guards.** `ApiChange`, `classify_bump` and `verify_bump_guard` enforce SemVer and Cargo `0.y.z` compatibility rules.
- **PubGrub CDCL solver (`moonbitstack/moonsver/solve`).** Sans-I/O unit propagation, 1-UIP conflict learning, non-chronological backjumping, `Highest` vs Go MVS `Minimal` strategies, `LockedProvider`, `SolverLimits`, bilingual `DerivationTree` formatting, and independent `verify_solution` / `verify_unsat_tree` certificate checks.
- **Formal Z3 laws (`src/laws`).** Nine machine-checked theorems proved with `moon prove`.

## Install

```moonbit
// moon.pkg
import {
  "moonbitstack/moonsver",
  "moonbitstack/moonsver/solve",
}
```

## Quick start

```moonbit
fn demo() -> Unit raise {
  // Parse, compare, and bump
  let v = @moonsver.Version::parse("1.2.3-alpha.1+build.5")
  assert_eq(v.to_string(), "1.2.3-alpha.1+build.5")
  assert_eq(v.inc(@moonsver.Major).to_string(), "2.0.0")

  // Interval boolean algebra & simplification
  let a = @moonsver.Range::parse("^1.2.0")
  let b = @moonsver.Range::parse(">=1.5.0 <3.0.0")
  let inter = a & b
  assert_eq(inter.to_string(), ">=1.5.0, <2.0.0")
  assert_eq(a.format_short(), "^1.2.0")

  // Ecosystem dialects
  assert_true(@moonsver.satisfies("1.5", "[1.0,2.0)", syntax=@moonsver.Syntax::maven()))
  assert_true(@moonsver.satisfies("1.4.9", "~=1.4.2", syntax=@moonsver.Syntax::pep440()))
  assert_true(@moonsver.satisfies("v1.5.0", "v1.2.0", syntax=@moonsver.Syntax::go_mod()))

  // API compatibility bump guard
  let cur = @moonsver.version(1, 2, 0)
  assert_eq(@moonsver.classify_bump(cur, [@moonsver.RemovedSymbol]).to_string(), "major")
  @moonsver.verify_bump_guard(cur, @moonsver.version(2, 0, 0), [@moonsver.RemovedSymbol])
}
```

## Dependency solving (`moonbitstack/moonsver/solve`)

```moonbit
fn demo_solve() -> Unit raise {
  let provider = @solve.OfflineDependencyProvider::new()
  provider.add_str("app", "1.0.0", Map([("http", "^1.0.0")]))
  provider.add_str("http", "1.0.0", Map([]))
  provider.add_str("http", "1.4.0", Map([]))
  let root_ver = @moonsver.version(1, 0, 0)
  let sol = @solve.resolve(provider, "app", root_ver, strategy=Highest)
  @solve.verify_solution(provider, "app", root_ver, sol)
  assert_eq(sol["http"].to_string(), "1.4.0")
}
```

## Grammars and dialects

| Preset | Bare version | Special syntax |
| --- | --- | --- |
| `Syntax::npm()` | exact | `^`, `~`, `~>`, `\|\|`, hyphen, `1.x`, `v` |
| `Syntax::cargo()` | caret | `^`, `~`, `*`/`1.*` |
| `Syntax::ruby()` | exact | `~>` (last-specified bump), `!=` |
| `Syntax::strict()` | exact | `= > >= < <=`, `*` only |
| `Syntax::maven()` | exact | `[1.0,2.0)`, `(,1.0]`, `[1.0]`, qualifier order `alpha < beta < milestone < rc < snapshot < "" < sp` |
| `Syntax::pep440()` | specifier | `N!` epoch, `~=`, `===`, `.devN`/`aN`/`bN`/`rcN`/`.postN` |
| `Syntax::go_mod()` | `>=` (MVS) | mandatory lowercase `v`, `+incompatible`, pseudo-versions |

Implement `pub(open) trait VersionDialect` and wrap with `Syntax::custom(&dialect)` to register custom schemes such as CalVer. Use `Syntax::resolve(...)` for `@moonknob.Merge` layered overrides.

## Command line

```console
$ moon run src/bin -- range "^0.2.3"
>=0.2.3, <0.3.0

$ moon run src/bin -- interval intersect "^1.0.0" ">=1.5.0 <3.0.0"
>=1.5.0, <2.0.0

$ moon run src/bin -- interval simplify ">=1.2.3 <2.0.0"
^1.2.3

$ moon run src/bin -- diff 1.2.0 2.0.0 removed-symbol
ok (required: major)

$ moon run src/bin -- solve '{"root":"app","version":"1.0.0","packages":{"app":{"1.0.0":{"a":"^1.0.0"}},"a":{"1.0.0":{},"1.2.0":{}}}}'
a=1.2.0
app=1.0.0
```

## JSON

```moonbit
let j : Json = Json(@moonsver.Range::parse("^1.2.3"))
assert_eq(j.stringify(), "\">=1.2.3, <2.0.0\"")
```

## License

Apache-2.0. See [LICENSE](LICENSE).
