-- Database access is a prerequisite for the login, independent of schema versions.
BEGIN;
SET LOCAL ROLE geoip;
SELECT NOT has_database_privilege('geoip_runtime', current_database(), 'CONNECT') AS needs_connect \gset
\if :needs_connect
    GRANT CONNECT ON DATABASE geoip TO geoip_runtime;
\endif
COMMIT;
