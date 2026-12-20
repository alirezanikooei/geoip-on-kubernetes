-- Disposable development database only. CNPG will provision the production roles.
\getenv runtime_password RUNTIME_PASSWORD
CREATE ROLE geoip_runtime LOGIN PASSWORD :'runtime_password';
\getenv owner_password POSTGRES_PASSWORD
CREATE ROLE geoip LOGIN PASSWORD :'owner_password';
ALTER DATABASE geoip OWNER TO geoip;
-- Match the cluster so the default PUBLIC grant cannot mask missing bootstrap SQL.
REVOKE CONNECT ON DATABASE geoip FROM PUBLIC;
