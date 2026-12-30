#!/usr/bin/env bash
# E2E test of the built image: a new user watches a video and gets a recommendation,
# on the page and in an app that uses the API.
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
sql() { docker compose exec -T invidious-db psql --quiet --tuples-only --no-align --username kemal --set ON_ERROR_STOP=1 invidious; }
fail() {
    echo "❌ $1" >&2
    exit 1
}

# This also creates the user
get "$url/login?type=invidious" --data 'action=signin&email=test&password=only-for-this-test'

sql <<'SQL'
UPDATE users SET watched = '{aaaaaaaaaaa}';
INSERT INTO related_videos (id, title, ucid, related, updated)
VALUES ('aaaaaaaaaaa', 'Chess for beginners', 'UCaaaaaaaaaaaaaaaaaaaaaa', '[{
  "id": "bbbbbbbbbbb", "title": "The best chess openings", "author": "Chess Club", "ucid": "UCbbbbbbbbbbbbbbbbbbbbbb",
  "length_seconds": 600, "views": 100000, "published": 0, "verified": false
}]', now());
SQL

page=$(get "$url/feed/recommended")
for text in 'The best chess openings' 'Because you watched “Chess for beginners”'; do
    [[ "$page" == *"$text"* ]] || fail "/feed/recommended does not show: $text"
done
echo "✅ E2E: a new user gets a recommendation"

api="$url/api/v1/auth/recommendations"
post() { get "$api/$1" --json "$2"; }
# Only one video can be recommended here
is_recommended() { [[ $(get "$api") == *'"videoId":"bbbbbbbbbbb"'* ]]; }

list=$(get "$api" | sed -n 's/.*"list":"\([^"]*\)".*/\1/p')
is_recommended || fail "The API does not recommend the video"

post shown '{"videoIds": ["bbbbbbbbbbb"]}'
[[ $(sql <<<'SELECT id, shown FROM recommendation_impressions') == 'bbbbbbbbbbb|1' ]] || fail "The API does not count a shown video"

post hidden/bbbbbbbbbbb "{\"title\": \"The best chess openings\", \"authorId\": \"UCbbbbbbbbbbbbbbbbbbbbbb\", \"list\": \"$list\"}"
[[ $(sql <<<'SELECT title, ucid, seed FROM recommendation_feedback') == 'The best chess openings|UCbbbbbbbbbbbbbbbbbbbbbb|aaaaaaaaaaa' ]] ||
    fail "The API does not save why a video was hidden"
! is_recommended || fail "The API still recommends a hidden video"

get "$api/hidden/bbbbbbbbbbb" --request DELETE
is_recommended || fail "The API does not show the video again"
echo "✅ E2E: an app reports a shown video, hides it and shows it again"
