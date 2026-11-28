/* cleverc on wasm32: the heap of clv_hrealloc / clv_hfree (the native runtime's
 * runtime/clever_heap.h) as size classes of powers of two over linear memory grown with
 * memory.grow; freed blocks go to their class's free list. clv_heap_used counts the bytes
 * of live blocks (the leak check). */
#include <stdint.h>
#include <stddef.h>
static uint64_t clv_heap_used;
extern unsigned char __heap_base;
static uintptr_t clv_w_top;
static void *clv_w_free[40];
static unsigned clv_w_class(uint64_t n) { unsigned k = 4; while (((uint64_t)1 << k) < n + 8) k++; return k; }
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
  clv_heap_used += (uint64_t)1 << k;
  return (uint8_t *)(b + 1);
}
static __attribute__((unused)) void clv_hfree(uint8_t *p) {
  if (!p) return;
  uint64_t *b = (uint64_t *)p - 1;
  unsigned k = (unsigned)b[0];
  clv_heap_used -= (uint64_t)1 << k;
  *(void **)b = clv_w_free[k];
  clv_w_free[k] = b;
}
static __attribute__((unused)) uint8_t *clv_hrealloc(uint8_t *p, uint64_t size) {
  if (!p) return clv_w_alloc(size);
  uint64_t *b = (uint64_t *)p - 1;
  unsigned k = (unsigned)b[0];
  if (size + 8 <= ((uint64_t)1 << k)) return p;
  uint8_t *q = clv_w_alloc(size);
  __builtin_memcpy(q, p, ((uint64_t)1 << k) - 8);
  clv_hfree(p);
  return q;
}
/* a zeroed block (runtime/clever_heap.h's clv_halloc; the alignment is the heap's own) */
static __attribute__((unused)) uint8_t *clv_halloc(uint64_t size, uint32_t align) {
  (void)align;
  uint8_t *p = clv_w_alloc(size);
  __builtin_memset(p, 0, size);
  return p;
}
