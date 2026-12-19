wawk is awk in [WebAssembly](https://webassembly.org), sibling to [luwa](https://github.com/serprex/luwa).
Its runtime is written in a macro assembly language & assembled by [`rt/make.awk`](rt/make.awk), an assembler written in awk.
No C, no compiler toolchain: awk to build, a wasm engine to run.

Objects are [WasmGC](https://github.com/WebAssembly/gc) structs & arrays. Linear memory only carries bytes between wasm & the host.

It parses an awk program, compiles the tree to a wasm module, & runs that.

```
ninja                       # LC_ALL=C awk -f rt/make.awk rt/main.wa wawk.wasm
rt/make.awk a.wa b.wa       # assemble each to its own module, a.wasm & b.wasm
./main.js 'NR > 1 { s += $2 } END { print s }' file
./main.js --ast 'NR > 1 { print $1 }'
./scripts/test.js           # test/parse & test/run, --bless to write what they expect
./scripts/bootstrap.sh      # wawk builds wawk.wasm, twice, & checks it matches
./scripts/setup-bench.js    # fetch outside tests & benches into bench/private
./scripts/suite.js          # run onetrue-awk, gawk & GoAWK tests from bench/private
./scripts/bench.js          # time bench/*.awk & bench/private's benches in wawk & gawk
```

[`wawk.js`](wawk.js) loads `wawk.wasm` in node or a browser, with a host that moves bytes, & instantiates the program's module.
[`hostio.js`](hostio.js) is the host for node, [`main.js`](main.js) the command line.
[`index.html`](index.html) & [`ui.js`](ui.js) run it in a browser, deployed to GitHub Pages by CI.
To try it locally, serve this folder, e.g. `python3 -m http.server`.

## Layout

- `rt/make.awk` the assembler, knows nothing of awk
- `rt/main.wa` the module: includes the rest, exports, `init`
- `rt/base.wa` types, token & node constants, macros
- `rt/io.wa` output buffer & syntax errors
- `rt/lex.wa` lexer
- `rt/parse.wa` recursive descent parser
- `rt/dump.wa` prints the tree
- `rt/num.wa` numbers & escapes in text, shared by the lexer & the runtime
- `rt/val.wa` awk values & operations on them
- `rt/run.wa` records, fields, special variables, print, the input loop
- `rt/fmt.wa` printf & sprintf, & numbers to text by CONVFMT & OFMT, with exact decimal digits
- `rt/str.wa` string builtins that don't need regexes
- `rt/arr.wa` awk arrays, a hash table
- `rt/re.wa` regexes: parser, compiler & matcher, & the builtins that use them
- `rt/file.wa` files & commands for getline & print, close, fflush, system, ENVIRON
- `rt/comp.wa` compiles the tree to a wasm module

## The assembly language

Source is whitespace separated tokens, lines don't matter. `#` starts a comment.
`"text"` & `'c'` are single tokens, with escapes `\n \t \r \0 \\ \" \' \xHH`.

### Before assembly

- `include "file"` reads a file, relative to the including file. Each file is read once
- `const NAME token` replaces each later token `NAME` with `token`
- `enum [start] { A B C }` consts counting up, from 0 when start isn't given
- `macro NAME p1 p2 { body }` defines a macro. `NAME x y` puts in its body with `@p1` replaced by `x` & `@p2` by `y`,
  also within a token: `=@p1`, `$@p2.top`. An arg written `{ tokens }` is several tokens, used where a body token is just `@p`.
  `@@` becomes a number new to each expansion, for labels. Macros are expanded wherever they appear, including in args
- `oneof v { A B C }` is 1 when v, one token, equals one of the constants, else 0. With 3 or more constants
  within 32 of each other it tests a bit of a mask, else it compares v with each

### Declarations

```
type NAME func params -> results
type NAME struct [open] [sub=SUPER] { [mut] field:type .. }
type NAME array [open] [sub=SUPER] [mut] elemtype
func NAME p:type .. -> results  code.. end
import func NAME "module" "field" params -> results
import global NAME "module" "field" [mut] type
import memory NAME "module" "field" min [max]
global NAME [mut] type [= code.. end]
string NAME type "text"
tag NAME params
memory NAME min [max]
data NAME [at=offset] "text" or bytes..
dataspan FROM TO
reserve NAME size
export NAME ["as"]
start NAME
header NAME { f1 f2 .. }
```

`data` is put in memory when the module starts. Without `at=` it goes one after another, in the order it's
declared, in the memory from FROM up to TO of `dataspan`. `reserve` sets aside size
bytes there, from a multiple of 8, with nothing put in them. Two of these that overlap are an error, but
addresses in consts aren't checked.

`header` makes data for a module built at run time: `NAME_types` holds this module's types & `NAME_imports`
an import section of f1 f2 .. from module "rt", so it can share our types & call those funcs.
Each f is exported, & `NAME_f` is a const of its index there, `NAME_count` how many.

Value types are `i32 i64 f32 f64 v128`, `&T` for a ref & `?T` for a nullable ref, `T` being a type's name or
`any eq i31 struct array func extern none noextern nofunc exn`, & the short forms `anyref eqref` etc.
Fields can also be `i8 i16`. A sub struct starts with its super's fields, its own follow.

All types go in one rec group, so types can refer to each other in any order, & func types with the same
signature are the same type. A super type comes before its sub types & is marked `open`.

A global without `=` starts as 0 or null.

`string` is a global holding an array of the text, `type` being an array of i8. It's made once, so use it for text
needed often, & don't write to it. `strlit` makes a new array each time, but takes less room for long text.

### Code

Instructions are written as in the text format, `local.get x`, `struct.get node next`, `br_if $done`, operands after the op.
Ops with no `$label` use numbers for depth. On top of those:

- `5` `-1` `0x10` `'a'` push an i32, `1.5` `1e22` an f64. `'ab'`, up to 4 bytes, is the number a load of
  those bytes gives: `p i32.load16_u '--' i32.eq`
- `x` gets local or global x, or calls function x, or pushes the address of reserve x, or of data x.
  A local hides data of the same name, a global or function can't share its name
- `x.f` gets field f of the struct in local or global x, by x's type. `x.f.g` goes on to field g of that, & so on
- `=x` sets local or global x, `:=x` tees local x
- `local x:i32 y:?node` declares locals, anywhere in a function
- `block $l -> i32`, `loop $l`, `if -> i32 i32`, `block type=NAME`: label & block type are optional
- `else cond then .. end` is else if: `then` is an if that takes up the rest of the else, & its `end` also ends the outer if
- `while $l cond do .. end` is a loop that runs while cond is true: `loop $l cond if .. br $l end end`. `$l` is optional, `br $l` in the body goes round again
- `for $l i bound.. do .. end` is `while i bound.. i32.lt_s do .. inc i end`, i being a local or global i32.
  `$l` is optional, `br $l` in the body goes on to the next i
- `switch $l value.. case A .. case B case C .. default .. end` is a `br_table` on the i32 value. Cases are
  constants, one after another share a body. Each body ends with a `br` out of the switch, unless it ends with
  `return`, `unreachable` or `br`. With no default, other values go past the `end`. `$l` is optional, the switch's
  end. Cases should be close together, as the table has an entry for each value from the least to the most
- `br_table $a,$b,$default`
- `throw TAG`, & `try_table $l -> types catch TAG $c catch_all $c .. end`, also `catch_ref` & `catch_all_ref`.
  A catch's label counts from outside the try_table
- `ref.cast &T` / `ref.cast ?T`, same for `ref.test`, `br_on_cast $l ?eq &T`
- `select.t type` is typed select
- loads & stores take `offset=N` `align=N`
- SIMD ops are all there, except relaxed ones. `v128.const i8x16 ..` takes a number for each lane, shapes being
  `i8x16 i16x8 i32x4 i64x2 f32x4 f64x2`. `i8x16.extract_lane_u 3`, `i8x16.shuffle` & 16 lanes,
  `v128.load8_lane offset=N 3`. No shorthand for these: `0 i8x16.splat` is 16 zero bytes
- `typeidx T` & `datalen D` push an i32 of a type's index & a data segment's length
- `strlit T "text"` makes an array T (of bytes, or wider) from a data segment holding the text.
  To name the text use a const: `const HI "hi"`, then `strlit bytes HI`

The module gets a name section with function, local, type, global, field & tag names, so engine errors &
stack traces read in the source's names.
