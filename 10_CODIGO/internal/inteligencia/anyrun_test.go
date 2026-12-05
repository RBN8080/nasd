package inteligencia

import (
	"errors"
	"net/netip"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestANYRUNCoincidenciaExactaVigenciaYRevocacion(t *testing.T) {
	ruta := filepath.Join(t.TempDir(), "anyrun.json")
	c, err := AbrirCatalogoANYRUN(ruta)
	if err != nil {
		t.Fatal(err)
	}
	const informe = "https://app.any.run/tasks/01234567-0123-4321-8765-012345678901/"
	const bundle = `{"type":"bundle","objects":[
	{"type":"indicator","spec_version":"2.1","id":"indicator--01234567-0123-4321-8765-012345678901",
	 "modified":"2026-11-01T00:00:00Z","valid_from":"2026-10-01T00:00:00Z","valid_until":"2026-12-01T00:00:00Z",
	 "pattern_type":"stix","pattern":"[ipv4-addr:value = '8.8.8.8/32']","labels":["etiqueta de prueba"],
	 "external_references":[{"url":"` + informe + `"}]},
	{"type":"indicator","spec_version":"2.1","id":"indicator--01234567-0123-4321-8765-012345678902",
	 "modified":"2026-11-01T00:00:00Z","valid_from":"2026-11-01T00:00:00Z",
	 "pattern_type":"stix","pattern":"[ipv6-addr:value = '2606:4700:4700::1111']"},
	{"type":"indicator","spec_version":"2.1","id":"indicator--01234567-0123-4321-8765-012345678903",
	 "modified":"2026-11-01T00:00:00Z","valid_from":"2026-11-01T00:00:00Z",
	 "pattern_type":"stix","pattern":"[ipv4-addr:value = '8.8.8.0/24']"}]}`
	if n, err := c.Importar(strings.NewReader(bundle), informe); n != 2 || err != nil {
		t.Fatalf("importación: %d %v", n, err)
	}
	activo := time.Date(2026, 11, 15, 0, 0, 0, 0, time.UTC)
	vencido := time.Date(2026, 12, 5, 0, 0, 0, 0, time.UTC)
	vista := func(ip string, instante time.Time) *VistaANYRUN { return c.Ver(netip.MustParseAddr(ip), instante) }
	if v := vista("::ffff:8.8.8.8", activo); len(v.Coincidencias) != 1 || v.Coincidencias[0].Vencida || v.Coincidencias[0].Informe != informe {
		t.Fatalf("coincidencia activa: %+v", v)
	}
	if v := vista("8.8.8.8", vencido); !v.Coincidencias[0].Vencida {
		t.Fatal("la caducidad publicada debe mostrarse")
	}
	if len(vista("8.8.8.9", activo).Coincidencias) != 0 || len(vista("2606:4700:4700::1111", activo).Coincidencias) != 1 ||
		vista("192.168.1.40", activo) != nil {
		t.Fatal("se debe cotejar solo la IP pública exacta")
	}
	if n, err := c.Importar(strings.NewReader(bundle), "https://app.any.run.example/tasks/01234567-0123-4321-8765-012345678901"); n != 0 || !errors.Is(err, ErrLoteANYRUN) {
		t.Fatalf("aceptó una fuente ajena: %d %v", n, err)
	}
	const revocacion = `{"type":"bundle","objects":[{"type":"indicator","spec_version":"2.1",
	 "id":"indicator--01234567-0123-4321-8765-012345678901","modified":"2026-12-01T00:00:00Z","revoked":true}]}`
	if n, err := c.Importar(strings.NewReader(revocacion), ""); n != 1 || err != nil {
		t.Fatalf("revocación: %d %v", n, err)
	}
	c, err = AbrirCatalogoANYRUN(ruta)
	if err != nil {
		t.Fatal(err)
	}
	if n, err := c.Importar(strings.NewReader(bundle), informe); n != 0 || err != nil || len(vista("8.8.8.8", activo).Coincidencias) != 0 {
		t.Fatalf("una exportación anterior restauró un indicador: %d %v", n, err)
	}
}
