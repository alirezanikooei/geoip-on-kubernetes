package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/netip"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/oschwald/maxminddb-golang/v2"
	"golang.org/x/text/language"
)

type service struct {
	db       *pgxpool.Pool
	mmdb     *maxminddb.Reader
	external *http.Client
	version  string
	ttl      time.Duration
}

func (s *service) cached(ctx context.Context, ip netip.Addr) (string, error) {
	ctx, cancel := context.WithTimeout(ctx, 300*time.Millisecond)
	defer cancel()
	var code string
	err := s.db.QueryRow(ctx, `SELECT country_code FROM public.geoip_cache
 WHERE ip=$1 AND database_version=$2 AND expires_at>now()`, ip, s.version).Scan(&code)
	return code, err
}

func (s *service) store(ctx context.Context, ip netip.Addr, code string) error {
	ctx, cancel := context.WithTimeout(ctx, 300*time.Millisecond)
	defer cancel()
	// Reclaim a small batch on writes. Never delete the row being upserted.
	_, err := s.db.Exec(ctx, `WITH expired AS (
   DELETE FROM public.geoip_cache WHERE ip IN (
     SELECT ip FROM public.geoip_cache WHERE expires_at <= now() AND ip <> $1
     ORDER BY expires_at LIMIT 32 FOR UPDATE SKIP LOCKED
   )
 )
 INSERT INTO public.geoip_cache (ip,country_code,database_version,expires_at)
 VALUES ($1,$2,$3,now()+$4 * interval '1 second')
 ON CONFLICT (ip) DO UPDATE SET country_code=excluded.country_code,
 database_version=excluded.database_version,expires_at=excluded.expires_at`, ip, code, s.version, s.ttl.Seconds())
	return err
}

// Only the canonical IP is ever sent to the fixed provider endpoint.
func (s *service) online(ctx context.Context, ip netip.Addr) string {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, "https://api.db-ip.com/v2/free/"+ip.String(), nil)
	if err != nil {
		return ""
	}
	res, err := s.external.Do(req)
	if err != nil {
		return ""
	}
	defer res.Body.Close()
	var data struct {
		IP   netip.Addr `json:"ipAddress"`
		Code string     `json:"countryCode"`
	}
	if res.StatusCode != 200 || json.NewDecoder(io.LimitReader(res.Body, 8192)).Decode(&data) != nil || data.IP.Unmap() != ip || !country(data.Code) {
		return ""
	}
	return data.Code
}

func country(code string) bool {
	r, err := language.ParseRegion(code)
	return err == nil && r.IsCountry() && r.String() == code
}

func (s *service) lookup(ctx context.Context, ip netip.Addr) (code, status string, err error) {
	code, err = s.cached(ctx, ip)
	if err == nil {
		return code, "HIT", nil
	}
	status = "MISS"
	if !errors.Is(err, pgx.ErrNoRows) {
		status = "BYPASS"
		failures.WithLabelValues("read").Inc()
	}
	code = ""
	if s.external != nil && status == "MISS" {
		code = s.online(ctx, ip)
		if code == "" {
			failures.WithLabelValues("provider").Inc()
		}
	}
	if code == "" {
		var row struct {
			Country struct {
				Code string `maxminddb:"iso_code"`
			} `maxminddb:"country"`
		}
		result := s.mmdb.Lookup(ip)
		if err := result.Err(); err != nil {
			return "", status, err
		}
		if !result.Found() {
			return "", status, nil
		}
		if err := result.Decode(&row); err != nil {
			return "", status, fmt.Errorf("decode country: %w", err)
		}
		code = row.Country.Code
		if !country(code) {
			return "", status, nil
		}
		sources.WithLabelValues("mmdb").Inc()
	} else {
		sources.WithLabelValues("api").Inc()
	}
	if status == "MISS" && s.store(ctx, ip, code) != nil {
		failures.WithLabelValues("write").Inc()
		status = "BYPASS"
	}
	return code, status, nil
}
