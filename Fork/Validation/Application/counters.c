// One process samples all peers. Never invoke ps or top inside the measurement loop.
#include <libproc.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/resource.h>
#include <time.h>
#include <unistd.h>

int main(int argc, char **argv) {
    if (argc < 4) return 2;
    mach_timebase_info_data_t scale;
    mach_timebase_info(&scale);
    double seconds = (double)scale.numer / scale.denom / 1e9;
    int steps = atoi(argv[1]);
    uint64_t start = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    puts("step,pid,elapsed,birth,cpu_s,children_s,irq,idle,child_irq,child_idle,rss,footprint,instructions,cycles,nJ");
    uint64_t target = start;
    for (int i = 0; i <= steps; i++) {
        uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
        if (target > now) usleep((useconds_t)((target - now + 999) / 1000));
        for (int j = 2; j < argc; j++) {
            int pid = atoi(argv[j]);
            struct rusage_info_v6 r = {0};
            if (proc_pid_rusage(pid, RUSAGE_INFO_V6, (rusage_info_t *)&r)) {
                if (i == 0) perror(argv[j]);
                if (j < 4) return 1;
                continue;
            }
            double elapsed = (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - start) / 1e9;
            printf("%d,%d,%.9f,%llu,%.9f,%.9f,%llu,%llu,%llu,%llu,%llu,%llu,%llu,%llu,%llu\n",
                i, pid, elapsed, r.ri_proc_start_abstime, seconds * (r.ri_user_time + r.ri_system_time),
                seconds * (r.ri_child_user_time + r.ri_child_system_time), r.ri_interrupt_wkups,
                r.ri_pkg_idle_wkups, r.ri_child_interrupt_wkups, r.ri_child_pkg_idle_wkups,
                r.ri_resident_size, r.ri_phys_footprint, r.ri_instructions, r.ri_cycles, r.ri_energy_nj);
        }
        // Anchor the schedule after every peer has its first reading.
        if (i == 0) target = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
        target += 1000000000;
        fflush(stdout);
    }
}
