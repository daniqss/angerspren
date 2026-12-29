# angerspren

A desktop shell for Hyprland written in [Blood](https://blood-lang.org) 0.0.25. It replaces mandra
(Quickshell/QML, `../mandra`) feature for feature, talking Wayland, D-Bus, PipeWire and Hyprland IPC
directly. Read `docs/ARCHITECTURE.md` before touching a package boundary.

## Working here

```sh
nix develop                     # blood, clang, headless sway, grim
blood test pkg/dbus             # inner loop: one package (checks what the tests reach)
blood check && blood lint       # finish gate, once at the end
blood build shell.main -o build/angerspren
```

Rules of this codebase:

- **Protocols are sans-IO.** `wayland`, `dbus`, `pipewire`, `hyprland` take bytes and give bytes. Only
  `sys` calls the kernel and only `shell` runs the poll loop. That is what makes them testable: a test
  feeds bytes, never opens a socket.
- **Never trust input.** Bytes from a socket, a file or an image must not be able to trap. Check a length
  before slicing; a malformed message is dropped or closes that connection, never the shell.
- **Nothing blocks.** One thread, one `poll`. Slow work is a child process.
- **Idle means idle.** No timer runs unless something visible needs it. Ask for frames only while
  something moves.
- C only exists where Blood can't express a C ABI (`pkg/sys/sys.c`, `pkg/paint/text.c`). Don't add more.
- Tests are sentences, use real captured data where possible, and live in `*_tests.blood` next to the
  code. State machines get a `verify` model; codecs get a round-trip property test and a
  "random bytes never trap" property test.
- Comments say why, in lowercase after `//`, docs in `///`. No filler.

## Blood in five minutes

Learn more offline: `blood guide`, `blood guide std|language|ownership|effects|ffi|testing|traps`;
signatures: `blood map --sig 'std.bytes.*'`, `blood show --docs std.sys.command`. Trust those over
memory: the language is newer than any training data, and changes every release.

| Write | Not |
|---|---|
| `let x: u64 = 0` then `x += 1` (every `let` is mutable) | `let mut` |
| `fn f(a: T, mut b: U, move c: V) -> R needs { S } fails { E }` | effects before `->` |
| call `f(a, mut b, move c)`; a dot receiver is implicit: `v.push(x)` | `f(&a)` |
| `.Some(x)`, `.None`, `.Variant { field }`, `if x is .Some(v)`, `let .Some(v) = x else { return }` | `Some(x)`, `if let` |
| `f()?`, `f() ?? fallback`, `try { .. } catch { E { .. } => v }` | `match` on a failure |
| `x.to_u64()`, `x.to_f32()` | `x as u64` |
| `"$name ${a.b}"`, `s.push(t)` | `+` on strings |
| `if a { b } else { c }` | `a ? b : c` |
| `for i in 0..n`, `for x in mut xs`, `for x in move xs` | `.iter()` |
| `xs.filter { x => x.ok }` | `\|x\| x.ok` |
| `x!` does not exist: handle `.None` | unwrap |

No imports: write the full path (`dbus.Message`), or the bare name inside the same namespace.
One `namespace pkg` line starts each file; files of a package share it, including `priv` functions.
`;` only separates statements on one line.

### Traps that cost us time

- Integer arithmetic **traps** on overflow and `a - b` on `u64` traps below zero. Compare first.
- `v[i]` traps out of bounds; `v.get_view(i)` returns an `Option`. `s[a..b]` on `str` traps inside a character.
- `Vec.get`/`Map.get` clone and fail `NotFound`; prefer `get_view`, or `v[i].field` in place.
- A slice of a `str` is a view: store `s[a..b].clone()`.
- A live view (`let r = v[i]`) blocks writes to `v`. Copy the fields you need, or index again.
- `Vec` of non-`Copy`: no moving out of `v[i]`; use `Vec.take`, `Vec.replace`, `swap_remove`.
- Closures passed to calls can't be stored if they capture. Store an enum and `match` instead.
- `match` copies enum payloads: use `match move x` to take owned ones.
- Structs hold no lifetimes: keep ids/indices, not references. There's no `Rc` and no `dyn`.
- `f32`/`f64` need a decimal point: `1.0`. Bare literals need a typed slot or suffix: `1u32`.
- Pass lone defaults with labels: `spawn(argv, "/", capture: true)` fills the options struct.
- `requires`/`ensures` are runtime checks, not proofs. Exhaustive checking is `verify`'s `spec.explore`.
- A `priv fn T.f` is visible only in its own file, but a free `priv fn` is visible across the package.
- `region`, `recur` and `test` are keywords.
- Closures in `if`/`while`/`match` headers need parentheses: `if xs.any({ x => x.ok })`.
- `expr is name` doesn't bind; only variant patterns do. `match` arms with several statements need `{ }`.
- Struct field defaults can't be tuples. A `@derive(Copy)` struct can't hold a `str`.
- `main` can't list an `extern service` in `needs`; `provide` it in the body. A package others depend on needs `entry:` for its own `main` to get host access.
- `f(buf, g(mut buf))` is refused (live view): call `g` first.
- `if c { .Some(x) } else { .None }` needs a typed slot.
- In an `extern`, `[T]` passes the element count: use `@ptr x: [T]` plus your own length for byte counts.
- After adding a `.Blood` dependency run `blood pkg lock`.
- `std.tape.fresh(seed)` in a `(seed: u64)` test gives native tape draws, so property tests can use FFI.
- A capturing closure can't be bound with `let`: write a small `priv fn`. `Option.map` closures take `{ move v => .. }`.
- `mut` can't start an expression (`let .Some(d) = mut c.x`): index again, or use a default struct instead of an `Option`.
- Labels only fill a struct parameter, never a plain `bool`. A function can't return a view of a `const`.
- `[0.7, 0.8]` in a `for` needs a suffix: `[0.7f32, 0.8]`. A `Dep` must list the `caps` its package declares.
- `match`/`is` can't change a payload in place: `std.mem.take(mut opt)`, edit, put it back.
- To return a view into a list, loop by index: a `for` element can't escape. An empty `[]` can't be returned as `[T]` of non-`Copy` `T`: return `Option<[T]>`.
- `[x]` moves `x`, even as a call argument. Lists of tuples need a suffix on the first literal: `[(29i64, "a"), ..]`.
- `@derive(Eq)` compares private bookkeeping too: reset it before asking "did it change?".
- Test helpers that `assert` need `needs { std.test.Asserts }`.
- A public struct with a `priv` field can't be built with a literal from another package, not even `T {}`: give it a `new`.
- A builder taking a body closure must be `@inline` and call the body directly, not from another closure (`view_escapes`).
- `v.slice_mut(a, b).fill(0)` is refused: bind the slice first. `catch` arms need the full type (`image.Error.Malformed`); to drop an error write `(try f()).ok()`.
- `std.num.min/max/clamp` are functions for integers; only floats have the methods. `to_upper` is `s.upper()`.
- `.clone()` on a type parameter needs `<T: std.Clone>`. Struct fields can be `view str`, which avoids clones in option structs.
- `--seeds N` skips tests without a seed: run the plain suite too.
- `try f()` as an expression needs one error type; with several annotate it: `let x: Option<T> = try f()`.
- `.clone()` of a `str` parameter (or of what `trim`/`split_once` return) can still count as a view when returned: take `view str` and use `.to_owned()`, or `s[a..b].clone()`.
- `$name` interpolates in every normal string: `$$` is a dollar (shell snippets!). `??` needs a plain value on its right.
- No default can call a function with `needs`/`fails`, or make a generic value such as `Scene.new<Msg>()`: pass it in the literal.
- A character literal takes no suffix: put a suffixed number first, `[0xff1bu32, 'e']`. Numbers in an `if`/`else` tuple need suffixes.
- `{ (_, s) => .. }` is refused for two-parameter closures: `{ _, s => .. }`. `std.Tape` draws integers with `t.pick(n)`.
- `"${x}%"` can't go straight into a `view str` field: bind it with `let` first. `[a.x, a.y]` moves the fields out of `a`.
- `std.sys.Fs.read` on a device or FIFO never returns, and `stat` doesn't follow links (`resolve` first): paths from other programs need both.
- `Vec.try_remove(i)` returns an `Option`. Property tests run 8 cases by default: run new ones once with `--seeds 200`.
- A syntax error in any file stops the whole workspace from loading. Fix it before anything else.
- C is compiled by nix's clang wrapper; new native libraries go in `nix/devshell.nix` and `nix/packages.nix`.

### Testing

```blood
test "a sentence that says what holds" { assert f(1) == 2 }

test "random bytes never trap" (seed: u64, mut t: std.Tape) {
    let bytes = t.bytes(200)
    let _ = parse(bytes)
}

test "the model holds" {
    let sp = verify.spec<Model, State, Act>(Model {})
    let _ = sp.explore(.{ name: "reveal", deadlock: true })
}
```

`verify` goes in `test_deps: [Dep { name: "verify", source: .Blood }]`. Blood's own packages
(`image`, `svg`, `xml`, `verify`, ...) use `source: .Blood`; ours are found by name.
A package that depends on one with C needs `Dep { name: "sys", allow_ffi: true }`.
