#!/usr/bin/env bash
# Shared by deploy.sh and rollback.sh. State updates are guarded by one lock
# and a pending journal so an interruption blocks further changes.
. "$(dirname -- "${BASH_SOURCE[0]}")/course-env.sh"
cd "$APP_ROOT"
state="$APP_ROOT/deploy/state"
compose=(docker compose --env-file release.env -p "$COURSE_COMPOSE_PROJECT")
export BASE_URL=http://127.0.0.1:8080
unset EXPECTED_GIT_SHA

fail() { echo "ERROR: $*" >&2; exit 1; }

immutable() {
  [[ "$1" =~ ^ghcr\.io/[a-z0-9]+([._-][a-z0-9]+)*(/[a-z0-9]+([._-]+[a-z0-9]+)*)+@sha256:[a-f0-9]{64}$ ]]
}

lock_state() {
  umask 077
  mkdir -p -- "$state"
  exec 9>"$state/lock"
  flock -n 9 || fail "another release operation is running"
  [[ ! -e "$state/pending-operation" ]] || fail "inspect pending-operation before retrying"
}

save_state() {
  local target="$1" file
  file=$(mktemp "$state/.write.XXXXXX")
  printf '%s\n' "${@:2}" > "$file"
  mv -T -- "$file" "$state/$target"
}

active_image() {
  local id
  id=$("${compose[@]}" ps -q delivery-api) && test -n "$id" &&
    docker inspect -f '{{.Config.Image}}' "$id"
}

revision() {
  local sha
  sha=$(docker image inspect -f '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$1") &&
    [[ "$sha" =~ ^[a-f0-9]{40}$ ]] && printf '%s\n' "$sha"
}

verify_release() {
  local image="$1" sha="$2"
  [[ "$(active_image)" == "$image" ]] &&
    EXPECTED_GIT_SHA="$sha" bash scripts/smoke.sh &&
    EXPECTED_GIT_SHA="$sha" DELIVERY_API_IMAGE="$image" bash scripts/regression.sh &&
    DELIVERY_API_IMAGE="$image" bash scripts/verify_runtime_contract.sh
}

activate() {
  local image="$1" sha="$2"
  DELIVERY_API_IMAGE="$image" "${compose[@]}" up -d --no-deps --no-build --pull never --wait --wait-timeout 120 delivery-api &&
    verify_release "$image" "$sha"
}

transition() {
  local operation="$1" current="$2" next="$3" current_sha next_sha approved_sha
  [[ "$current" != "$next" ]] || fail "current and target digest are the same"
  [[ "$(active_image)" == "$current" ]] || fail "state differs from the active image"
  current_sha=$(revision "$current") || fail "current image has no full OCI revision"
  if [[ "$operation" == deploy ]]; then
    approved_sha=$(python3 scripts/verify_release_artifact.py --candidate "$next" "$current")
  fi
  docker pull "$next"
  next_sha=$(revision "$next") || fail "target image has no full OCI revision"
  if [[ "$operation" == deploy && "$next_sha" != "$approved_sha" ]]; then
    fail "pulled OCI revision differs from the approved CI source"
  fi
  save_state pending-operation "$operation" "from=$current" "to=$next"
  if activate "$next" "$next_sha"; then
    save_state previous-image "$current"
    save_state current-image "$next"
    rm -- "$state/pending-operation"
    printf 'PASS: %s active=%s revision=%s previous=%s\n' "$operation" "$next" "$next_sha" "$current"
    return
  fi
  printf 'Verification failed; attempting recovery to %s\n' "$current" >&2
  if activate "$current" "$current_sha"; then
    rm -- "$state/pending-operation"
    fail "operation failed; verified recovery to $current"
  fi
  fail "recovery failed; pending-operation retained for reconciliation"
}
