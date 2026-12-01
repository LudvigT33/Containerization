#!/usr/bin/env bash
set -Eeuo pipefail
. "$(dirname -- "${BASH_SOURCE[0]}")/release-operation.sh"
[[ "$#" == 0 ]] || fail "usage: rollback.sh"
lock_state
[[ -s "$state/current-image" && -s "$state/previous-image" ]] || fail "current and previous release state required"
current=$(cat "$state/current-image")
previous=$(cat "$state/previous-image")
immutable "$current" && immutable "$previous" || fail "invalid immutable release state"
transition rollback "$current" "$previous"
