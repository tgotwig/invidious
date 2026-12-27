#!/usr/bin/env bash
# E2E test of the built image: a new user watches a video and gets a recommendation.
# Everything is local, so a problem of YouTube can't break the test.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
export COMPOSE_FILE=scripts/local.compose.yaml COMPOSE_PROJECT_NAME=invidious-e2e PORT=0
COOKIES=$(mktemp)

cleanup() {
    (($? == 0)) || docker compose logs --tail 20 invidious >&2
    docker compose down --volumes --timeout 2 &>/dev/null
    rm -f "$COOKIES"
}
trap cleanup EXIT

docker compose up --detach --wait --quiet-pull invidious
url="http://$(docker compose port invidious 3000)"
get() { curl --silent --show-error --fail --max-time 20 --cookie "$COOKIES" --cookie-jar "$COOKIES" "$@"; }

# This also creates the user
get "$url/login?type=invidious" --data 'action=signin&email=test&password=only-for-this-test'

docker compose exec -T invidious-db psql --quiet --username kemal --set ON_ERROR_STOP=1 invidious <<'SQL'
UPDATE users SET watched = '{aaaaaaaaaaa}';
INSERT INTO related_videos (id, title, ucid, related, updated)
VALUES ('aaaaaaaaaaa', 'Chess for beginners', 'UCaaaaaaaaaaaaaaaaaaaaaa', '[{
  "id": "bbbbbbbbbbb", "title": "The best chess openings", "author": "Chess Club", "ucid": "UCbbbbbbbbbbbbbbbbbbbbbb",
  "length_seconds": 600, "views": 100000, "published": 0, "verified": false
}]', now());
SQL

page=$(get "$url/feed/recommended")
for text in 'The best chess openings' 'Because you watched “Chess for beginners”'; do
    if [[ "$page" != *"$text"* ]]; then
        echo "❌ /feed/recommended does not show: $text" >&2
        exit 1
    fi
done
echo "✅ E2E: a new user gets a recommendation"
