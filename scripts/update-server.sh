#!/usr/bin/env bash
# Puts our commits on top of the newest release of Invidious and deploys it, without anyone watching.
# It works in a fresh copy of the fork, so unfinished work in this folder is never used or changed.
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
export PATH="$HOME/.orbstack/bin:$PATH" # docker
mkdir -p "${TMPDIR:-/tmp}/invidious"
COPY=$(mktemp -d "${TMPDIR:-/tmp}/invidious/update.XXXX")

run() {
    echo "▶️ $*"
    "$@" || { echo "❌ Failed: $*" >&2; exit 1; }
}

cleanup() {
    rm -rf "$COPY"
    # Stop OrbStack again, if nobody else started something there
    if [[ -n ${orbstack:-} && -z $(docker ps --quiet) ]]; then orbctl stop; fi
}
trap cleanup EXIT

run git clone --quiet --origin tgotwig "$(git -C "$REPO" remote get-url tgotwig)" "$COPY"
cd "$COPY"
git remote add origin "$(git -C "$REPO" remote get-url origin)"
run git fetch --quiet --tags origin
before=$(git rev-parse HEAD)
run task update
release=$(git describe --tags --abbrev=0)
if [[ $(git rev-parse HEAD) == "$before" ]]; then
    echo "✅ Nothing to do, $release is the newest release"
    exit
fi

echo "🆕 $release"
caffeinate -is -w $$ & # keeps the Mac awake
if [[ $(orbctl status) != Running ]]; then
    run orbctl start
    orbstack=started
fi
run task test
run task deploy
run git push --quiet --force-with-lease=master:"$before" tgotwig master

# This folder follows, if nobody works there
if [[ $(git -C "$REPO" branch --show-current) == master && $(git -C "$REPO" rev-parse HEAD) == "$before" ]] &&
    git -C "$REPO" diff --quiet HEAD; then
    git -C "$REPO" fetch --quiet --tags origin
    git -C "$REPO" fetch --quiet tgotwig
    git -C "$REPO" reset --quiet --keep tgotwig/master
else
    echo "⚠️ There is unfinished work in $REPO, run this there: git pull --rebase tgotwig master"
fi
echo "✅ $release is installed"
