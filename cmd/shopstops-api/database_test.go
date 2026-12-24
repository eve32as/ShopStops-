package main

import (
	"bytes"
	"crypto/x509"
	"encoding/pem"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestDatabaseConfigTLSAndFallbacks(t *testing.T) {
	for _, key := range []string{"PGSERVICE", "PGSERVICEFILE", "PGSSLMODE", "PGSSLROOTCERT", "PGSSLCERT", "PGSSLKEY", "PGHOST", "PGDATABASE", "PGUSER", "PGOPTIONS"} {
		t.Setenv(key, "")
	}
	cases := []struct {
		name, dsn, local string
		ok               bool
	}{
		{"verified remote", "postgres://u:secret@db.example/test?sslmode=verify-full", "", true},
		{"verified multihost", "host=db.example,db2.example user=u dbname=test sslmode=verify-full", "", true},
		{"require", "host=db.example user=u sslmode=require", "", false},
		{"verify ca", "host=db.example user=u sslmode=verify-ca", "", false},
		{"prefer", "host=db.example user=u sslmode=prefer", "", false},
		{"allow", "host=db.example user=u sslmode=allow", "", false},
		{"disabled", "host=db.example user=u sslmode=disable", "", false},
		{"local default", "host=127.0.0.1 user=u sslmode=disable", "", false},
		{"local opt in", "host=127.0.0.1 user=u sslmode=disable", "true", true},
		{"local ipv6 opt in", "host=::1 user=u sslmode=disable", "true", true},
		{"local dns denied", "host=localhost user=u sslmode=disable", "true", false},
		{"remote override denied", "host=db.example user=u sslmode=disable", "true", false},
		{"mixed fallback denied", "host=127.0.0.1,db.example user=u sslmode=disable", "true", false},
		{"local fallback denied", "host=db.example,127.0.0.1 user=u sslmode=prefer", "", false},
		{"socket denied", "host=/tmp user=u sslmode=disable", "true", false},
		{"invalid flag", "host=127.0.0.1 user=u sslmode=disable", "TRUE", false},
		{"empty dsn", "", "", false},
		{"invalid dsn", "postgres://u:secret@db.example/test?sslmode=invalid", "", false},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			c, err := databaseConfig(tc.dsn, tc.local)
			if (err == nil) != tc.ok {
				t.Fatalf("unexpected policy result: %v", err)
			}
			if err != nil && strings.Contains(err.Error(), "secret") {
				t.Fatal("database secret leaked in error")
			}
			if tc.ok && tc.local == "" && (c.TLSConfig == nil || c.TLSConfig.InsecureSkipVerify || c.TLSConfig.ServerName == "") {
				t.Fatal("verified TLS missing")
			}
		})
	}
}

func TestDatabaseConfigExplicitRoot(t *testing.T) {
	for _, key := range []string{"PGSERVICE", "PGSERVICEFILE", "PGSSLMODE", "PGSSLROOTCERT", "PGSSLCERT", "PGSSLKEY", "PGHOST", "PGDATABASE", "PGUSER", "PGOPTIONS"} {
		t.Setenv(key, "")
	}
	var root, subject []byte
	for _, name := range []string{"/etc/ssl/certs/ca-certificates.crt", "/etc/ssl/cert.pem"} {
		data, err := os.ReadFile(name)
		if err != nil {
			continue
		}
		for rest := data; len(rest) > 0; {
			block, remaining := pem.Decode(rest)
			if block == nil {
				break
			}
			rest = remaining
			cert, err := x509.ParseCertificate(block.Bytes)
			if err == nil && cert.IsCA {
				root, subject = pem.EncodeToMemory(block), cert.RawSubject
				break
			}
		}
		if len(root) != 0 {
			break
		}
	}
	if len(root) == 0 {
		t.Skip("no system CA fixture available")
	}
	rootFile := filepath.Join(t.TempDir(), "root.pem")
	if err := os.WriteFile(rootFile, root, 0600); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PGSSLROOTCERT", rootFile)
	const dsn = "postgres://u:secret@db.example/test?sslmode=verify-full"
	c, err := databaseConfig(dsn, "")
	if err != nil || c.TLSConfig == nil || c.TLSConfig.RootCAs == nil || c.TLSConfig.InsecureSkipVerify || c.TLSConfig.ServerName != "db.example" {
		t.Fatal("explicit root or hostname verification missing")
	}
	subjects := c.TLSConfig.RootCAs.Subjects()
	if len(subjects) != 1 || !bytes.Equal(subjects[0], subject) {
		t.Fatal("explicit root was not loaded")
	}
	missing := filepath.Join(t.TempDir(), "missing.pem")
	if _, err := databaseConfig(dsn+"&sslrootcert="+url.QueryEscape(missing), ""); err == nil {
		t.Fatal("DSN sslrootcert did not override PGSSLROOTCERT")
	}
	t.Setenv("PGSSLROOTCERT", missing)
	if _, err := databaseConfig(dsn, ""); err == nil {
		t.Fatal("accepted missing explicit root")
	}
}
