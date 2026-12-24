package migrations

import (
	"context"
	"errors"
	"os"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/stdlib"
)

// TestDisposableRoleRehearsal creates cluster-wide roles and schema objects.
// Run ONLY on a fresh, disposable CI service; never on staging or production.
// SET ROLE exercises effective PostgreSQL permissions, not login/secret wiring.
func TestDisposableRoleRehearsal(t *testing.T) {
	if os.Getenv("SHOPSTOPS_ROLE_REHEARSAL_CI") != "1" || os.Getenv("GITHUB_ACTIONS") != "true" || os.Getenv("CI") != "true" {
		t.Skip("requires explicitly opted-in disposable GitHub Actions service")
	}
	dsn := os.Getenv("SHOPSTOPS_MIGRATION_TEST_DSN")
	o := testOptions()
	o.AllowLocalTest = true
	o.ExpectedDatabase = "shopstops_ci"
	o.Timeout = 3 * time.Minute
	c, err := connectionConfig(dsn, o)
	if err != nil {
		t.Fatal("integration DSN refused by disposable guard")
	}
	c.RuntimeParams["default_transaction_read_only"] = "off"
	db := stdlib.OpenDB(*c)
	defer db.Close()
	db.SetMaxOpenConns(1)
	db.SetMaxIdleConns(0)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Minute)
	defer cancel()
	conn, err := db.Conn(ctx)
	if err != nil {
		t.Fatal("cannot connect to disposable service")
	}
	defer conn.Close()

	var database, sessionUser, currentUser string
	var admin, extension, unused bool
	if err := conn.QueryRowContext(ctx, `SELECT current_database(), session_user, current_user,
		(SELECT rolsuper FROM pg_catalog.pg_roles WHERE rolname = current_user),
		EXISTS (SELECT 1 FROM pg_catalog.pg_extension WHERE extname = 'postgis'),
		NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname IN ('shopstops_ci_migration_role', 'shopstops_ci_api_role'))`).
		Scan(&database, &sessionUser, &currentUser, &admin, &extension, &unused); err != nil || database != "shopstops_ci" || sessionUser != "shopstops_ci" || currentUser != "shopstops_ci" || !admin || !extension || !unused {
		t.Fatal("disposable service identity, PostGIS or role preconditions failed")
	}
	p := &postgres{conn}
	s, err := p.Snapshot(ctx)
	if err != nil || s.exists {
		t.Fatal("rehearsal requires a fresh public schema with no ledger")
	}
	files, err := loadManifest(o.Directory)
	if err != nil || len(files) != 11 {
		t.Fatal("reviewed migration manifest unavailable")
	}
	// These fixed NOLOGIN roles are scoped to this disposable service only.
	_, err = conn.ExecContext(ctx, `CREATE ROLE shopstops_ci_migration_role NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
		CREATE ROLE shopstops_ci_api_role NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
		REVOKE CREATE ON SCHEMA public FROM PUBLIC;
		GRANT USAGE, CREATE ON SCHEMA public TO shopstops_ci_migration_role;
		GRANT USAGE ON SCHEMA public TO shopstops_ci_api_role;
		SET ROLE shopstops_ci_migration_role`)
	if err != nil {
		t.Fatal("disposable role setup failed")
	}
	assertRole := func(want string) {
		t.Helper()
		var got string
		if conn.QueryRowContext(ctx, `SELECT current_user`).Scan(&got) != nil || got != want {
			t.Fatal("effective role mismatch")
		}
	}
	assertRole("shopstops_ci_migration_role")
	r, err := execute(ctx, p, files, o)
	if err != nil || len(r.Pending) != 11 {
		t.Fatal("separate migration role fresh plan failed")
	}
	apply := o
	apply.Mode = "apply"
	apply.BackupReference = "ci-not-a-production-backup"
	apply.RestoreTestReference = "ci-not-a-production-restore"
	r, err = execute(ctx, p, files, apply)
	if err != nil || r.Applied != 11 {
		t.Fatal("separate migration role apply failed")
	}
	r, err = execute(ctx, p, files, o)
	if err != nil || len(r.Pending) != 0 {
		t.Fatal("separate migration role no-op plan failed")
	}
	var owner string
	if conn.QueryRowContext(ctx, `SELECT pg_catalog.pg_get_userbyid(relowner) FROM pg_catalog.pg_class WHERE oid = 'public.shopstops_schema_migrations'::regclass`).Scan(&owner) != nil || owner != "shopstops_ci_migration_role" {
		t.Fatal("migration role does not own its ledger")
	}
	_, err = conn.ExecContext(ctx, `GRANT SELECT, INSERT ON public.finance_costs TO shopstops_ci_api_role;
		GRANT EXECUTE ON FUNCTION public.record_finance_cost(uuid,text,text,text,bigint) TO shopstops_ci_api_role;
		RESET ROLE;
		SET ROLE shopstops_ci_api_role`)
	if err != nil {
		t.Fatal("disposable API role setup failed")
	}
	assertRole("shopstops_ci_api_role")
	var count int
	if conn.QueryRowContext(ctx, `SELECT count(*) FROM public.record_finance_cost('00000000-0000-4000-8000-000000000001'::uuid,'ci-actor','2026-01','other',100)`).Scan(&count) != nil || count != 1 {
		t.Fatal("API role finance fixture failed")
	}
	for _, query := range []string{
		`SELECT * FROM public.shopstops_schema_migrations`,
		`INSERT INTO public.shopstops_schema_migrations VALUES (999, 'probe', 'probe', now(), 'probe', 'probe')`,
		`DROP TABLE public.finance_costs`,
		`CREATE TABLE public.shopstops_ci_unauthorized_probe (id integer)`,
	} {
		_, err := conn.ExecContext(ctx, query)
		var pgErr *pgconn.PgError
		if !errors.As(err, &pgErr) || pgErr.Code != "42501" {
			t.Fatal("expected insufficient-privilege denial for API role")
		}
	}
}
