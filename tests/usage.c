// Test driver only. Sample one PID with a single macOS accounting call.
// ri_user_time and ri_system_time are Mach ticks, not nanoseconds on arm64.
#include <libproc.h>
#include <mach/mach_time.h>
#include <sys/resource.h>

int sample_usage(int pid, uint64_t *cpu_ns, uint64_t *rss_kib) {
    struct rusage_info_v0 r = {0};
    mach_timebase_info_data_t tb;
    if (mach_timebase_info(&tb) != KERN_SUCCESS ||
        proc_pid_rusage(pid, RUSAGE_INFO_V0, (rusage_info_t *)&r))
        return -1;
    *cpu_ns = ((__uint128_t)r.ri_user_time + r.ri_system_time) * tb.numer / tb.denom;
    *rss_kib = r.ri_resident_size / 1024;
    return 0;
}
