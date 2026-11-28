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
| *planned* records, tuples, enums, `T?`, `Result` | stack slots / SSA values | fields in 8-byte-aligned slots, promoted by clever-nat's SROA; passed by address, returned by multiple results |
| *planned* `U128` / `I128` | two `i64` | `adc`/`sbc` carry chains, `umulh` |
| *planned* function values | `faddr` + `calli` | closure environment as an `alloc` block |

- A local is a pre-SSA `var` (`vget`/`vset`); clever-nat's mem2reg makes it SSA.
- No function is marked `mayalias`: Clever's guarantees (distinct `&mut` parameters, buffer
  elements never overlapping headers, fresh allocations) are exactly clever-nat's alias model.

## Calls

- Parameters in declaration order, by value for scalars and buffer headers.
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

## Traps

`trapif #code` with clever-nat's codes: 1 overflow, 2 division by zero, 3 shift amount,
4 index out of bounds, 5 unreachable, 8 precondition. Checked `+ - *` compute narrow types in
`i64` and range-check; 64-bit ones use the `xor` sign test / `umulh` / `smulh`.

## Entry points

- Harness (`cleverc harness --backend=nat`): `@__nat_start` calls `__rt_init`, matches `argv[1]`
  against the root functions with `__rt_cstr_eq`, parses arguments (`__rt_parse_u64/i64/bool`,
  `__rt_parse_hexbits`, `__rt_count_elems` + `__rt_parse_elems` for `[..]` buffers) and prints
  the result like `clever run` (`__rt_print_*`, `__rt_print_elems`).
- Executables of `main(io: Io)`: the next slice (Io members map onto natrt's file / process /
  network functions).
