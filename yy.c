#include <stdint.h>
#include <stdio.h>
#include <time.h>

/* rdtsc_now() and monotonic_ns() as you wrote them */

/* 1. TSC frequency (≈ nominal clock) */
static double tsc_ghz(void) {
    uint64_t t0 = monotonic_ns(), c0 = rdtsc_now();
    while (monotonic_ns() - t0 < 200000000ULL) ;   /* 200 ms */
    uint64_t t1 = monotonic_ns(), c1 = rdtsc_now();
    return (double)(c1 - c0) / (double)(t1 - t0);
}

/* 2. Effective clock: one dependent add per cycle */
static double effective_ghz(uint64_t iters) {
    uint64_t x = 0;
    uint64_t t0 = monotonic_ns();
    for (uint64_t i = 0; i < iters; i++)
        __asm__ volatile("add $1, %0" : "+r"(x));
    uint64_t t1 = monotonic_ns();
    return (double)iters / (double)(t1 - t0);
}

/* 3. Stall detection: biggest gap in a tight rdtsc loop */
static void gaps(double ghz, uint64_t ms) {
    uint64_t end = rdtsc_now() + (uint64_t)(ms * 1e6 * ghz);
    uint64_t prev = rdtsc_now(), worst = 0, stalls = 0;
    for (uint64_t now; (now = rdtsc_now()) < end; prev = now) {
        uint64_t d = now - prev;
        if (d > worst) worst = d;
        if (d > (uint64_t)(ghz * 1e6)) stalls++;   /* > 1 ms */
    }
    printf("worst gap %.2f ms, stalls >1ms: %lu\n",
           worst / (ghz * 1e6), (unsigned long)stalls);
}

int main(void) {
    double g = tsc_ghz();
    printf("TSC: %.3f GHz\n", g);
    for (int r = 0; r < 5; r++)
        printf("effective: %.3f GHz\n", effective_ghz(2000000000ULL));
    gaps(g, 3000);
