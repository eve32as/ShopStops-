package main

import (
	"crypto/tls"
	"errors"
	"strings"

	"github.com/jackc/pgx/v5"
)

// databaseConfig validates the same parsed configuration used to open the pool.
// Parser errors are suppressed because connection strings can contain secrets.
func databaseConfig(dsn, allowLocal string) (*pgx.ConnConfig, error) {
	if dsn == "" {
		return nil, errors.New("DATABASE_URL is required")
	}
	if allowLocal != "" && allowLocal != "false" && allowLocal != "true" {
		return nil, errors.New("local database override must be true or false")
	}
	c, err := pgx.ParseConfig(dsn)
	if err != nil {
		return nil, errors.New("invalid DATABASE_URL (details suppressed)")
	}
	validate := func(host string, cfg *tls.Config) bool {
		// Unix sockets cannot provide the remote TLS guarantees required here.
		if host == "" || strings.HasPrefix(host, "/") {
			return false
		}
		if allowLocal == "true" {
			// Use literal loopback addresses only; DNS names can resolve elsewhere.
			return host == "127.0.0.1" || host == "::1"
		}
		return cfg != nil && !cfg.InsecureSkipVerify && cfg.ServerName != ""
	}
	if !validate(c.Host, c.TLSConfig) {
		return nil, errors.New("database requires verified TLS or explicit literal-loopback local override")
	}
	for _, fallback := range c.Fallbacks {
		if !validate(fallback.Host, fallback.TLSConfig) {
			return nil, errors.New("database fallback violates TLS or local-only policy")
		}
	}
	return c, nil
}
