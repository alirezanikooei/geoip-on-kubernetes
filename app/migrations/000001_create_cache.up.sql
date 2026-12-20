CREATE TABLE IF NOT EXISTS public.geoip_cache (
    ip inet PRIMARY KEY CHECK (masklen(ip) = CASE family(ip) WHEN 4 THEN 32 ELSE 128 END),
    country_code text NOT NULL CHECK (country_code ~ '^[A-Z]{2}$'),
    database_version text NOT NULL,
    expires_at timestamptz NOT NULL
);
CREATE INDEX IF NOT EXISTS geoip_cache_expiry ON public.geoip_cache (expires_at);

-- The platform provisions this login before running migrations.
GRANT USAGE ON SCHEMA public TO geoip_runtime;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.geoip_cache TO geoip_runtime;
