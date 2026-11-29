# The native ABI of `cleverc --backend=nat` (direct emitter)

`src/emit_nat_direct.clvr` lowers cleverc's typed program straight to clever-nat's NatIR
(`/Users/betterclever/projects/clever-nat/docs/NATIR_FORMAT.md`), compiled by
`clever-nat compile-ir` against `rt/natrt.clvr`. Nothing else is linked in.

## Values

| Clever | NatIR | notes |
|---|---|---|
| `Bool` | `i1` | |
| `U8` / `I8`, `U16` / `I16`, `U32` / `I32`, `U64` / `I64` | `i8`, `i16`, `i32`, `i64` | zero-extended in registers; signed values are sign-extended to `i64` for arithmetic, compares use `slt`/`sgt` |
| `F32`, `F64` | `f32`, `f64` | literals correctly rounded at compile time (`src/fltparse.clvr`); `toBits` canonicalizes NaN as the C runtime does |
| `Unit`, `Never` | none | |
| `Buf<T>`, `Array<T, N>`, `Bytes`, `String` | `i64` | a pointer to a natrt buffer header (data 0, length 8, capacity 16, count 24); elements packed at their natural size |
| records, tuples, enums with payloads, `T?`, `Result` | `i64` (a stack slot's address) | components 8-byte aligned, each rounded to 8; tagged values: tag at 0 (`T?`: 1 = a value; `Result`: 0 = Ok; enums: the variant index), payload at 8; promoted by clever-nat's SROA |
| payload-free enums | `i64` | the variant index (`discriminant` maps declared values) |
| recursive enums | `i64` | a natrt reference-counted block (`__rt_rc_alloc` / `__rt_rc_inc`) with the same layout |
| `U128` / `I128` | `i64` (a 16-byte slot) | low word, high word; natrt `__rt_mul128` / `__rt_divrem128` / shifts |
| `Map<K, V>`, `Set<K>` | `i64` | a reference-counted buffer of sorted entries `(K, V)` / keys (binary search on the structural order) |
| function values | `i64` | a reference-counted environment record: word 0 the function's `faddr`, then the captures; called with `calli` (`[out], env, params`) |

- A local is a pre-SSA `var` (`vget`/`vset`); clever-nat's mem2reg makes it SSA.
- No function is marked `mayalias`: Clever's guarantees (distinct `&mut` parameters, buffer
  elements never overlapping headers, fresh allocations) are exactly clever-nat's alias model.

## Calls

- Parameters in declaration order, by value for scalars and buffer headers; aggregates and
  capabilities by address; an aggregate result through a hidden first parameter (the caller's
  slot). Arguments are evaluated in source order (named ones in any order, defaults last).
- `&mut` of a scalar or a buffer: the address of an 8-byte stack slot of the caller, written
  back after the call (a copy-on-write buffer may be replaced by the callee).
- clever-nat's own convention beyond 8 register arguments (stack arguments) applies.

## Buffers: reference counts and copy on write

- A new buffer: `__rt_buf_new(n, esz)` (zeroed).
- Reading a buffer from a place into a new owner, or `x.share()`: `__rt_buf_retain`.
- Before a mutation through a local (`b[i] = v`, `b.push(v)`, `clear`, `truncate`):
  `h = __rt_buf_cow(h, esz)` and the result is written back to the local.
- `push`: `__rt_buf_push(h, esz)` returns the new element's address.
- Indexing checks `i < len` (`trap #4`).
- Releases at the end of scopes are not emitted yet (memory is reclaimed at exit).
- `X.sub(o, n)` given to a `&mut` parameter: a copy of the range, written back after the call;
  two range views of one call (one `&mut`) are checked for overlap (`trap: overlapping borrows`).

## Traps

`trapif #code` with clever-nat's codes: 1 overflow, 2 division by zero, 3 shift amount,
4 index out of bounds, 5 unreachable, 6 unwrap, 8 precondition, 9 loop measure (traps natrt has
no code for, `invalid value at a boundary` and `overlapping borrows`, are printed by the program
and exit 3). Checked `+ - *` compute narrow types in
`i64` and range-check; 64-bit ones use the `xor` sign test / `umulh` / `smulh`.

## Entry points

- Harness (`cleverc harness --backend=nat`): `@__nat_start` calls `__rt_init`, matches `argv[1]`
  against the root functions with `__rt_cstr_eq`, parses arguments (`__rt_parse_u64/i64/bool`,
  `__rt_parse_hexbits`, `__rt_count_elems` + `__rt_parse_elems` for `[..]` buffers) and prints
  the result like `clever run` (`__rt_print_*`, `__rt_print_elems`).
- Arguments of any readable type: generated readers `nat_rd_<t>` over the Clever helpers of
  `src/nat_harness.clvr` (the C harness's `clv_rd_*` rules), raw bytes in the reference layout
  for aggregates of scalars; `&mut` parameters' final values printed after the result.
- Executables of `main(io: Io)`: the Io record (out 0, err 24, inp 48, fs 64, clock 96, rng 112,
  net 128, args 144) over natrt's file / process / clock / entropy functions; `Fs` handles are
  descriptors + 1, failures all ones.
- clever-nat is run with `--passes 4294965247` (`factsElim` off: see
  receipts/clever-nat-factselim-repro).
