#!/bin/bash
# Compare a signed app's aggregate output with one-shot nettop. Never print PID rows.
set -euo pipefail
[[ $EUID != 0 ]] || exit 2
app=${1:?Pass the executable inside the signed Lowverhead app}
baseline() {
    /usr/bin/nettop -n -P -L 1 -J bytes_in,bytes_out | awk -F, '
        NR == 1 { if ($2 != "bytes_in" || $3 != "bytes_out") exit 2; next }
        { rx += $(NF-2); tx += $(NF-1) }
        END { if (NR < 2) exit 2; printf "%d %.0f %.0f\n", NR-1, rx, tx }'
}
before=$(baseline)
report=$("$app" --collector-verify)
after=$(baseline)
echo "$report"
awk -v before="$before" -v after="$after" '
    BEGIN { split(before, a); split(after, b) }
    /^Network processes=/ {
        found++
        for (i = 1; i <= 3; i++) {
            split($(i+1), pair, "=")
            lo = a[i] < b[i] ? a[i] : b[i]
            hi = a[i] > b[i] ? a[i] : b[i]
            v = pair[2] + 0
            outside = v < lo ? v-lo : (v > hi ? v-hi : 0)
            printf "%s before=%.0f service=%.0f after=%.0f outside=%.0f\n", pair[1], a[i], v, b[i], outside
            if (outside != 0) failed = 1
        }
    }
    END { if (found != 1) exit 2; exit failed }
' <<< "$report"
