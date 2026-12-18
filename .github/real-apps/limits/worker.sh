#!/usr/bin/env bash
# Join the slice before exec so browser descendants inherit the limits.
set -euo pipefail
echo $$ | sudo tee "$GROUP/workers/cgroup.procs" >/dev/null
grep -F "/${GROUP##*/}/workers" /proc/$$/cgroup > "$JOINED"
exec "$@"
