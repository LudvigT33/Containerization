#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

. scripts/course-env.sh
. release.env

docker run -d \
  --name postgres \
  --network td03-private \
  --label course.lab=TD03 \
  --label course.environment=course-lab \
  --memory 512m \
  --cpus 1 \
  --pids-limit 128 \
  -e POSTGRES_DB=delivery \
  -e POSTGRES_USER=delivery \
  -e POSTGRES_PASSWORD_FILE=/run/secrets/postgres_password \
  -v docker-delivery_pgdata:/var/lib/postgresql/data \
  -v td03-secret:/run/secrets:ro \
  -v "$PWD/db/init/001-schema.sql:/docker-entrypoint-initdb.d/001-schema.sql:ro" \
  "$POSTGRES_IMAGE"

for i in {1..30}; do
    if docker exec postgres pg_isready -U delivery -d delivery >/dev/null 2>&1; then
        break
    fi

    if [ "$i" -eq 30 ]; then
        echo "ERROR: PostgreSQL did not become ready"
        exit 1
    fi

    sleep 2
done

docker run -d \
  --name delivery-api \
  --network td03-private \
  --label course.lab=TD03 \
  --label course.environment=course-lab \
  --memory 256m \
  --cpus 1 \
  --pids-limit 128 \
  -e DATABASE_HOST=postgres \
  -e DATABASE_PORT=5432 \
  -e POSTGRES_DB=delivery \
  -e POSTGRES_USER=delivery \
  -e POSTGRES_PASSWORD_FILE=/run/secrets/postgres_password \
  -v td03-secret:/run/secrets:ro \
  "$DELIVERY_API_IMAGE"