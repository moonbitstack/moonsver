///|
/// The moonsver command line tool: SemVer 2.0.0, intervals, API diff, and PubGrub solve.
let usage_text : String =
  #|moonsver — SemVer 2.0.0, intervals, API diff, and PubGrub solver
  #|Usage:
  #|  moonsver parse|sort <v>... | compare <a> <b> | bump <rel> <v>
  #|  moonsver range <r> | satisfies <v> <r> | max|min <r> <v>...
  #|  moonsver interval <union|intersect|diff|simplify> <rA> [rB]
  #|  moonsver solve <manifest-json> | diff <cur> <next> <change>... | syntax
  #|Options: --syntax <name>  --strategy <highest|minimal>  --no-cargo-zero  --json  -h

///|
fn[T] die(msg : String) -> T {
  eprintln(msg)
  abort("")
}

///|
fn syntax_of(name : String) -> @moonsver.Syntax {
  @moonsver.Syntax::from_name(name).unwrap_or_else(() => {
    die("unknown grammar: \{name}")
  })
}

///|
struct Options {
  syntax : @moonsver.Syntax
  strategy : @solve.ResolutionStrategy
  cargo_zero : Bool
  json : Bool
  positional : Array[String]
}

///|
fn parse_args(argv : Array[String]) -> Options {
  let mut syntax = @moonsver.Syntax::npm()
  let mut strategy : @solve.ResolutionStrategy = Highest
  let mut cargo_zero = true
  let mut json = false
  let positional : Array[String] = []
  let mut i = 1
  while i < argv.length() {
    let a = argv[i]
    if a == "--json" {
      json = true
    } else if a == "--no-cargo-zero" {
      cargo_zero = false
    } else if a == "--syntax" && i + 1 < argv.length() {
      i = i + 1
      syntax = syntax_of(argv[i])
    } else if a.has_prefix("--syntax=") {
      syntax = syntax_of(a[9:].to_owned())
    } else if a == "--strategy" && i + 1 < argv.length() {
      i = i + 1
      strategy = if argv[i] == "minimal" { Minimal } else { Highest }
    } else if a.has_prefix("--strategy=") {
      strategy = if a[11:].to_owned() == "minimal" { Minimal } else { Highest }
    } else if a is ("-h" | "--help" | "help") {
      positional.push("help")
    } else {
      positional.push(a)
    }
    i = i + 1
  }
  { syntax, strategy, cargo_zero, json, positional, }
}

///|
fn parse_one(s : String, syntax : @moonsver.Syntax) -> @moonsver.Version {
  @moonsver.Version::parse(s, syntax~) catch {
    e => die("could not parse \{s}: \{e}")
  }
}

///|
fn range_of(s : String, syntax : @moonsver.Syntax) -> @moonsver.Range {
  @moonsver.Range::parse(s, syntax~) catch {
    e => die("could not parse range \{s}: \{e}")
  }
}

///|
fn cmd_parse(args : ArrayView[String], opts : Options) -> Unit {
  if args.is_empty() {
    die("parse needs at least one version")
  }
  let out : Array[Json] = []
  for input in args {
    let v = parse_one(input, opts.syntax)
    if opts.json {
      let pre = v.prerelease().map(id => Json::string(id.to_string()))
      let bld = v.build().map(Json::string)
      let obj : Map[String, Json] = Map([
        ("input", Json::string(input)),
        ("normalised", Json::string(v.to_string())),
        ("major", Json::string(v.major().to_string())),
        ("minor", Json::string(v.minor().to_string())),
        ("patch", Json::string(v.patch().to_string())),
        ("prerelease", Json::array(pre)),
        ("build", Json::array(bld)),
        ("is_prerelease", Json::boolean(v.is_prerelease())),
      ])
      out.push(Json::object(obj))
    } else {
      println(v.to_string())
    }
  }
  if opts.json {
    println(Json::stringify(Json::array(out), indent=2))
  }
}

