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
	var claves inteligencia.Claves
	campos := map[string]*string{
		"abuseipdb_key": &claves.AbuseIPDB, "urlscan_key": &claves.URLscan,
		"shodan_key": &claves.Shodan, "ip2location_key": &claves.IP2Location,
	}
	for nombre, valor := range p {
		campo := campos[nombre]
		if campo == nil || len(valor) > 512 ||
			strings.IndexFunc(valor, func(r rune) bool { return r < '!' || r > '~' }) >= 0 {
			reg.Warn("campo inválido en la credencial de inteligencia")
			return nil
		}
		*campo = valor
	}
	m, err := inteligencia.Abrir(filepath.Join(estado, "inteligencia.json"), claves,
		func(err error) { reg.Warn("no se pudo guardar la caché de inteligencia", "error", err) })
	if err != nil {
		reg.Warn("no se pudo leer la caché de inteligencia", "error", err)
		return nil
	}
	reg.Info("inteligencia de orígenes habilitada", "abuseipdb", claves.AbuseIPDB != "", "urlscan", claves.URLscan != "",
		"ripestat", true, "shodan", claves.Shodan != "", "ip2location", claves.IP2Location != "")
	return m
}
