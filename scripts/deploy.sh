#!/usr/bin/env bash
set -Eeuo pipefail
. "$(dirname -- "${BASH_SOURCE[0]}")/release-operation.sh"
if [[ "$#" == 2 && "$1" == --initialize ]]; then
  image="$2"
  immutable "$image" || fail "expected a lowercase GHCR image digest"
  lock_state
  [[ ! -e "$state/current-image" && ! -e "$state/previous-image" ]] || fail "state already exists"
  [[ "$(active_image)" == "$image" ]] || fail "initial release must already be active"
  sha=$(revision "$image") || fail "initial release has no full OCI revision"
  python3 scripts/verify_release_artifact.py --baseline "$image"
  verify_release "$image" "$sha" || fail "initial release checks failed"
  save_state current-image "$image"
  printf 'PASS: release state initialized with %s\n' "$image"
else
  [[ "$#" == 1 ]] || fail "usage: deploy.sh [--initialize] ghcr.io/owner/repository@sha256:..."
  immutable "$1" || fail "expected a lowercase GHCR image digest"
  lock_state
  [[ -s "$state/current-image" ]] || fail "initialize release state first"
  current=$(cat "$state/current-image")
  immutable "$current" || fail "invalid current image state"
  transition deploy "$current" "$1"
fi