///|
fn print_json_obj(pairs : Array[(String, Json)]) -> Unit {
  println(Json::stringify(Json::object(Map(pairs)), indent=2))
}

///|
fn cmd_interval(args : ArrayView[String], opts : Options) -> Unit {
  if args.length() < 2 {
    die("interval needs <union|intersect|diff|simplify> <rA> [rB]")
  }
  let (op, a) = (args[0], range_of(args[1], opts.syntax))
  let res = match op {
    "simplify" => a.simplify(syntax=opts.syntax)
    "union" | "intersect" | "diff" => {
      if args.length() != 3 {
        die("interval \{op} needs two ranges")
      }
      let b = range_of(args[2], opts.syntax)
      if op == "union" {
        a | b
      } else if op == "intersect" {
        a & b
      } else {
        a - b
      }
    }
    _ => die("unknown interval op: \{op}")
  }
  let short = res.format_short(syntax=opts.syntax)
  if opts.json {
    print_json_obj([
      ("op", Json::string(op)),
      ("range", Json::string(res.to_string())),
      ("short", Json::string(short)),
      ("empty", Json::boolean(res.is_empty())),
    ])
  } else {
    println(if op == "simplify" { short } else { res.to_string() })
  }
}

///|
fn cmd_solve(args : ArrayView[String], opts : Options) -> Unit {
  if args.length() != 1 {
    die("solve needs one JSON manifest argument")
  }
  let doc = @json.parse(args[0]) catch {
    e => die("invalid JSON manifest: \{e}")
  }
  guard doc is Object(obj) else { die("manifest must be a JSON object") }
  guard obj.get("root") is Some(String(root)) else {
    die("manifest missing 'root'")
  }
  guard obj.get("version") is Some(String(rv_s)) else {
    die("manifest missing 'version'")
  }
  let root_ver = parse_one(rv_s, opts.syntax)
  let strat = match obj.get("strategy") {
    Some(String("minimal")) => @solve.ResolutionStrategy::Minimal
    Some(String("highest")) => @solve.ResolutionStrategy::Highest
    _ => opts.strategy
  }
  let prov = @solve.OfflineDependencyProvider::new()
  if obj.get("packages") is Some(Object(pkgs)) {
    for pkg, vj in pkgs {
      guard vj is Object(vers) else {
        die("versions for \{pkg} must be an object")
      }
      for vs, dj in vers {
        guard dj is Object(dm) else {
          die("deps for \{pkg}@\{vs} must be an object")
        }
        let deps : Map[String, String] = Map([])
        for d, r in dm {
          guard r is String(rs) else { die("range must be string") }
          deps[d] = rs
        }
        prov.add_str(pkg, vs, deps, syntax=opts.syntax) catch {
          e => die("bad spec: \{e}")
        }
      }
    }
  }
  let sol = @solve.resolve(prov, root, root_ver, strategy=strat) catch {
    @solve.Unsatisfiable(tree) => {
      if opts.json {
        eprintln(
          Json::stringify(
            Json::object(
              Map([("ok", Json::boolean(false)), ("derivation", tree.to_json())]),
            ),
            indent=2,
          ),
        )
      } else {
        eprintln(tree.to_string())
      }
      abort("")
    }
    e => die(e.to_string())
  }
  @solve.verify_solution(prov, root, root_ver, sol) catch {
    e => die(e.to_string())
  }
  let keys : Array[String] = []
  for k, _ in sol {
    keys.push(k)
  }
  keys.sort()
  if opts.json {
    let locked : Map[String, Json] = Map([])
    for k in keys {
      locked[k] = Json::string(sol[k].to_string())
    }
    print_json_obj([
      ("ok", Json::boolean(true)),
      ("locked", Json::object(locked)),
    ])
  } else {
    for k in keys {
      println("\{k}=\{sol[k]}")
    }
  }
}

