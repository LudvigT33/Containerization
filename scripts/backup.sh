#!/usr/bin/env bash
set -Eeuo pipefail

if [[ $# != 4 ]]; then
  echo "Usage: $0 CONTAINER DATABASE DB_USER OUTPUT.dump" >&2
  exit 64
fi

container=$1
database=$2
db_user=$3
archive=$4
directory=$(dirname -- "$archive")
filename=$(basename -- "$archive")
checksum="$archive.sha256"

if [[ ! "$container" =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*$ ||
      ! "$filename" =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*\.dump$ ]]; then
  echo "Use a container name or ID and a simple .dump filename." >&2
  exit 64
fi
if [[ -e "$archive" || -L "$archive" || -e "$checksum" || -L "$checksum" ]]; then
  echo "Backup or checksum already exists: $archive" >&2
  exit 1
fi

umask 077
temp=$(mktemp -d -- "$directory/.backup.XXXXXXXX")
cleanup() {
  rm -f -- "$temp/$filename" "$temp/$filename.sha256"
  rmdir -- "$temp"
}
trap cleanup EXIT

docker exec "$container" pg_dump --no-password --format=custom \
  --username="$db_user" --dbname="$database" > "$temp/$filename"
test -s "$temp/$filename"
docker exec -i "$container" pg_restore --list < "$temp/$filename"
(cd -- "$temp" && sha256sum -- "$filename" > "$filename.sha256")

# Publish without replacing a path created by another backup process.
ln -T -- "$temp/$filename" "$archive"
if ! ln -T -- "$temp/$filename.sha256" "$checksum"; then
  if [[ "$archive" -ef "$temp/$filename" ]]; then
    rm -- "$archive"
  fi
  exit 1
fi
cat -- "$checksum"
printf 'PASS: backup written to %s\n' "$archive"
