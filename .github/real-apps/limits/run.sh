#!/usr/bin/env bash
# Disposable GitHub-hosted runner only. Keep the collector outside the slice
# so an OOM kill can't erase the observation or prevent the next trial.
set -euo pipefail
[[ ${GITHUB_ACTIONS:-} == true && ${RAILS_ENV:-} == test ]]
[[ $RAM_GIB =~ ^(2|4|8)$ && $WORKERS =~ ^(1|2|3|4|8)$ ]]
[[ $(docker info --format '{{.CgroupDriver}}') == systemd ]]
scripts=$(cd "$(dirname "$0")" && pwd)
out="$GITHUB_WORKSPACE/limits"
init=spec/support/initializers/cuprite.rb
mkdir -p "$out"
cp "$init" "$RUNNER_TEMP/Lightpanda"
git show "HEAD:$init" > "$RUNNER_TEMP/Chrome"
trap 'cp "$RUNNER_TEMP/Lightpanda" "$init"' EXIT
google-chrome --version > "$out/versions"
bundle list | grep -E ' (cuprite|ferrum|rails|capybara-lightpanda) ' >> "$out/versions"
echo "Lightpanda $LIGHTPANDA_VERSION" >> "$out/versions"
docker exec "$SOURCE_PG" pg_dump -U postgres -Fc "$DATABASE_NAME_TEST" > "$RUNNER_TEMP/template.dump"
export PGPORT=55432
export DB_PORT=$PGPORT
export PGHOST=127.0.0.1
export DB_HOST=$PGHOST

for trial in 1 2 3; do
  drivers=(Lightpanda Chrome)
  if (( (trial + RAM_GIB / 2 + WORKERS) % 2 )); then drivers=(Chrome Lightpanda); fi
  for driver in "${drivers[@]}"; do
    cp "$RUNNER_TEMP/$driver" "$init"
    unit="forem${driver,,}${trial}"
    slice="$unit.slice"
    export GROUP="/sys/fs/cgroup/$slice"
    sudo systemd-run --quiet --unit="$unit" --slice="$slice" sleep 1200
    sudo systemctl set-property --runtime "$slice" AllowedCPUs=0,1 \
      MemoryAccounting=yes MemoryMax="${RAM_GIB}G" MemorySwapMax=0
    sudo mkdir "$GROUP/workers"
    [[ $(cat "$GROUP/cpuset.cpus.effective") == 0-1 ]]
    [[ $(cat "$GROUP/memory.max") == "$((RAM_GIB * 1024**3))" ]]
    [[ $(cat "$GROUP/memory.swap.max") == 0 ]]

    # Fresh services per trial. Restore the same schema outside the timer.
    pg=$(docker run -d --cgroup-parent="$slice" -p 127.0.0.1:55432:5432 \
      -e POSTGRES_PASSWORD=postgres pgvector/pgvector:pg16)
    redis=$(docker run -d --cgroup-parent="$slice" -p 127.0.0.1:56379:6379 redis:7)
    for id in "$pg" "$redis"; do
      pid=$(docker inspect -f '{{.State.Pid}}' "$id")
      grep -F "/$slice/" "/proc/$pid/cgroup"
    done
    for _ in {1..60}; do pg_isready -q -d postgres && break; sleep 1; done
    createdb bench
    docker exec -i "$pg" pg_restore -U postgres -e -d bench < "$RUNNER_TEMP/template.dump"
    for ((i=0; i<WORKERS; i++)); do createdb -T bench "bench$i"; done

    bundle exec ruby "$scripts/measure.rb" "$driver" "$trial"
    # Stop any browser left behind by a killed worker before the next pair.
    echo 1 | sudo tee "$GROUP/workers/cgroup.kill" >/dev/null
    docker rm -fv "$pg" "$redis"
    sudo rmdir "$GROUP/workers"
    sudo systemctl stop "$unit.service"
  done
done
