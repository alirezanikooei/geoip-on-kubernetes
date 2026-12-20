package main

import (
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/oschwald/maxminddb-golang/v2"
)

func get(t *testing.T, h http.Handler, path string, status int) *httptest.ResponseRecorder {
	t.Helper()
	r := httptest.NewRecorder()
	h.ServeHTTP(r, httptest.NewRequest("GET", path, nil))
	if r.Code != status {
		t.Fatalf("%s: got %d %s", path, r.Code, r.Body)
	}
	return r
}

func TestHTTP(t *testing.T) {
	h := new(service).routes()
	for _, q := range []string{"", "ip=bad", "ip=::1%25zone", "ip=8.8.8.8&ip=1.1.1.1"} {
		get(t, h, "/v1/geoip?"+q, 400)
	}
	for _, ip := range []string{"10.0.0.1", "127.0.0.1", "::1", "fc00::1", "::ffff:192.168.1.1", "100.64.0.1", "2001:db8::1", "224.0.0.1", "192.0.2.1"} {
		get(t, h, "/v1/geoip?ip="+ip, 422)
	}
	for _, path := range []string{"/readyz", "/healthz"} {
		get(t, h, path, 200)
	}
	if !strings.Contains(get(t, h, "/metrics", 200).Body.String(), "geoip_http_request_duration_seconds_count") {
		t.Fatal("missing HTTP metric")
	}
}

type transport func(*http.Request) (*http.Response, error)

func (f transport) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func TestProviderValidation(t *testing.T) {
	for body, want := range map[string]string{
		`{"ipAddress":"8.8.8.8","countryCode":"US"}`: "US",
		`{"ipAddress":"1.1.1.1","countryCode":"US"}`: "",
		`{"ipAddress":"8.8.8.8","countryCode":"ZZ"}`: "",
		`{"error":"quota"}`:                          "",
		"broken":                                     "",
	} {
		s := service{external: &http.Client{Transport: transport(func(r *http.Request) (*http.Response, error) {
			if r.URL.String() != "https://api.db-ip.com/v2/free/8.8.8.8" {
				t.Fatal(r.URL)
			}
			return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(body))}, nil
		})}}
		if got := s.online(t.Context(), netip.MustParseAddr("8.8.8.8")); got != want {
			t.Fatalf("%s: got %q", body, got)
		}
	}
}

func TestCacheIntegration(t *testing.T) {
	url := os.Getenv("TEST_DATABASE_URL")
	if url == "" {
		t.Skip("use make integration")
	}
	db, err := pgxpool.New(t.Context(), url)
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
