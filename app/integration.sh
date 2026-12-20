#!/bin/sh
# Fresh PostgreSQL with an ephemeral server certificate and two non-admin logins.
set -eu
tmp=$(mktemp -d)
trap 'if [ -n "${db:-}" ]; then docker rm -f "$db" >/dev/null; fi; rm -rf "$tmp"' EXIT
unset DATABASE_URL
owner=$(openssl rand -hex 16)
runtime="$(openssl rand -hex 16)@:/?"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=localhost \
    -addext 'subjectAltName=IP:127.0.0.1' -keyout "$tmp/server.key" -out "$tmp/server.crt" 2>"$tmp/openssl.log"
db=$(docker run --rm -d -e POSTGRES_PASSWORD="$owner" -e RUNTIME_PASSWORD="$runtime" \
    -e POSTGRES_DB=geoip -p 127.0.0.1::5432 \
    "${POSTGRES_IMAGE:-docker.arvancloud.ir/library/postgres:17-alpine}")
PGPORT=$(docker port "$db" 5432/tcp | cut -d: -f2)
for i in $(seq 1 60); do
    if docker exec "$db" pg_isready -h 127.0.0.1 -U postgres -d geoip >/dev/null; then break; fi
    sleep 1
done
for file in server.key server.crt; do
    docker exec -i -u postgres "$db" sh -c 'umask 077; cat > "$PGDATA/$1"' sh "$file" < "$tmp/$file"
done
sql() { docker exec -i "$db" psql -U postgres -d geoip -v ON_ERROR_STOP=1; }
sql < local-roles.sql
# First bootstrap grants CONNECT. The second must leave the ACL unchanged.
first=$(sql < runtime-access.sql)
second=$(sql < runtime-access.sql)
echo "$first" | grep -qx GRANT
if echo "$second" | grep -qx GRANT; then exit 1; fi
sql <<'SQL'
ALTER SYSTEM SET ssl = on;
SELECT pg_reload_conf();
SQL
export PGHOST=127.0.0.1 PGPORT PGDATABASE=geoip PGSSLMODE=verify-full PGSSLROOTCERT="$tmp/server.crt"
go build -o "$tmp/geoip" .
PGUSER=geoip PGPASSWORD="$owner" "$tmp/geoip" migrate
PGUSER=geoip PGPASSWORD="$owner" "$tmp/geoip" migrate
GEOIP_TEST_DB=disposable PGUSER=geoip_runtime PGPASSWORD="$runtime" go test -race -v -count=1 -tags=integration -run 'Integration$' ./...
