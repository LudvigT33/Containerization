#!/usr/bin/env bash
set -Eeuo pipefail
. "$(dirname -- "${BASH_SOURCE[0]}")/course-env.sh"
cd "$APP_ROOT"
compose=(docker compose --env-file release.env -p "$COURSE_COMPOSE_PROJECT")
export DELIVERY_API_IMAGE="${DELIVERY_API_IMAGE:-$(sed -n 's/^DELIVERY_API_IMAGE=//p' release.env)}"
[[ "$DELIVERY_API_IMAGE" =~ ^ghcr\.io/[a-z0-9._/-]+@sha256:[a-f0-9]{64}$ ]]
export BASE_URL=http://127.0.0.1:8080

runtime() {
  test "$(docker inspect -f '{{.Config.Image}}' "$1")" = "$DELIVERY_API_IMAGE"
  for id in "$@"; do
    test "$(docker inspect -f '{{len .HostConfig.PortBindings}}' "$id")" = 0
  done
  test "$("${compose[@]}" port proxy 8080)" = '127.0.0.1:8080'
  test "$(docker network inspect -f '{{.Internal}}' "${COURSE_COMPOSE_PROJECT}_data")" = true
}
markers() {
  curl -fsS --retry 3 --retry-delay 1 --max-time 5 "$BASE_URL/api/items" | python3 -c '
import json, sys
items = {row["id"]: row["name"] for row in json.load(sys.stdin)["items"]}
for item_id, name in [(1, "TD03 SQL test"), (2, "TD03 API test")]:
    if items.get(item_id) != name:
        sys.exit(f"TD03 marker {item_id}: expected {name!r}, observed {items.get(item_id)!r}")
print("PASS: both TD03 markers are present")'
}
api=$("${compose[@]}" ps -q delivery-api)
db=$("${compose[@]}" ps -q postgres)
runtime "$api" "$db"
revision=$(docker image inspect -f '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$DELIVERY_API_IMAGE")
[[ "$revision" =~ ^[a-f0-9]{40}$ ]]
export EXPECTED_GIT_SHA="${EXPECTED_GIT_SHA:-$revision}"
bash scripts/smoke.sh
test "$revision" = "$EXPECTED_GIT_SHA"
markers
name="regression-$(python3 -c 'import uuid; print(uuid.uuid4())')"
response=$(curl -fsS --max-time 5 -H 'Content-Type: application/json' -d "{\"name\":\"$name\"}" "$BASE_URL/api/items")
item=$(python3 -c 'import json, sys; print(json.loads(sys.argv[1])["id"])' "$response")
read_item() {
  curl -fsS --retry 3 --retry-delay 1 --max-time 5 "$BASE_URL/api/items/$item" |
    python3 -c 'import json, sys; row=json.load(sys.stdin); assert row["id"] == int(sys.argv[1]) and row["name"] == sys.argv[2], row' "$item" "$name"
}
read_item
"${compose[@]}" up -d --no-deps --no-build --pull never --force-recreate --wait --wait-timeout 120 delivery-api
replacement=$("${compose[@]}" ps -q delivery-api)
test "$replacement" != "$api"
test "$("${compose[@]}" ps -q postgres)" = "$db"
runtime "$replacement" "$db"
read_item
markers
bash scripts/smoke.sh
printf 'PASS: item %s survived API recreation; image=%s revision=%s\n' "$item" "$DELIVERY_API_IMAGE" "$revision"
