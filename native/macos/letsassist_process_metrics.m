#import <Foundation/Foundation.h>
#include <libproc.h>
#include <sys/resource.h>
#include <unistd.h>
#include <stdint.h>
#include <mach/mach_time.h>

// XNU fill_task_rusage copies task_power_info absolute CPU ticks. Convert
// using the host timebase before the shared 100ns percentage calculation.
// https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/kern/bsd_kern.c
int la_process_resources(uint64_t *cpu100ns, uint32_t *processors,
                         uint64_t *resident, uint64_t *footprint) {
    struct rusage_info_v2 info = {0};
    if (!cpu100ns || !processors || !resident || !footprint) return -1;
    if (proc_pid_rusage(getpid(), RUSAGE_INFO_V2, (rusage_info_t *)&info)) return -1;
    NSUInteger count = NSProcessInfo.processInfo.processorCount;
    if (!count || count > UINT32_MAX) return -1;
    mach_timebase_info_data_t timebase = {0};
    if (mach_timebase_info(&timebase) != KERN_SUCCESS || !timebase.denom) return -1;
    __uint128_t ticks = (__uint128_t)info.ri_user_time + info.ri_system_time;
    __uint128_t cpu = ticks * timebase.numer / timebase.denom / 100;
    if (cpu > UINT64_MAX) return -1;
    *cpu100ns = (uint64_t)cpu;
    *processors = (uint32_t)count;
    *resident = info.ri_resident_size;
    // Darwin physical footprint is the platform memory-pressure accounting;
    // it is not Windows private committed bytes.
    *footprint = info.ri_phys_footprint;
    return 0;
}

#ifdef LETSASSIST_PROCESS_METRICS_TEST
#include <assert.h>
#include <time.h>
#include <stdio.h>
static uint64_t clock_ns(clockid_t clock) {
    struct timespec t;
    assert(clock_gettime(clock, &t) == 0);
    return (uint64_t)t.tv_sec * 1000000000ULL + t.tv_nsec;
}
int main(void) {
    @autoreleasepool {
        uint64_t a, b, resident, footprint;
        uint32_t count;
        assert(la_process_resources(&a, &count, &resident, &footprint) == 0);
        uint64_t start = clock_ns(CLOCK_PROCESS_CPUTIME_ID);
        uint64_t until = clock_ns(CLOCK_MONOTONIC) + 200000000;
        while (clock_ns(CLOCK_MONOTONIC) < until) {}
        uint64_t elapsed = clock_ns(CLOCK_PROCESS_CPUTIME_ID) - start;
        assert(la_process_resources(&b, &count, &resident, &footprint) == 0);
        uint64_t delta = (b-a)*100;
        // Separate syscall boundaries and scheduler accounting are not atomic.
        assert(elapsed > 1000000 && delta > elapsed * 8/10 && delta < elapsed * 12/10);
        assert(count && resident && footprint);
        puts("PASS native CPU clock agrees with CLOCK_PROCESS_CPUTIME_ID within 20 percent");
    }
    return 0;
}
#endif
