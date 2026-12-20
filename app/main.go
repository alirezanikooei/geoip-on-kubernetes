package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"net/netip"
	"os"
	"os/signal"
	"strconv"
	"syscall"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/oschwald/maxminddb-golang/v2"
	"github.com/prometheus/client_golang/prometheus"
	"github.com/prometheus/client_golang/prometheus/promauto"
	"github.com/prometheus/client_golang/prometheus/promhttp"
	"golang.org/x/text/language"
	"golang.org/x/text/language/display"
)

var (
	failures = promauto.NewCounterVec(prometheus.CounterOpts{Name: "geoip_errors_total", Help: "Dependency failures including recovered errors."}, []string{"operation"})
	sources  = promauto.NewCounterVec(prometheus.CounterOpts{Name: "geoip_lookups_total", Help: "Successful uncached lookups."}, []string{"source"})
	cache    = promauto.NewCounterVec(prometheus.CounterOpts{Name: "geoip_cache_requests_total", Help: "Cache outcomes."}, []string{"result"})
	latency  = promauto.NewHistogramVec(prometheus.HistogramOpts{Name: "geoip_http_request_duration_seconds", Help: "Lookup latency including cache and provider.", Buckets: []float64{.001, .005, .01, .05, .1, .3, .5, 1, 2, 3}}, []string{"code"})
)

var reserved = func() []netip.Prefix {
	var blocks []netip.Prefix
	for _, cidr := range []string{
		"0.0.0.0/8", "100.64.0.0/10", "192.0.0.0/24", "192.0.2.0/24", "192.88.99.0/24",
		"198.18.0.0/15", "198.51.100.0/24", "203.0.113.0/24", "240.0.0.0/4",
		"2001:db8::/32", "2001:2::/48", "3fff::/20",
	} {
		blocks = append(blocks, netip.MustParsePrefix(cidr))
	}
	return blocks
}()
var version = "dev"
var globalIPv6 = netip.MustParsePrefix("2000::/3")

func public(ip netip.Addr) bool {
	if !ip.IsGlobalUnicast() || ip.IsPrivate() || ip.Zone() != "" {
		return false
	}
	for _, prefix := range reserved {
		if prefix.Contains(ip) {
			return false
		}
	}
	return ip.Is4() || globalIPv6.Contains(ip)
}

func (s *service) handle(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	fail := func(status int, msg string) {
		w.WriteHeader(status)
		json.NewEncoder(w).Encode(map[string]string{"error": msg})
	}
	q := r.URL.Query()
	ip, err := netip.ParseAddr(q.Get("ip"))
	if err != nil || len(q["ip"]) != 1 || ip.Zone() != "" {
		fail(400, "provide one valid IP address")
		return
	}
	ip = ip.Unmap()
	if !public(ip) {
		fail(422, "public IP required")
		return
	}
	code, result, err := s.lookup(r.Context(), ip)
	cache.WithLabelValues(result).Inc()
	w.Header().Set("X-Cache", result)
	if err != nil {
		failures.WithLabelValues("mmdb").Inc()
		fail(503, "lookup unavailable")
		return
	}
	if code == "" {
		fail(404, "country unknown")
		return
	}
	region, _ := language.ParseRegion(code)
	json.NewEncoder(w).Encode(map[string]string{
		"ip": ip.String(), "country_code": code, "country": display.English.Regions().Name(region),
		"attribution": "IP Geolocation by DB-IP https://db-ip.com/",
	})
}

func (s *service) routes() http.Handler {
	mux := http.NewServeMux()
	mux.Handle("GET /v1/geoip", promhttp.InstrumentHandlerDuration(latency, http.HandlerFunc(s.handle)))
	mux.HandleFunc("GET /version", func(w http.ResponseWriter, _ *http.Request) { fmt.Fprintln(w, version) })
	mux.Handle("GET /metrics", promhttp.Handler())
	// PostgreSQL is optional for serving while the local country file is open.
	for _, path := range []string{"/healthz", "/readyz"} {
		mux.HandleFunc("GET "+path, func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(200) })
	}
	return mux
}

func run() error {
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, os.Interrupt)
	defer stop()
	cfg, err := databaseConfig()
	if err != nil {
		return err
	}
	if len(os.Args) > 1 {
		if len(os.Args) != 2 || os.Args[1] != "migrate" {
			return errors.New("usage: geoip [migrate]")
		}
		return migrateUp(cfg)
	}
	cfg.MaxConns = 8
	db, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		return errors.New("pool initialization failed")
	}
	defer db.Close()
	mmdb, err := maxminddb.Open("country.mmdb")
	if err != nil {
		return err
	}
	defer mmdb.Close()
	promauto.NewGauge(prometheus.GaugeOpts{Name: "geoip_database_build_timestamp_seconds", Help: "DB-IP Lite build time."}).Set(float64(mmdb.Metadata.BuildEpoch))
	s := service{db: db, mmdb: mmdb, ttl: 7 * 24 * time.Hour, version: fmt.Sprint(mmdb.Metadata.BuildEpoch)}
	if v := os.Getenv("CACHE_TTL"); v != "" {
		s.ttl, err = time.ParseDuration(v)
		if err != nil || s.ttl <= 0 {
			return errors.New("invalid CACHE_TTL")
		}
	}
	if v := os.Getenv("DBIP_API"); v != "" {
		enabled, err := strconv.ParseBool(v)
		if err != nil {
			return errors.New("invalid DBIP_API")
		}
		if enabled {
			s.external = &http.Client{
				Transport:     &http.Transport{MaxConnsPerHost: 4, IdleConnTimeout: 30 * time.Second},
				Timeout:       1500 * time.Millisecond,
				CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
			}
			s.version += "-api"
		}
	}
	srv := http.Server{Addr: ":8080", Handler: s.routes(), ReadTimeout: 5 * time.Second, WriteTimeout: 5 * time.Second, IdleTimeout: 60 * time.Second, MaxHeaderBytes: 16384}
	done := make(chan error, 1)
	go func() { done <- srv.ListenAndServe() }()
	slog.Info("listening", "address", srv.Addr, "external", s.external != nil)
	select {
	case err := <-done:
		return err
	case <-ctx.Done():
		drain, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		return srv.Shutdown(drain)
	}
}

func main() {
	slog.SetDefault(slog.New(slog.NewJSONHandler(os.Stdout, nil)))
	if err := run(); err != nil {
		slog.Error("server stopped", "error", err)
		os.Exit(1)
	}
}
