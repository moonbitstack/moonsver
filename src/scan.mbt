///|
/// A read-only character cursor with zero-based character positions.
priv struct Cursor {
  chars : Array[Char]
  mut pos : Int32
  limit : Int32
}

///|
fn Cursor::new(s : String) -> Cursor {
  let chars = s.to_array()
  { chars, pos: 0, limit: chars.length(), }
}

///|
fn Cursor::sub(self : Cursor, start : Int32, end : Int32) -> Cursor {
  { chars: self.chars, pos: start, limit: end, }
}

///|
fn Cursor::eof(self : Cursor) -> Bool {
  self.pos >= self.limit
}

///|
fn Cursor::peek(self : Cursor) -> Char? {
  if self.pos < self.limit {
    Some(self.chars[self.pos])
  } else {
    None
  }
}

///|
fn Cursor::bump(self : Cursor) -> Unit {
  if self.pos < self.limit {
    self.pos = self.pos + 1
  }
}

///|
fn Cursor::eat(self : Cursor, c : Char) -> Bool {
  if self.peek() == Some(c) {
    self.bump()
    true
  } else {
    false
  }
}

///|
fn Cursor::skip_spaces(self : Cursor) -> Unit {
  while self.peek().map(is_space).unwrap_or(false) {
    self.bump()
  }
}

///|
fn Cursor::slice(self : Cursor, start : Int32, end : Int32) -> String {
  String::from_array(self.chars[start:end])
}

///|
fn is_space(c : Char) -> Bool {
  c == ' ' || c == '\t' || c == '\n' || c == '\r'
}

///|
fn is_digit(c : Char) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn is_alpha(c : Char) -> Bool {
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
}

///|
fn is_identifier_char(c : Char) -> Bool {
  is_alpha(c) || is_digit(c) || c == '-'
}

///|
fn is_wildcard(c : Char) -> Bool {
  c == '*' || c == 'x' || c == 'X'
}

///|
fn describe_char(c : Char) -> String {
  if is_space(c) {
    "whitespace"
  } else {
    "'\{c}'"
  }
}

///|
priv struct Token {
  text : String
  start : Int32
  end : Int32
}

///|
priv enum TokenOp {
  TNone
  TEq
  TNe
  TGt
  TGe
  TLt
  TLe
  TCaret
  TTilde
}

///|
/// Scan space/comma-separated tokens up to `|` or EOF, gluing standalone operators.
fn scan_conjunct_tokens(cur : Cursor) -> Array[Token] {
  let raw : Array[Token] = []
  while true {
    while cur.peek().map(fn(c) { is_space(c) || c == ',' }).unwrap_or(false) {
      cur.bump()
    }
    if cur.eof() || cur.peek() == Some('|') {
      break
    }
    let start = cur.pos
    while cur
          .peek()
          .map(fn(c) { !is_space(c) && c != ',' && c != '|' })
          .unwrap_or(false) {
      cur.bump()
    }
    raw.push({ text: cur.slice(start, cur.pos), start, end: cur.pos, })
  }
  let out : Array[Token] = []
  let mut i = 0
  while i < raw.length() {
    let t = raw[i]
    let op_only = match t.text {
      ">" | ">=" | "<" | "<=" | "=" | "==" | "!=" | "!" | "^" | "~" | "~>" =>
        true
      _ => false
    }
    if op_only && i + 1 < raw.length() {
      out.push({
        text: t.text + raw[i + 1].text,
        start: t.start,
        end: raw[i + 1].end,
      })
      i = i + 2
    } else {
      out.push(t)
      i = i + 1
    }
  }
  out
}

///|
fn detect_operator(cur : Cursor, syn : Syntax) -> TokenOp raise Refused {
  let pos = cur.pos
  match cur.peek() {
    Some('>') => {
      cur.bump()
      if cur.eat('=') {
        TGe
      } else {
        TGt
      }
    }
    Some('<') => {
      cur.bump()
      if cur.eat('=') {
        TLe
      } else {
        TLt
      }
    }
    Some('!') => {
      cur.bump()
      if !cur.eat('=') {
        fail(UnexpectedChar, "a lone '!'", pos)
      }
      if !syn.allow_ne {
        fail(UnsupportedSyntax, "this grammar does not support '!='", pos)
      }
      TNe
    }
    Some('=') => {
      cur.bump()
      let _ = cur.eat('=')
      TEq
    }
    Some('^') => {
      if !syn.allow_caret {
        fail(UnsupportedSyntax, "this grammar does not support '^'", pos)
      }
      cur.bump()
      TCaret
    }
    Some('~') => {
      cur.bump()
      if cur.eat('>') {
        if !syn.allow_tilde_arrow {
          fail(UnsupportedSyntax, "this grammar does not support '~>'", pos)
        }
      } else if !syn.allow_tilde {
        fail(UnsupportedSyntax, "this grammar does not support '~'", pos)
      }
      TTilde
    }
    _ => TNone
  }
}

///|
fn parse_big_digits(s : String, pos : Int32) -> @bigint.BigInt raise Refused {
  if s.is_empty() || !s.all(is_digit) {
    fail(InvalidNumber, "expected decimal digits: \{s}", pos)
  }
  @string.parse_bigint(s) catch {
    _ => fail(InvalidNumber, "invalid integer: \{s}", pos)
  }
}

///|
fn ascii_lower(s : String) -> String {
  let out : Array[Char] = []
  for c in s {
    out.push(
      if c >= 'A' && c <= 'Z' {
        (c.to_int() + 32).unsafe_to_char()
      } else {
        c
      },
    )
  }
  String::from_array(out)
}

///|
fn split_alnum(s : String) -> Array[String] {
  let out : Array[String] = []
  let chars = s.to_array()
  let mut i = 0
  while i < chars.length() {
    let c = chars[i]
    if c == '-' || c == '.' || c == '_' {
      i = i + 1
      continue
    }
    let start = i
    let dig = is_digit(c)
    while i < chars.length() &&
          chars[i] != '-' &&
          chars[i] != '.' &&
          chars[i] != '_' &&
          is_digit(chars[i]) == dig {
      i = i + 1
    }
    out.push(String::from_array(chars[start:i]))
  }
  out
}

///|
fn parse_nums_prefix(
  parts : Array[String],
  max_n : Int32,
) -> (Array[@bigint.BigInt], Int32) raise Refused {
  let nums : Array[@bigint.BigInt] = []
  let mut idx = 0
  while idx < parts.length() &&
        nums.length() < max_n &&
        parts[idx].all(is_digit) {
    nums.push(parse_big_digits(parts[idx], 0))
    idx = idx + 1
  }
  (nums, idx)
}

///|
fn split_op_prefix(s : String, ops : Array[String]) -> (String, String)? {
  for op in ops {
    if s.has_prefix(op) {
      return Some((op, s[op.length():].trim().to_owned()))
    }
  }
  None
}

///|
fn parse_op_sym(sym : String) -> Op {
  match sym {
    "===" | "==" | "=" => Op::Eq
    "!=" => Op::Ne
    ">=" => Op::Ge
    "<=" => Op::Le
    ">" => Op::Gt
    _ => Op::Lt
  }
}

///|
fn op_to_interval(op : Op, v : Version) -> IntervalSet {
  let u = v.without_build()
  match op {
    Eq => IntervalSet::singleton(u)
    Ne => IntervalSet::singleton(u).complement()
    Gt => IntervalSet::range(Excluded(u), Unbounded)
    Ge => IntervalSet::range(Included(u), Unbounded)
    Lt => IntervalSet::range(Unbounded, Excluded(u))
    Le => IntervalSet::range(Unbounded, Included(u))
  }
}
