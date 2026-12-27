// Single pass, no arguments, no identifiers in the output.
#include <errno.h>
#include <libproc.h>
#include <stdio.h>
#include <sys/resource.h>
#include <unistd.h>

int main(void) {
    pid_t pids[65536];
    int count = proc_listallpids(pids, sizeof(pids));
    if (count <= 0 || count >= (int)(sizeof(pids) / sizeof(*pids))) {
        fprintf(stderr, "Missing or truncated PID list\n");
        return 1;
    }
    int ok = 0, denied = 0, exited = 0, other = 0;
    for (int i = 0; i < count; i++) {
        struct rusage_info_v6 usage;
        if (proc_pid_rusage(pids[i], RUSAGE_INFO_V6, (rusage_info_t *)&usage) == 0)
            ok++;
        else if (errno == EPERM || errno == EACCES)
            denied++;
        else if (errno == ESRCH)
            exited++;
        else
            other++;
    }
    printf("admin=%s listed=%d readable=%d denied=%d exited=%d other=%d\n",
           geteuid() == 0 ? "yes" : "no", count, ok, denied, exited, other);
    return ok == 0;
}
