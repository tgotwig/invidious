#!/usr/bin/env bash
# Builds Invidious and puts it on the home server: build, copy, restart.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
SERVER=${SERVER:-pi}
STACK=${STACK:-docker/end-user/invidious}

task build
docker save invidious-fork:local | ssh "$SERVER" docker load
ssh "$SERVER" "cd $STACK && task up"

echo "Waiting for Invidious ..."
ssh "$SERVER" bash -s <<'REMOTE'
for _ in $(seq 90); do
    read -r health commit < <(docker inspect invidious --format '{{.State.Health.Status}} {{index .Config.Labels "invidious-fork"}}')
    if [[ "$health" == healthy ]]; then
        echo "✅ invidious runs commit $commit"
        # Remove the versions from before.
        docker image prune --force --filter label=invidious-fork >/dev/null
        exit
    fi
    sleep 1
done
echo "❌ invidious is $health, see: docker logs invidious" >&2
exit 1
REMOTE
