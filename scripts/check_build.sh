#!/usr/bin/env bash
set -Eeuo pipefail
. "$(dirname -- "${BASH_SOURCE[0]}")/course-env.sh"
cd "$APP_ROOT"
sha="${1:-$(git rev-parse HEAD)}"
[[ "$sha" =~ ^[a-f0-9]{40}$ ]]
tmp=$(mktemp -d)
name="docker-delivery-check-$(basename -- "$tmp" | tr '[:upper:]' '[:lower:]')"
cleanup() {
  docker rm -f "$name" >/dev/null 2>&1 || true
  rm -f -- "$tmp/fixture" "$tmp/fixture.iid"
  rmdir -- "$tmp"
}
trap cleanup EXIT
# Non-secret fixture for starting the API without a database.
printf '%s\n' 'ci-fixture-unused' > "$tmp/fixture"
chmod 644 "$tmp/fixture"
docker build --platform "$COURSE_IMAGE_PLATFORM" --iidfile "$tmp/fixture.iid" \
  --build-arg APP_VERSION=0.3.0 --build-arg "GIT_SHA=$sha" \
  --build-arg "SOURCE_URL=https://github.com/${GITHUB_REPOSITORY:-LudvigT33/Containerization}" .
image=$(cat "$tmp/fixture.iid")
rm -- "$tmp/fixture.iid"
test "$(docker image inspect -f '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$image")" = "$sha"
test "$(docker image inspect -f '{{.Config.User}} {{.Config.StopSignal}}' "$image")" = '10001:10001 SIGTERM'
docker run --detach --name "$name" --label course.lab=TD06 --network none --read-only \
  --cap-drop ALL --security-opt no-new-privileges --memory 256m --cpus 1 --pids-limit 128 \
  --tmpfs /tmp:rw,nosuid,nodev,noexec,size=16m,mode=1777 --health-interval 2s \
  --mount "type=bind,source=$tmp/fixture,target=/run/secrets/fixture,readonly" \
  -e POSTGRES_PASSWORD_FILE=/run/secrets/fixture "$image"
for attempt in {1..30}; do
  health=$(docker inspect -f '{{.State.Health.Status}}' "$name")
  [[ "$health" != healthy ]] || break
  sleep 1
done
if [[ "$health" != healthy ]]; then
  docker logs --tail 40 "$name" >&2
  exit 1
fi
docker exec "$name" python -c '
import json, sys, urllib.error, urllib.request
base = "http://127.0.0.1:8000"
assert json.load(urllib.request.urlopen(base + "/healthz", timeout=3))["status"] == "ok"
assert json.load(urllib.request.urlopen(base + "/version", timeout=3))["git_sha"] == sys.argv[1]
try:
    urllib.request.urlopen(base + "/readyz", timeout=3)
except urllib.error.HTTPError as response:
    assert response.code == 503
    assert json.load(response)["status"] == "not_ready"
else:
    sys.exit("readiness succeeded without a database")
' "$sha"
docker stop --timeout 30 "$name"
test "$(docker inspect -f '{{.State.ExitCode}}' "$name")" = 0
printf 'PASS: local image %s verified OCI revision %s, liveness, dependency readiness and SIGTERM\n' "$image" "$sha"
