#!/bin/sh
# Exercise the packaged binary and migration without contacting a GeoIP provider.
set -eu
COMPOSE_PROJECT_NAME="geoip-smoke-$$"
PG_PASSWORD=$(openssl rand -hex 16)
RUNTIME_PASSWORD=$(openssl rand -hex 16)
export COMPOSE_PROJECT_NAME PG_PASSWORD RUNTIME_PASSWORD DBIP_API=false API_PORT=0
trap 'docker compose down' EXIT
docker compose up -d --wait --wait-timeout 90
url=http://$(docker compose port api 8080)
curl --retry 5 --retry-connrefused -fsS "$url/readyz"
for expected in MISS HIT; do
    response=$(curl -fsi "$url/v1/geoip?ip=8.8.8.8")
    echo "$response" | grep -i "^X-Cache: $expected"
    echo "$response" | grep -q '"country_code":"US"'
done
curl -fsS "$url/metrics" | grep '^geoip_cache_requests_total'
