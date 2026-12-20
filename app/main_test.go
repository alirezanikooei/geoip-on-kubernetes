package main

import (
	"io"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"strings"
	"testing"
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

func TestDatabaseConfig(t *testing.T) {
	for _, name := range []string{"PGHOST", "PGUSER", "PGDATABASE", "PGPASSWORD", "PGSSLROOTCERT", "PGSSLMODE", "DATABASE_URL"} {
		t.Setenv(name, "")
	}
	if _, err := databaseConfig(); err == nil {
		t.Fatal("missing database settings accepted")
	}
	t.Setenv("DATABASE_URL", "postgres://demo:password@localhost/geoip?sslmode=disable")
	if _, err := databaseConfig(); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PGPASSWORD", "sensitive")
	if _, err := databaseConfig(); err == nil {
		t.Fatal("mixed settings accepted")
	}
	t.Setenv("DATABASE_URL", "")
	t.Setenv("PGHOST", "db")
	t.Setenv("PGUSER", "geoip_runtime")
	t.Setenv("PGDATABASE", "geoip")
	t.Setenv("PGSSLROOTCERT", "/missing.crt")
	for _, mode := range []string{"disable", "require", "verify-ca", "verify-full"} {
		t.Setenv("PGSSLMODE", mode)
		if _, err := databaseConfig(); err == nil || strings.Contains(err.Error(), "sensitive") {
			t.Fatalf("bad TLS configuration handling for %s", mode)
		}
	}
}
