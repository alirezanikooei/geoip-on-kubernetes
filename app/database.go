package main

import (
	"embed"
	"errors"
	"fmt"
	"os"
	"time"

	"github.com/golang-migrate/migrate/v4"
	pgm "github.com/golang-migrate/migrate/v4/database/pgx/v5"
	"github.com/golang-migrate/migrate/v4/source/iofs"
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/jackc/pgx/v5/stdlib"
)

// Use pgx's native PG* variables. A password from secretKeyRef needs no URL escaping.
func databaseConfig() (*pgxpool.Config, error) {
	url := os.Getenv("DATABASE_URL")
	if url == "" {
		for _, key := range []string{"PGHOST", "PGDATABASE", "PGUSER", "PGPASSWORD", "PGSSLROOTCERT"} {
			if os.Getenv(key) == "" {
				return nil, fmt.Errorf("%s is required", key)
			}
		}
		if os.Getenv("PGSSLMODE") != "verify-full" {
			return nil, errors.New("PGSSLMODE must be verify-full")
		}
	} else if os.Getenv("PGHOST") != "" || os.Getenv("PGPASSWORD") != "" {
		return nil, errors.New("choose DATABASE_URL or PG* settings")
	}
	cfg, err := pgxpool.ParseConfig(url)
	if err != nil {
		return nil, errors.New("invalid database or TLS settings")
	}
	cfg.ConnConfig.ConnectTimeout = 5 * time.Second
	return cfg, nil
}

//go:embed migrations/*.sql
var migrations embed.FS

func migrateUp(cfg *pgxpool.Config) error {
	src, err := iofs.New(migrations, "migrations")
	if err != nil {
		return err
	}
	db := stdlib.OpenDB(*cfg.ConnConfig)
	defer db.Close()
	driver, err := pgm.WithInstance(db, &pgm.Config{DatabaseName: cfg.ConnConfig.Database, SchemaName: "public", StatementTimeout: 30 * time.Second})
	if err != nil {
		return err
	}
	m, err := migrate.NewWithInstance("iofs", src, "pgx5", driver)
	if err != nil {
		return err
	}
	defer m.Close()
	if err = m.Up(); errors.Is(err, migrate.ErrNoChange) {
		return nil
	}
	return err
}