///|
fn cmd_diff(args : ArrayView[String], opts : Options) -> Unit {
  if args.length() < 3 {
    die("diff needs <current> <proposed> <change>...")
  }
  let (cur, next) = (
    parse_one(args[0], opts.syntax),
    parse_one(args[1], opts.syntax),
  )
  let changes = args[2:].map(s => {
    @moonsver.ApiChange::parse(s) catch {
      e => die(e.message())
    }
  })
  let req = @moonsver.classify_bump(
    cur,
    changes[:],
    cargo_zero_rule=opts.cargo_zero,
  )
  @moonsver.verify_bump_guard(
    cur,
    next,
    changes[:],
    cargo_zero_rule=opts.cargo_zero,
  ) catch {
    e => die(e.message())
  }
  if opts.json {
    print_json_obj([
      ("ok", Json::boolean(true)),
      ("required", Json::string(req.to_string())),
      ("current", Json::string(cur.to_string())),
      ("proposed", Json::string(next.to_string())),
    ])
  } else {
    println("ok (required: \{req})")
  }
}

///|
fn main {
  let opts = parse_args(@env.args())
  if opts.positional.is_empty() {
    println(usage_text)
    return
  }
  let (cmd, rest) = (opts.positional[0], opts.positional[1:])
  match cmd {
    "help" => println(usage_text)
    "parse" => cmd_parse(rest, opts)
    "compare" => {
      if rest.length() != 2 {
        die("compare needs two versions")
      }
      let (a, b) = (
        parse_one(rest[0], @moonsver.Syntax::npm()),
        parse_one(rest[1], @moonsver.Syntax::npm()),
      )
      let d = a.precedence_cmp(b)
      println(d.to_string())
      if d == 0 && a != b {
        eprintln("same precedence, but the versions differ (build metadata)")
      }
    }
    "sort" => {
      if rest.is_empty() {
        die("sort needs at least one version")
      }
      let vs = rest.map(s => parse_one(s, opts.syntax))
      vs.sort()
      for v in vs {
        println(v.to_string())
      }
    }
    "bump" => {
      if rest.length() != 2 {
        die("bump needs a bump kind and a version")
      }
      let rel = @moonsver.Release::parse(rest[0]) catch {
        e => die(e.message())
      }
      println(parse_one(rest[1], opts.syntax).inc(rel).to_string())
    }
    "range" => {
      if rest.length() != 1 {
        die("range needs one range")
      }
      let r = range_of(rest[0], opts.syntax)
      println(
        if opts.json {
          Json::stringify(Json::string(r.to_string()))
        } else {
          r.to_string()
        },
      )
    }
    "satisfies" => {
      if rest.length() != 2 {
        die("satisfies needs a version and a range")
      }
      let ok = range_of(rest[1], opts.syntax).satisfies(
        parse_one(rest[0], opts.syntax),
      )
      println(
        if opts.json {
          Json::stringify(Json::boolean(ok))
        } else {
          ok.to_string()
        },
      )
    }
    "max" | "min" => {
      if rest.length() < 2 {
        die("needs a range and one or more versions")
      }
      let r = range_of(rest[0], opts.syntax)
      let vs = rest[1:].map(s => parse_one(s, opts.syntax))
      let found = if cmd == "max" {
        r.max_satisfying(vs)
      } else {
        r.min_satisfying(vs)
      }
      if found is Some(v) {
        println(v.to_string())
      }
    }
    "interval" => cmd_interval(rest, opts)
    "solve" => cmd_solve(rest, opts)
    "diff" => cmd_diff(rest, opts)
    "syntax" =>
      for
        name in ["npm", "cargo", "ruby", "strict", "maven", "pep440", "go_mod"] {
        println("\{name}: \{syntax_of(name)}")
      }
    _ => {
      eprintln("unknown command: \{cmd}")
      println(usage_text)
      abort("")
    }
  }
}
