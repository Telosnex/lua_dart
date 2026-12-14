// Stress test of luadart_interrupt_handle_trigger from another thread.
//
// Each worker thread runs `while true do end` again and again, and a new
// thread triggers the interrupt handle after a random delay. Twice as many
// workers as CPUs keep every CPU busy: lost interrupts happened only under
// load. An interrupt is lost when the run does not stop within 2 seconds.
//
// Usage: luadart_interrupt_stress [interrupts]; the default is 50000.
// Exits 1 if any interrupt was lost.

// nanosleep, rand_r and sysconf(_SC_NPROCESSORS_ONLN).
#define _DEFAULT_SOURCE
#define _DARWIN_C_SOURCE

#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include "lua_dart.h"

#define LOST_AFTER_NS (2 * 1000 * 1000 * 1000LL)

static int32_t host(int64_t token, lua_State* L, int64_t id, int32_t op) {
  (void)token;
  (void)L;
  (void)id;
  (void)op;
  return 0;
}

static int64_t now_ns(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (int64_t)t.tv_sec * 1000000000LL + t.tv_nsec;
}

static void sleep_ns(int64_t ns) {
  struct timespec t = {(time_t)(ns / 1000000000LL), (long)(ns % 1000000000LL)};
  nanosleep(&t, NULL);
}

static atomic_long remaining;  // interrupts still to run
static atomic_long done;       // interrupts that stopped their run

typedef struct {
  luadart_interrupt_handle* handle;  // a reference for this thread
  int64_t delay_ns;
} trigger_args;

static void* trigger_later(void* p) {
  trigger_args* a = p;
  sleep_ns(a->delay_ns);
  luadart_interrupt_handle_trigger(a->handle);
  luadart_interrupt_handle_release(a->handle);
  free(a);
  return NULL;
}

typedef struct {
  pthread_t thread;
  unsigned seed;
  atomic_llong started_ns;  // start of the current run; 0 between runs
  atomic_int stuck;         // set by main when a run did not stop
} worker;

static void* work(void* p) {
  worker* w = p;
  const char* code = "while true do end";
  while (atomic_fetch_sub(&remaining, 1) > 0) {
    lua_State* L = luadart_new_state(0, host, 0);
    if (L == NULL) abort();
    luadart_interrupt_handle* h = luadart_interrupt_handle_new();
    if (h == NULL) abort();
    luadart_interrupt_handle_retain(h);  // the reference that L holds
    if (luadart_attach_interrupt_handle(L, h) != LUADART_OK) abort();
    if (luadart_load(L, (const uint8_t*)code, strlen(code), "=stress") !=
        LUADART_OK) {
      abort();
    }
    trigger_args* a = malloc(sizeof *a);
    if (a == NULL) abort();
    luadart_interrupt_handle_retain(h);
    a->handle = h;
    a->delay_ns = (int64_t)(rand_r(&w->seed) % 2000) * 1000;  // 0-2 ms
    pthread_t trigger;
    if (pthread_create(&trigger, NULL, trigger_later, a) != 0) abort();
    atomic_store(&w->started_ns, now_ns());
    int32_t status = luadart_pcall(L, 0, 0, 0, 0);
    atomic_store(&w->started_ns, 0);
    pthread_join(trigger, NULL);
    if (status != LUADART_ERRINTERRUPT) {
      fprintf(stderr, "a run ended with status %d\n", status);
      abort();
    }
    luadart_close(L);  // detaches the handle
    luadart_interrupt_handle_release(h);
    atomic_fetch_add(&done, 1);
  }
  return NULL;
}

int main(int argc, char** argv) {
  long interrupts = argc > 1 ? atol(argv[1]) : 50000;
  long cpus = sysconf(_SC_NPROCESSORS_ONLN);
  int n = (int)(cpus > 0 ? cpus * 2 : 8);
  atomic_store(&remaining, interrupts);
  worker* workers = calloc((size_t)n, sizeof *workers);
  if (workers == NULL) abort();
  int64_t start = now_ns();
  for (int i = 0; i < n; i++) {
    workers[i].seed = (unsigned)(start ^ (i * 2654435761u));
    if (pthread_create(&workers[i].thread, NULL, work, &workers[i]) != 0) {
      abort();
    }
  }
  // A stuck worker never returns, so watch instead of joining.
  int lost = 0;
  for (;;) {
    int running = 0;
    for (int i = 0; i < n; i++) {
      if (atomic_load(&workers[i].stuck)) continue;
      int64_t started = atomic_load(&workers[i].started_ns);
      if (started != 0 && now_ns() - started > LOST_AFTER_NS) {
        atomic_store(&workers[i].stuck, 1);
        lost++;
        fprintf(stderr, "worker %d: interrupt lost\n", i);
        continue;
      }
      running++;
    }
    long finished = atomic_load(&done);
    if (finished + lost >= interrupts || running == 0) break;
    sleep_ns(10 * 1000 * 1000);
  }
  printf("%ld interrupts by %d threads in %.1f s: %ld stopped, %d lost\n",
         interrupts, n, (double)(now_ns() - start) / 1e9,
         atomic_load(&done), lost);
  // Stuck workers still run; exit without joining them.
  fflush(stdout);
  _exit(lost == 0 ? 0 : 1);
}
