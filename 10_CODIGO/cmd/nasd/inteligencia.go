package main

import (
	"bytes"
	"errors"
	"io"
	"log/slog"
	"os"
	"path/filepath"
	"strings"

	"nasd/internal/config"
	"nasd/internal/inteligencia"
)

func abrirInteligencia(estado string, reg *slog.Logger) *inteligencia.Motor {
	dir := os.Getenv("CREDENTIALS_DIRECTORY")
	if dir == "" {
		return nil
	}
	f, err := os.Open(filepath.Join(dir, "inteligencia"))
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		reg.Warn("no se pudo abrir la credencial de inteligencia")
		return nil
	}
	defer f.Close()
	const limite = 4096
	b, err := io.ReadAll(io.LimitReader(f, limite+1))
	if err != nil || len(b) > limite {
		reg.Warn("credencial de inteligencia ilegible")
		return nil
	}
	// El analizador puede mencionar la línea fallida. Los secretos no se registran.
	p, err := config.LeerPares(bytes.NewReader(b))
	if err != nil {
		reg.Warn("formato inválido de la credencial de inteligencia")
		return nil
	}
	for nombre, valor := range p {
		if (nombre != "abuseipdb_key" && nombre != "urlscan_key") || len(valor) > 512 ||
			strings.IndexFunc(valor, func(r rune) bool { return r < '!' || r > '~' }) >= 0 {
			reg.Warn("campo inválido en la credencial de inteligencia")
			return nil
		}
	}
	m, err := inteligencia.Abrir(filepath.Join(estado, "inteligencia.json"), p["abuseipdb_key"], p["urlscan_key"],
		func(err error) { reg.Warn("no se pudo guardar la caché de inteligencia", "error", err) })
	if err != nil {
		reg.Warn("no se pudo leer la caché de inteligencia", "error", err)
		return nil
	}
	reg.Info("inteligencia de orígenes habilitada", "abuseipdb", p["abuseipdb_key"] != "", "urlscan", p["urlscan_key"] != "")
	return m
}
