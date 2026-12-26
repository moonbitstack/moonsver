///|
test "SV13: classify_bump covers 1.x, 0.y.z, and 0.0.z rules" {
  let v1 = parse_ok("1.2.0")
  assert_eq(
    @moonsver.classify_bump(v1, [@moonsver.RemovedSymbol]).to_string(),
    "major",
  )
  assert_eq(
    @moonsver.classify_bump(v1, [@moonsver.IncompatibleSig]).to_string(),
    "major",
  )
  assert_eq(
    @moonsver.classify_bump(v1, [@moonsver.AddedRequiredParam]).to_string(),
    "major",
  )
  assert_eq(
    @moonsver.classify_bump(v1, [@moonsver.OpenTraitBreaking]).to_string(),
    "major",
  )
  assert_eq(
    @moonsver.classify_bump(v1, [@moonsver.AddedSymbol]).to_string(),
    "minor",
  )
  assert_eq(
    @moonsver.classify_bump(v1, [@moonsver.AddedOptionalParam]).to_string(),
    "minor",
  )
  assert_eq(
    @moonsver.classify_bump(v1, [@moonsver.PatchOnly]).to_string(),
    "patch",
  )
  assert_eq(@moonsver.classify_bump(v1, []).to_string(), "patch")
  assert_eq(
    @moonsver.classify_bump(v1, [
      @moonsver.PatchOnly,
      @moonsver.AddedSymbol,
      @moonsver.RemovedSymbol,
    ]).to_string(),
    "major",
  )

  let v0 = parse_ok("0.2.0")
  assert_eq(
    @moonsver.classify_bump(v0, [@moonsver.RemovedSymbol]).to_string(),
    "minor",
  )
  assert_eq(
    @moonsver.classify_bump(v0, [@moonsver.AddedSymbol]).to_string(),
    "patch",
  )
  assert_eq(
    @moonsver.classify_bump(
      v0,
      [@moonsver.RemovedSymbol],
      cargo_zero_rule=false,
    ).to_string(),
    "major",
  )

  let v00 = parse_ok("0.0.3")
  assert_eq(
    @moonsver.classify_bump(v00, [@moonsver.RemovedSymbol]).to_string(),
    "patch",
  )
  assert_eq(
    @moonsver.classify_bump(
      v00,
      [@moonsver.RemovedSymbol],
      cargo_zero_rule=false,
    ).to_string(),
    "major",
  )
}

///|
test "SV13: verify_bump_guard blocks under-bumping and accepts legal releases" {
  let v120 = parse_ok("1.2.0")
  let v130 = parse_ok("1.3.0")
  let v200 = parse_ok("2.0.0")
  let v020 = parse_ok("0.2.0")
  let v030 = parse_ok("0.3.0")

  // 1.2.0 with RemovedSymbol -> 1.3.0 MUST raise Refused
  assert_true(
    attempt(() => {
      @moonsver.verify_bump_guard(v120, v130, [@moonsver.RemovedSymbol])
    })
    is Failed(@moonsver.Range(_, ..)),
  )
  // 1.2.0 with RemovedSymbol -> 2.0.0 passes
  assert_true(
    attempt(() => {
      @moonsver.verify_bump_guard(v120, v200, [@moonsver.RemovedSymbol])
    })
    is Parsed(_),
  )
  // 0.2.0 -> 0.3.0 passes under cargo_zero_rule=true, fails under false
  assert_true(
    attempt(() => {
      @moonsver.verify_bump_guard(v020, v030, [@moonsver.RemovedSymbol])
    })
    is Parsed(_),
  )
  assert_true(
    attempt(() => {
      @moonsver.verify_bump_guard(
        v020,
        v030,
        [@moonsver.RemovedSymbol],
        cargo_zero_rule=false,
      )
    })
    is Failed(_),
  )
  // Identical version always refused
  assert_true(
    attempt(() => @moonsver.verify_bump_guard(v120, v120, [@moonsver.PatchOnly]))
    is Failed(_),
  )
  assert_eq(
    @moonsver.ApiChange::parse("removed-symbol"),
    @moonsver.RemovedSymbol,
  )
  assert_eq(@moonsver.OpenTraitBreaking.to_string(), "open-trait-breaking")
}
