///|
/// Nex3 causal derivation tree explaining why dependency resolution failed.
#derive(Eq, @debug.Debug)
pub(all) enum DerivationTree {
  External(IncompatCause, Map[String, Term])
  Derived(DerivedNode)
}

///|
/// An internal resolution step combining two causal branches.
#derive(Eq, @debug.Debug)
pub(all) struct DerivedNode {
  terms : Map[String, Term]
  cause1 : DerivationTree
  cause2 : DerivationTree
  shared_id : Int32?
}

///|
fn terms_key(terms : Map[String, Term]) -> String {
  let keys : Array[String] = []
  for k, _ in terms {
    keys.push(k)
  }
  keys.sort()
  keys.map(fn(k) { "\{k}:\{terms[k]}" }).join(";")
}

///|
fn count_refs(inc : Incompatibility, counts : Map[String, Int32]) -> Unit {
  match inc.cause {
    Derived(c1, c2) => {
      let key = terms_key(inc.terms)
      counts[key] = counts.get(key).unwrap_or(0) + 1
      if counts[key] == 1 {
        count_refs(c1, counts)
        count_refs(c2, counts)
      }
    }
    _ => ()
  }
}

///|
/// Build a `DerivationTree` from a conflicting `Incompatibility`, numbering shared branches.
pub fn DerivationTree::from_incompatibility(
  inc : Incompatibility,
) -> DerivationTree {
  let counts : Map[String, Int32] = Map([])
  count_refs(inc, counts)
  let ids : Map[String, Int32] = Map([])
  let mut next_id = 1
  fn build(node : Incompatibility) -> DerivationTree {
    match node.cause {
      Derived(c1, c2) => {
        let key = terms_key(node.terms)
        let sid = if counts.get(key).unwrap_or(0) > 1 {
          match ids.get(key) {
            Some(id) => Some(id)
            None => {
              let id = next_id
              next_id = next_id + 1
              ids[key] = id
              Some(id)
            }
          }
        } else {
          None
        }
        Derived({
          terms: node.terms,
          cause1: build(c1),
          cause2: build(c2),
          shared_id: sid,
        })
      }
      other => External(other, node.terms)
    }
  }
  build(inc)
}

///|
/// The incompatibility terms concluded by the root of this derivation tree.
pub fn DerivationTree::terms(self : DerivationTree) -> Map[String, Term] {
  match self {
    External(_, t) => t
    Derived(n) => n.terms
  }
}

///|
/// Open contract for formatting conflict derivation trees into human or IDE diagnostics.
#must_implement_one(format_tree, format_external)
pub(open) trait ConflictFormatter {
  fn format_tree(Self, DerivationTree) -> String = _
  fn format_external(Self, IncompatCause, Map[String, Term]) -> String = _
  fn format_derived(Self, String, String, Map[String, Term], Int32?) -> String = _
}

///|
impl ConflictFormatter with fn format_tree(self, tree) {
  let lines : Array[String] = []
  let shown : Map[Int32, Bool] = Map([])
  fn render(node : DerivationTree) -> String {
    match node {
      External(cause, terms) => self.format_external(cause, terms)
      Derived(d) => {
        if d.shared_id is Some(id) && shown.get(id) is Some(true) {
          return "(\{id})"
        }
        let s1 = match d.cause1 {
          External(c, t) => self.format_external(c, t)
          Derived(sub) =>
            match sub.shared_id {
              Some(id) if shown.get(id) is Some(true) => "(\{id})"
              _ => render(d.cause1)
            }
        }
        let s2 = match d.cause2 {
          External(c, t) => self.format_external(c, t)
          Derived(sub) =>
            match sub.shared_id {
              Some(id) if shown.get(id) is Some(true) => "(\{id})"
              _ => render(d.cause2)
            }
        }
        let text = self.format_derived(s1, s2, d.terms, d.shared_id)
        if d.shared_id is Some(id) {
          shown[id] = true
          lines.push("(\{id}) \{text}")
          return "(\{id})"
        }
        text
      }
    }
  }
  let top = render(tree)
  if lines.is_empty() {
    top
  } else {
    lines.push(top)
    lines.join("\n")
  }
}

///|
impl ConflictFormatter with fn format_external(_, cause, _) {
  format_cause_en(cause)
}

///|
impl ConflictFormatter with fn format_derived(_, left, right, terms, _) {
  "Because \{left} and \{right}, \{format_concl_en(terms)}."
}

///|
fn format_cause_en(cause : IncompatCause) -> String {
  match cause {
    Root(p, v) => "root \{p} \{v} is required"
    NoVersions(p, s) => "no versions of \{p} match \{s}"
    Dep(p, ps, d, ds) => "\{p} \{ps} depends on \{d} \{ds}"
    Custom(p, ps, reason) => "\{p} \{ps} is unavailable (\{reason})"
    Derived(_, _) => "derived conflict"
  }
}

