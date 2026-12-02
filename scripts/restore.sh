#!/usr/bin/env bash
set -Eeuo pipefail

if [[ $# != 1 ]]; then
  echo "Usage: $0 BACKUP.dump" >&2
  exit 64
fi

. "$(dirname -- "${BASH_SOURCE[0]}")/course-env.sh"
archive=$1
filename=$(basename -- "$archive")
if [[ ! "$filename" =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*\.dump$ ||
      ! -f "$archive" || ! -s "$archive" || ! -f "$archive.sha256" ]]; then
  echo "A nonempty .dump file and its .sha256 sidecar are required." >&2
  exit 1
fi

hash=$(sha256sum < "$archive")
if [[ "$(cat -- "$archive.sha256")" != "${hash%% *}  $filename" ]]; then
  echo "FAIL: backup checksum mismatch" >&2
  exit 1
fi
printf 'PASS: verified SHA-256 %s for %s\n' "${hash%% *}" "$filename"

# The target has no project mounts or network. Its data disappears on stop.
target=$(docker run --detach --rm --pull=never --label course.lab=TD03-restore \
  --network none --tmpfs /var/lib/postgresql/data:rw,nosuid,nodev,size=128m \
  --env POSTGRES_HOST_AUTH_METHOD=trust "$POSTGRES_IMAGE")
trap 'docker stop "$target" >/dev/null' EXIT

# The entrypoint's temporary setup server accepts Unix sockets only.
for ((attempt = 0; attempt < 30; attempt++)); do
  if docker exec "$target" pg_isready -h 127.0.0.1 -U postgres >/dev/null; then
    break
  fi
  sleep 1
done
docker exec "$target" pg_isready -h 127.0.0.1 -U postgres
docker exec -i "$target" pg_restore --exit-on-error --no-owner --no-privileges \
  --username=postgres --dbname=postgres < "$archive"

trap - EXIT
printf 'PASS: restored into disposable PostgreSQL\n'
printf 'restore_container=%s\n' "$target"
printf 'After verification, stop this target with: docker stop %s\n' "$target"
