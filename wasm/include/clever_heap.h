/* cleverc on wasm32: the heap of clv_halloc / clv_hrealloc / clv_hfree (the native runtime's
 * runtime/clever_heap.h) as size classes of powers of two over linear memory grown with
 * memory.grow; freed blocks go to their class's free list. The accounting is the native
 * one's (SPEC-v3 §2.4): clv_heap_used counts cost(s) = alignUp(s, 16) + 16 per live block of
 * s bytes, and an allocation that would take it above CLV_HEAP_LIMIT is `__builtin_trap()`
 * (which clv_rt.c makes the trap `out of memory`). clv_raw_alloc / clv_raw_free are blocks
 * outside the accounting (the cells of recursive enums). */
#include <stdint.h>
#include <stddef.h>
static uint64_t clv_heap_used;
extern unsigned char __heap_base;
static uintptr_t clv_w_top;
static void *clv_w_free[40];
static inline __attribute__((unused)) uint64_t clv_heap_cost(uint64_t s) {
  return ((s + 15u) & ~(uint64_t)15u) + 16u;
}
/* count a block costing `cost` in place of one that cost `refund` (0: none) */
static inline __attribute__((unused)) void clv_heap_charge_cost(uint64_t cost, uint64_t refund) {
  if (cost > (uint64_t)CLV_HEAP_LIMIT - clv_heap_used) __builtin_trap();
  clv_heap_used = clv_heap_used + cost - refund;
}
/* the cost of `size`, trapping when it is above the limit (or would overflow) */
static inline uint64_t clv_w_cost(uint64_t size) {
  if (size > (uint64_t)CLV_HEAP_LIMIT) __builtin_trap();
  return clv_heap_cost(size);
}
/* a block's 16-byte prefix: its class and its requested size */
static unsigned clv_w_class(uint64_t n) { unsigned k = 5; while (((uint64_t)1 << k) < n + 16) k++; return k; }
static uint8_t *clv_w_alloc(uint64_t n) {
  unsigned k = clv_w_class(n);
  if (k >= 32) __builtin_trap();
  uint64_t *b;
  if (clv_w_free[k]) { b = (uint64_t *)clv_w_free[k]; clv_w_free[k] = *(void **)b; }
  else {
    if (!clv_w_top) clv_w_top = ((uintptr_t)&__heap_base + 15) & ~(uintptr_t)15;
    uintptr_t need = clv_w_top + ((uintptr_t)1 << k);
    uintptr_t have = (uintptr_t)__builtin_wasm_memory_size(0) * 65536;
    if (need > have) {
      uintptr_t pages = (need - have + 65535) / 65536;
      if (__builtin_wasm_memory_grow(0, pages) == (size_t)-1) __builtin_trap();
    }
    b = (uint64_t *)clv_w_top;
    clv_w_top = need;
  }
  b[0] = k;
  b[1] = n;
  return (uint8_t *)(b + 2);
}
static void clv_w_release(uint8_t *p) {
  uint64_t *b = (uint64_t *)p - 2;
  unsigned k = (unsigned)b[0];
  *(void **)b = clv_w_free[k];
  clv_w_free[k] = b;
}
static __attribute__((unused)) uint8_t *clv_raw_alloc(uint64_t n) { return clv_w_alloc(n); }
static __attribute__((unused)) void clv_raw_free(uint8_t *p) { if (p) clv_w_release(p); }
static __attribute__((unused)) uint8_t *clv_halloc(uint64_t size, uint32_t align) {
  (void)align;
  clv_heap_charge_cost(clv_w_cost(size), 0);
  uint8_t *p = clv_w_alloc(size);
  __builtin_memset(p, 0, (size_t)size);
  return p;
}
static __attribute__((unused)) void clv_hfree(uint8_t *p) {
  if (!p) return;
  clv_heap_used -= clv_heap_cost(((uint64_t *)p)[-1]);
  clv_w_release(p);
}
static __attribute__((unused)) uint8_t *clv_hrealloc(uint8_t *p, uint64_t size) {
  uint64_t cost = clv_w_cost(size);
  if (!p) {
    clv_heap_charge_cost(cost, 0);
    return clv_w_alloc(size);
  }
  uint64_t *b = (uint64_t *)p - 2;
  uint64_t old = b[1];
  clv_heap_charge_cost(cost, clv_heap_cost(old));
  if (size + 16 <= ((uint64_t)1 << b[0])) { b[1] = size; return p; }
  uint8_t *q = clv_w_alloc(size);
  __builtin_memcpy(q, p, (size_t)(old < size ? old : size));
  clv_w_release(p);
  return q;
}
