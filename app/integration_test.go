//go:build integration

package main

import (
	"context"
	"io"
	"net/http"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/oschwald/maxminddb-golang/v2"
)

func TestCacheIntegration(t *testing.T) {
	if os.Getenv("GEOIP_TEST_DB") != "disposable" || os.Getenv("PGHOST") != "127.0.0.1" {
		t.Fatal("run make integration with a disposable DB")
	}
	cfg, err := databaseConfig()
	if err != nil {
		t.Fatal(err)
	}
	db, err := pgxpool.NewWithConfig(t.Context(), cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	reader, err := maxminddb.Open("country.mmdb")
	if err != nil {
		t.Fatal(err)
	}
	defer reader.Close()
	calls := 0
	s := service{db: db, mmdb: reader, version: "test", ttl: time.Hour, external: &http.Client{Transport: transport(func(*http.Request) (*http.Response, error) {
		calls++
		if calls == 1 {
			return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(`{"ipAddress":"8.8.8.8","countryCode":"US"}`))}, nil
		}
		return nil, context.DeadlineExceeded
	})}}
	h := s.routes()
	check := func(ip, outcome string) {
		t.Helper()
		r := get(t, h, "/v1/geoip?ip="+ip, 200)
		if r.Header().Get("X-Cache") != outcome || !strings.Contains(r.Body.String(), `"country_code":"US"`) {
			t.Fatalf("%v %s", r.Header(), r.Body)
		}
	}
	check("8.8.8.8", "MISS")
	check("::ffff:8.8.8.8", "HIT")
	if calls != 1 {
		t.Fatal("provider called on hit")
	}
	if _, err = db.Exec(t.Context(), "INSERT INTO geoip_cache VALUES ('1.1.1.1','AU','old',now())"); err != nil {
		t.Fatal(err)
	}
	if _, err = db.Exec(t.Context(), "UPDATE geoip_cache SET expires_at=now() WHERE ip='8.8.8.8'"); err != nil {
		t.Fatal(err)
	}
	check("8.8.8.8", "MISS")
	check("8.8.8.8", "HIT")
	var stale bool
	if err = db.QueryRow(t.Context(), "SELECT EXISTS (SELECT FROM geoip_cache WHERE expires_at <= now())").Scan(&stale); err != nil || stale {
		t.Fatalf("expiry cleanup %v %v", stale, err)
	}
	s.version = "next"
	check("8.8.8.8", "MISS")
	// Anycast IPv6 addresses can resolve to a different country than IPv4.
	ipv6 := "/v1/geoip?ip=2001:4860:4860::8888"
	for _, want := range []string{"MISS", "HIT"} {
		if res := get(t, h, ipv6, 200); res.Header().Get("X-Cache") != want {
			t.Fatal(res.Header())
		}
	}
	db.Close()
	check("8.8.8.8", "BYPASS")
	if calls != 4 {
		t.Fatalf("unexpected external calls: %d", calls)
	}
}

func TestPermissionsAndTLSIntegration(t *testing.T) {
	cfg, err := databaseConfig()
	if err != nil {
		t.Fatal(err)
	}
	db, err := pgxpool.NewWithConfig(t.Context(), cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	var ok bool
	err = db.QueryRow(t.Context(), `SELECT ssl AND current_user='geoip_runtime'
 AND NOT has_schema_privilege('public','CREATE')
 AND NOT has_table_privilege('public.schema_migrations','UPDATE')
 FROM pg_stat_ssl WHERE pid=pg_backend_pid()`).Scan(&ok)
	if err != nil || !ok {
		t.Fatalf("TLS or least privilege failed: %v", err)
	}
	cfg.ConnConfig.TLSConfig.ServerName = "wrong.example.test"
	bad, err := pgxpool.NewWithConfig(t.Context(), cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer bad.Close()
	if err := bad.Ping(t.Context()); err == nil || !strings.Contains(err.Error(), "certificate") {
		t.Fatalf("expected certificate rejection, got %v", err)
	}
}
