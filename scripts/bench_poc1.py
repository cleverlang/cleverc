#!/usr/bin/env python3
"""PoC 1 benchmark: interleaved runs (best wall clock of N, and peak RSS) of the native builds
before / after, the cleverc C + clang -O2 build and the Lean `clever` build.
    scripts/bench_poc1.py OUT_DIR [N]     (binaries as laid out by the PoC; see receipts/poc1_fast_nat.md)
"""
import os, resource, subprocess, sys, time

out = sys.argv[1]
N = int(sys.argv[2]) if len(sys.argv) > 2 else 3
here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SAT = '/Users/betterclever/projects/clever-sat'
SQ = '/tmp/cleverc-apps/w/clever-sqlite'
RD = '/tmp/cleverc-apps/w/clever-redis'


def run(argv, cwd=None, stdin=None, env=None):
    """wall seconds and peak RSS (MB) of one run (its own rusage); its stdout"""
    t = time.perf_counter()
    p = subprocess.Popen(argv, cwd=cwd, stdin=stdin, env=env, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    o = p.stdout.read()
    _, _, ru = os.wait4(p.pid, 0)
    w = time.perf_counter() - t
    return w, ru.ru_maxrss / 1048576, o


def bench(name, variants, prep=None):
    """variants: [(label, thunk)] each returning (wall, rss, output); interleaved N rounds"""
    best = {l: (1e9, 0.0) for l, _ in variants}
    outs = {}
    for _ in range(N):
        for l, f in variants:
            if prep:
                prep(l)
            w, rss, o = f()
            outs[l] = o
            if w < best[l][0]:
                best[l] = (w, rss)
    same = len(set(outs.values())) == 1
    print(f'## {name}  (outputs identical across builds: {same})')
    for l, _ in variants:
        print(f'  {l:28s} {best[l][0]:8.3f} s   peak RSS {best[l][1]:8.1f} MB')
    sys.stdout.flush()


# 1. cleverc emitting its own NatIR (14 MB)
R = here.lstrip('/')
files = [f'{R}/src/{f}' for f in sorted(os.listdir(f'{here}/src')) if f.endswith('.clvr')]
def selfemit(core):
    return lambda: run([core, 'nat', *files, '-o', f'{out.lstrip("/")}/self.natir'], cwd='/')[0:2] + (b'',)
bench('cleverc self-emit (nat src/*.clvr)', [
    ('native before', selfemit(f'{out}/before/cleverc-nat')),
    ('native after', selfemit(f'{out}/after/cleverc-nat')),
    ('cleverc C + clang -O2', selfemit(f'{out}/after/core-c')),
])

# 2. clever-sat
env = dict(os.environ, CLEVER_ROOT='/')
for cnf in ['bv-4ed724996c363f66.cnf', 'bv-8a64587e58700982.cnf']:
    f = f'{SAT}/out/suite/{cnf}'
    bench(f'clever-sat {cnf}', [(l, (lambda b: lambda: run([b, f], cwd='/', env=env))(b)) for l, b in [
        ('native before', f'{out}/before/sat'), ('native after', f'{out}/after/sat'),
        ('cleverc C + clang -O2', f'{here}/out/apps_nat/clever-sat-cc'), ('Lean clever', '/tmp/cleverc-apps/sat/lean-sat')]])

# 3. clever-sqlite: 60k indexed inserts in a transaction, 200 range aggregates, one GROUP BY
def sq(b, db):
    def f():
        if os.path.exists(f'{SQ}/{db}'):
            os.remove(f'{SQ}/{db}')
        with open(f'{SQ}/out/bench.sql', 'rb') as i:
            return run([b, db], cwd=SQ, stdin=i)
    return f
bench('clever-sqlite workload', [(l, sq(b, f'out/poc1_sq_{i}.db')) for i, (l, b) in enumerate([
    ('native before', f'{out}/before/sqlite'), ('native after', f'{out}/after/sqlite'),
    ('cleverc C + clang -O2', f'{SQ}/out/clever-sqlite-cc'), ('Lean clever', f'{SQ}/out/clever-sqlite')])])

# 4. clever-redis: redis-benchmark, 200k SET with 16 commands per pipeline (best throughput)
def rd(b, port):
    def f():
        s = subprocess.Popen([b, '--port', str(port)], cwd=RD, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for _ in range(200):
            if subprocess.run(['/opt/homebrew/bin/redis-cli', '-p', str(port), 'ping'], capture_output=True).stdout.strip() == b'PONG':
                break
            time.sleep(0.02)
        w, _, o = run(['/opt/homebrew/bin/redis-benchmark', '-p', str(port), '-t', 'set', '-n', '200000', '-P', '16', '-q'])
        rps = o.decode().rsplit('SET:', 1)[1].split('requests')[0].strip()
        s.terminate()
        _, _, ru = os.wait4(s.pid, 0)
        return w, ru.ru_maxrss / 1048576, rps.encode()
    return f
best = {}
for _ in range(N):
    for i, (l, b) in enumerate([('native after', f'{RD}/out/clever-redis-natd'), ('cleverc C + clang -O2', f'{RD}/out/clever-redis-cc'),
                                ('Lean clever', f'{RD}/out/clever-redis')]):
        w, rss, rps = rd(b, 18500 + i)()
        if l not in best or w < best[l][0]:
            best[l] = (w, rss, rps.decode())
print('## clever-redis redis-benchmark SET -n 200000 -P 16')
for l, (w, rss, rps) in best.items():
    print(f'  {l:28s} {w * 1000:8.1f} ms  {rps:>12s} req/s   server peak RSS {rss:8.1f} MB')
