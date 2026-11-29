# PoC 1: fast native app emission — before / after

cleverc `feat/nat-backend`, before = f1733ab, after = 7753858. clever-nat: the binary in
`/Users/betterclever/projects/clever-nat` at **5a94fba** (main moved past 13a5118 during the
PoC; both before and after were compiled by this same binary). Apple M-series, macOS, arm64.

"Before" ran with the old pass mask (`--passes 4294964223`). "After" runs at full `-O2`.

## Changes (one commit each, nothing pushed)

| commit | item |
|---|---|
| ec3ffab | 1. full clever-nat `-O2`: the `--passes 4294964223` workaround removed from `bin/cleverc` and `scripts/selfhost_nat_direct.sh`. Both old reproducers are now right at `-O2`: factsElim `repro.natir` gives 969452812557, and `vec_ops` compiles and passes 295/295. |
| ce862b7 | 2. `b.append(b"..")` / `b.append("..")` appends straight from the read-only global (`gaddr` + `__rt_buf_append(h, g, n, 1)`); empty literals emit nothing. `Bytes` / `String` / `Buf<T>.withCapacity(n)` call `__rt_buf_with_cap(n, esz)`. |
| bb447e5 | 3. scope-exit release (`__rt_buf_release`) of owned plain-buffer locals (`Bytes`, `String`, `Buf` / `Array` of scalars). They are released at block end, at `return`, and on reassignment. |
| 7753858 | 4. the `Net` capability natively, plus `Fs.isDir`; clever-redis runs natively. |

Details of item 3:
- A local is tracked only when its initializer is owned: a place (counted), a literal or constructor, or a user / std call.
- Function results and forwarding expressions (`if` / `when` / `?:` / pass-through intrinsics) are now owned.
- Locals are dropped from tracking once a closure is created in their scope.
- `break` and `?` paths keep today's leak.
- `&mut` write-backs and copy-on-write never release (`__rt_buf_cow` already dropped that reference).

Details of item 4:
- `listenOn` (IPv4 text, parsed in the safe Clever helper `src/nat_net.clvr`), `accept`, `recv`, `send`, `close`, `port` and `setNoDelay` use natrt's TCP functions.
- `poller` / `watch` / `wait` use Darwin `kqueue` / `kevent` in generated NatIR.
- `trapSignals` / `stopped` ignore SIGINT and SIGTERM and watch them with a kqueue `EVFILT_SIGNAL`. So `wait` is not cut short by a signal; redis stops within its 100 ms wait.
- Darwin only for now (the core does not receive the target, like `Fs.entry`).

## Gates (after, 7753858)

| gate | result |
|---|---|
| zero-clang self-host at full `-O2` | **PASS**: stage2 == stage3 (`8ecf9883…`), c1 == c2 == c3 |
| tests/cases `--backend=nat` | **186 / 255** (was 187): one regression, `std_heap_deque`, see below |
| C backend | **255 / 255**, **648 / 648** `err_*` |
| clever-redis native vs clang build | the redis-cli session (RESP2 + RESP3, 355 lines) is byte-identical on the first attempt; SIGINT gives a graceful shutdown (`ready to exit, bye bye`) |

**The one regression is not from these emitter changes.** It is caused by enabling full `-O2` (item 1) on clever-nat 5a94fba.
- Disabling the new release code, or reverting `withCapacity`, does not fix it.
- The same NatIR is right at `-O0` and at `-O2` with SCCP off (`--passes 4294967294`), and wrong at full `-O2`.
- Reproducer: `receipts/clever-nat-sccp-repro/` (std `Deque` growth; `trap: index out of bounds`).
- It is not yet proven whether SCCP is wrong or relies on an assumption the NatIR breaks.
- I did not add a new pass-mask workaround; that choice is Track A's / yours.

## Static effect of item 2 (cleverc's own NatIR)

| | before | after |
|---|---|---|
| `__rt_buf_new` call sites | 12,161 | **6,030** (−6,131) |
| NatIR size | 14,886,607 B | **13,274,163 B** (−10.8%) |
| `__rt_buf_release` call sites | 0 | 3,938 |

## Benchmarks (interleaved, best of 3: `scripts/bench_poc1.py out/poc1 3`; outputs identical across all builds)

| workload | native before | native after | cleverc C + clang -O2 | Lean `clever` |
|---|---|---|---|---|
| cleverc self-emit (`nat src/*.clvr`, 13–15 MB NatIR) | 1.476 s, 6,356 MB peak RSS | **1.362 s, 1,085 MB** | 0.629 s, 81 MB | — |
| clever-sat bv-4ed724996c363f66.cnf | 15.974 s | **9.346 s** | 7.900 s | 6.211 s |
| clever-sat bv-8a64587e58700982.cnf | 5.948 s | **3.527 s** | 2.869 s | 2.269 s |
| clever-sqlite: 60k indexed inserts + 200 range aggregates | 5.085 s, 19.3 GB peak RSS | **4.444 s, 20.1 GB** | 2.056 s, 26 MB | 2.016 s, 26 MB |
| clever-redis, redis-benchmark SET `-n 200000 -P 16` | (did not run natively) | **131.6 ms, 1.59 M req/s**, 308 MB | 97.0 ms, 2.22 M req/s, 2.3 MB | 88.4 ms, 2.41 M req/s, 2.4 MB |

What changed, as ratios to the clang -O2 build:
- clever-sat: 2.02× → **1.18×** (bv-4ed7); 2.07× → **1.23×** (bv-8a64).
- cleverc self-emit: 2.35× → **2.17×**, with peak memory **5.9× lower**.
- sqlite: 2.47× → **2.16×**.
- redis now runs, at **0.71×** the clang build's throughput.

Most of the clever-sat gain comes from clever-nat itself (full `-O2` on 5a94fba's SROA / GVN / cold paths); the emitter changes cut allocation and memory.

**Still open (honest):** native sqlite and redis keep their memory until exit (19–20 GB and 308 MB).
- Item 3 releases only plain-buffer *locals*.
- Buffers inside records, enums and maps are never released.
- Function parameters taken by value are never released.

Releasing aggregates and owned parameters is the next step for flat RSS. Another fidelity gap: the native `Fs` does not confine paths to the program's root as the C runtime does. That is why the benchmark's sqlite database path is relative.
