# GeoIP API

The API accepts a single IPv4 or IPv6 address and returns a country estimate.
A network's location can differ from its user's location.

## Run locally

Run from this directory with Go 1.27.5+, Docker Compose v2+, Make, OpenSSL,
curl, gzip, sha256sum and a C compiler for the race detector.

```sh
make test
make integration
make image
make smoke
export RUNTIME_PASSWORD=$(openssl rand -hex 16)
export PG_PASSWORD=$(openssl rand -hex 16)
export DBIP_API=false
docker compose up -d --wait
curl -i 'http://127.0.0.1:8080/v1/geoip?ip=8.8.8.8'
curl -i 'http://127.0.0.1:8080/v1/geoip?ip=8.8.8.8'
docker compose exec db psql -U postgres -d geoip -c 'TABLE public.geoip_cache'
curl -fsS http://127.0.0.1:8080/metrics | grep '^geoip_'
docker compose down
```

The default database image is `postgres:17-alpine`. Set `POSTGRES_IMAGE` to a
trusted mirror or a digest-pinned equivalent before running the commands. If Docker
gets a 403 from GCR, use `make image-local` instead of `make image`. This uses
crane via Go to fetch the same pinned runtime through the host network.
Both targets build a static Linux executable and verify the country file before
packaging them. The distroless runtime runs as 65532 with a read-only root in
Compose. The local demo runs migrations as geoip and serves as geoip_runtime on an
isolated Compose network. Stopping the database discards its tmpfs data.

`make test` runs vet and race-enabled unit tests. `make integration` starts
a separate temporary PostgreSQL 17 container, applies the migration twice over verified TLS and runs
the integration tests with a real MMDB file and a simulated provider. It needs no
cluster access. The first data download requires internet. Change the release
URL and uncompressed SHA256 together in the Makefile when refreshing data.

## Runtime contract

Use either a local Compose `DATABASE_URL` or the PostgreSQL settings below.
For Kubernetes mount only the public CA certificate and supply the password
from a Secret in the workload namespace. Restart Pods after rotating an
environment variable. No Kubernetes API access is required by the app.

```yaml
env:
  - {name: PGHOST, value: geoip-db-rw.database.svc.cluster.local}
  - {name: PGDATABASE, value: geoip}
  - {name: PGUSER, value: geoip_runtime}
  - {name: PGSSLMODE, value: verify-full}
  - {name: PGSSLROOTCERT, value: /etc/postgresql/ca.crt}
  - name: PGPASSWORD
    valueFrom:
      secretKeyRef: {name: geoip-runtime, key: password}
```

Provision the geoip_runtime login with CONNECT and no schema creation privileges
before migration. Run the same image once with argument `migrate` as database
owner geoip, using its own credentials. The [first migration](migrations/000001_create_cache.up.sql)
grants the API schema usage and cache table CRUD. The API process never runs DDL.
The migration command applies embedded pending versions with golang-migrate and
returns success when current. Stop rollout on error. Investigate dirty versions
before retrying. Never run the destructive down SQL as an automatic rollback.

- `DBIP_API` defaults to false. Enabling it sends the normalized queried IP to
  [DB-IP Free](https://db-ip.com/api/free) on a cache miss. This plan has
  500 requests per day. A timeout (1.5 s), rejected response or API failure
  falls back to local MMDB. Keep it disabled for private or high-volume use.
- `CACHE_TTL` defaults to 168h. Entries expire on time, dataset build or
  provider mode change. Writes opportunistically delete up to 32 expired rows.
  Expiry alone does not erase idle data. Avoid logging query strings at ingress.
- `X-Cache` reports HIT, MISS or BYPASS. A failed read bypasses the remote
  API and uses MMDB. Failed writes still return the lookup. Cache operations
  have a 300 ms deadline each. Concurrent misses can call the provider twice.
- Invalid input returns 400, private or excluded addresses 422, unmapped IPs
  404 and local lookup failures 503. Successful results include country_code,
  country, ip and attribution. IPv4-mapped IPv6 uses the IPv4 cache key.
- Health and readiness require a started server with the country database
  open. PostgreSQL outages are observable through geoip_errors_total and
  BYPASS responses. Keep /metrics internal. The HTTP histogram exposes
  request counts by status through geoip_http_request_duration_seconds_count.
  Set VERSION at build time for /version.

## Release pipeline

The [workflow](../.github/workflows/geoip.yml) checks app and workflow changes
on PRs and main pushes. Run `make lint`, `make unit`, and `make integration`
independently. The integration script creates disposable credentials and a TLS
certificate. Use `make smoke` after building to exercise the exact image with
Compose on a random loopback port. The smoke test uses offline lookups.

Push a tag such as `geoip-v0.1.0` on a reviewed main commit to run all checks
and publish the tested image to `ghcr.io/alirezanikooei/geoip-api:0.1.0`.
Only the publish job has package write permission. Protect release tags on
GitHub. Verify package visibility and anonymous pulls before cluster deployment.
The promotion job opens a [digest review PR](../docs/geoip.md#release-approval). Flux deploys after merge.

## Attribution

[IP Geolocation by DB-IP](https://db-ip.com/). The image includes the
[DB-IP Country Lite database](https://db-ip.com/db/download/ip-to-country-lite)
under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), decompressed
without changing the records. Include attribution on pages displaying results.
