-- Operator-run bootstrap for the staging migration login.
-- Run only through the approved database operator/restore target.
-- No migration or application SQL is executed by this file.

\set ON_ERROR_STOP on

CREATE EXTENSION IF NOT EXISTS postgis;

SELECT format(
  'CREATE ROLE shopstops_migrate LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD %L',
  :'MIGRATION_PASSWORD'
)
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'shopstops_migrate')
\gexec

SELECT format(
  'ALTER ROLE shopstops_migrate NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD %L',
  :'MIGRATION_PASSWORD'
)
\gexec

GRANT CONNECT ON DATABASE shopstops TO shopstops_migrate;
GRANT USAGE, CREATE ON SCHEMA public TO shopstops_migrate;

ALTER ROLE shopstops_migrate SET search_path = public;

DO $verify$
DECLARE
  role_ok boolean;
BEGIN
  SELECT rolcanlogin
     AND NOT rolsuper
     AND NOT rolcreatedb
     AND NOT rolcreaterole
     AND NOT rolreplication
     AND NOT rolbypassrls
  INTO role_ok
  FROM pg_roles
  WHERE rolname = 'shopstops_migrate';

  IF role_ok IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'shopstops_migrate failed least-privilege verification';
  END IF;
END
$verify$;
