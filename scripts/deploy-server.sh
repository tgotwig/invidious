#!/usr/bin/env bash
# Builds Invidious and puts it on the home server: build, test, copy, restart.
# If the new version does not start there, the version from before runs again.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
SERVER=${SERVER:-pi}
STACK=${STACK:-docker/end-user/invidious}

task build
task test:e2e
ssh "$SERVER" 'docker tag invidious-fork:local invidious-fork:before 2>/dev/null || true'
docker save invidious-fork:local invidious-fork-beards:local | ssh "$SERVER" docker load
ssh "$SERVER" bash -s -- "$STACK" <<'REMOTE'
cd "$1" || exit 1

start() {
    task up </dev/null || return 1
    echo "Waiting for Invidious ..."
    for _ in $(seq 90); do
        [[ $(docker inspect invidious --format '{{.State.Health.Status}}') == healthy ]] && return
        sleep 1
    done
    return 1
}

commit() { docker inspect invidious --format '{{index .Config.Labels "invidious-fork"}}'; }

if start; then
    echo "✅ invidious runs commit $(commit)"
    docker rmi invidious-fork:before &>/dev/null
    docker image prune --force --filter label=invidious-fork >/dev/null
    exit
fi

echo "❌ The new version does not work:" >&2
docker logs --tail 20 invidious >&2
if docker tag invidious-fork:before invidious-fork:local && start; then
    echo "↩️ invidious runs commit $(commit) again" >&2
fi
exit 1
REMOTE

# Remove the versions from before here too
docker image prune --force --filter label=invidious-fork >/dev/null