///|
fn format_concl_en(terms : Map[String, Term]) -> String {
  if terms.is_empty() {
    return "version solving failed"
  }
  let keys : Array[String] = []
  for k, _ in terms {
    keys.push(k)
  }
  keys.sort()
  if keys.length() == 1 {
    let p = keys[0]
    match terms[p] {
      Positive(s) => "\{p} \{s} is forbidden"
      Negative(s) => "\{p} \{s} is required"
    }
  } else {
    let parts = keys.map(fn(k) { "\{k} \{terms[k]}" })
    parts.join(" and ") + " are incompatible"
  }
}

///|
/// Built-in English Nex3 narrative conflict formatter.
pub struct EnglishFormatter {}

///|
pub fn EnglishFormatter::new() -> EnglishFormatter {
  EnglishFormatter::{ }
}

///|
pub impl ConflictFormatter for EnglishFormatter with fn format_external(
  _,
  cause,
  _,
) {
  format_cause_en(cause)
}

///|
/// Built-in bilingual (`"en"` / `"zh"`) conflict formatter.
pub struct BilingualFormatter {
  lang : String
}

///|
pub fn BilingualFormatter::new(lang~ : String = "zh") -> BilingualFormatter {
  { lang, }
}

///|
pub impl ConflictFormatter for BilingualFormatter with fn format_external(
  self,
  cause,
  _,
) {
  if self.lang != "zh" {
    return format_cause_en(cause)
  }
  match cause {
    Root(p, v) => "根包 \{p} \{v} 必须被选中"
    NoVersions(p, s) => "\{p} 没有满足 \{s} 的可用版本"
    Dep(p, ps, d, ds) => "\{p} \{ps} 依赖 \{d} \{ds}"
    Custom(p, ps, reason) => "\{p} \{ps} 不可用（\{reason}）"
    Derived(_, _) => "推导冲突"
  }
}

///|
pub impl ConflictFormatter for BilingualFormatter with fn format_derived(
  self,
  left,
  right,
  terms,
  _,
) {
  if self.lang != "zh" {
    return "Because \{left} and \{right}, \{format_concl_en(terms)}."
  }
  let concl = if terms.is_empty() {
    "版本求解失败"
  } else {
    let keys : Array[String] = []
    for k, _ in terms {
      keys.push(k)
    }
    keys.sort()
    if keys.length() == 1 {
      "\{keys[0]} \{terms[keys[0]]} 无法满足"
    } else {
      keys.map(fn(k) { "\{k} \{terms[k]}" }).join(" 与 ") + " 互相冲突"
    }
  }
  "因为 \{left}，且 \{right}，所以 \{concl}。"
}

///|
/// Terminal aligned box-drawing tree formatter.
pub struct TreeFormatter {}

///|
pub fn TreeFormatter::new() -> TreeFormatter {
  TreeFormatter::{ }
}

///|
pub impl ConflictFormatter for TreeFormatter with fn format_tree(_, tree) {
  let out : Array[String] = []
  fn walk(node : DerivationTree, prefix : String, last : Bool, root : Bool) {
    let conn = if root {
      ""
    } else if last {
      "└── "
    } else {
      "├── "
    }
    let child_pref = if root {
      ""
    } else if last {
      prefix + "    "
    } else {
      prefix + "│   "
    }
    match node {
      External(cause, _) =>
        out.push("\{prefix}\{conn}\{format_cause_en(cause)}")
      Derived(d) => {
        let tag = match d.shared_id {
          Some(id) => " [(\{id})]"
          None => ""
        }
        out.push("\{prefix}\{conn}\{format_concl_en(d.terms)}\{tag}")
        walk(d.cause1, child_pref, false, false)
        walk(d.cause2, child_pref, true, false)
      }
    }
  }
  walk(tree, "", true, true)
  out.join("\n")
}

///|
/// Render this derivation tree with any custom or built-in `ConflictFormatter`.
pub fn DerivationTree::format_with(
  self : DerivationTree,
  formatter : &ConflictFormatter,
) -> String {
  formatter.format_tree(self)
}

///|
pub extend DerivationTree with Show::{to_string, output}

///|
pub impl Show for DerivationTree with fn output(self, logger) {
  logger.write_string(self.format_with(EnglishFormatter::new()))
}

///|
pub extend DerivationTree with @json.ToJson::{to_json}

///|
pub impl @json.ToJson for DerivationTree with fn to_json(self) {
  let obj : Map[String, Json] = Map([])
  let terms_obj : Map[String, Json] = Map([])
  for k, t in self.terms() {
    terms_obj[k] = Json::string(t.to_string())
  }
  obj["terms"] = Json::object(terms_obj)
  match self {
    External(cause, _) => {
      obj["kind"] = Json::string("external")
      obj["reason"] = Json::string(format_cause_en(cause))
    }
    Derived(d) => {
      obj["kind"] = Json::string("derived")
      if d.shared_id is Some(id) {
        obj["shared_id"] = Json::number(id.to_double())
      }
      obj["cause1"] = d.cause1.to_json()
      obj["cause2"] = d.cause2.to_json()
    }
  }
  Json::object(obj)
}
