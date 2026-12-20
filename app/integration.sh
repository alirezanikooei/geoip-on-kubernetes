#!/bin/sh
# A fresh PostgreSQL instance on a random loopback port, removed on exit.
set -eu
password=$(openssl rand -hex 16)
db=$(docker run --rm -d -e POSTGRES_PASSWORD="$password" -p 127.0.0.1::5432 \
    "${POSTGRES_IMAGE:-docker.arvancloud.ir/library/postgres:17-alpine}")
trap 'docker rm -f "$db" >/dev/null' EXIT
port=$(docker port "$db" 5432/tcp | cut -d: -f2)
for i in $(seq 1 60); do
    if docker exec "$db" pg_isready -h 127.0.0.1 -U postgres >/dev/null; then break; fi
    sleep 1
done
docker exec -i "$db" psql -U postgres -v ON_ERROR_STOP=1 < migrations/001_cache.sql
TEST_DATABASE_URL="postgres://postgres:$password@127.0.0.1:$port/postgres?sslmode=disable" \
    go test -race -v -count=1 ./...
