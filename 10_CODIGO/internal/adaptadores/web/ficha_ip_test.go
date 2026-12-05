package web

import (
	"net/http"
	"net/http/httptest"
	"net/netip"
	"net/url"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"nasd/internal/inteligencia"
	"nasd/internal/seguridad"
)

func TestLosMosaicosAbrenLaMismaFichaDeIP(t *testing.T) {
	s := servidorConAuth(t)
	motor, err := inteligencia.Abrir(filepath.Join(t.TempDir(), "intel.json"), inteligencia.Claves{AbuseIPDB: "prueba", URLscan: "prueba"}, nil)
	if err != nil {
		t.Fatal(err)
	}
	s.inteligencia = motor
	ip := netip.MustParseAddr("8.8.8.8")
	rechazoViejo(s, ip.String(), time.Now().Add(-72*time.Hour), "/antigua", seguridad.RutaInexistente)
	apartar(t, s, ip.String())
	tocarDesde(t, s, ip.String())
	agregarBloqueoDeFicha(t, s, ip, seguridad.AlcanceDireccion, netip.PrefixFrom(ip, 32))

	const filtro = "?horas=24"
	const destino = `/seguridad?horas=24&amp;origen=8.8.8.8`
	pagina := panelSeguridad(t, s, filtro)
	for _, mosaico := range []string{"contencion", "bloqueos", "origenes", "cronologia"} {
		seccion := seccionBuscada(t, pagina, mosaico)
		if !strings.Contains(seccion, `data-abrir-ficha href="`+destino+`">8.8.8.8`) {
			t.Errorf("%s no abre el mismo detalle de la IP", mosaico)
		}
	}
	ficha := pedirFichaIP(t, s, filtro+"&origen="+ip.String())
	for _, esperado := range []string{"AbuseIPDB", "RDAP", "urlscan.io", "Contención aplicada",
		"/antigua", "/seguridad/soltar", "/seguridad/retirar", "Historial conservado"} {
		if !strings.Contains(ficha, esperado) {
			t.Errorf("falta %q en la ficha unificada", esperado)
		}
	}
	conFiltro := pedirFichaIP(t, s, "?motivo=credencial_incorrecta&origen="+ip.String())
	if !strings.Contains(conFiltro, "/antigua") {
		t.Fatal("el filtro de la tabla ocultó la evidencia de la IP")
	}
}

func TestUnaIPRegistradaPorBloqueoPuedeConsultarseSinActividad(t *testing.T) {
	s := servidorConAuth(t)
	m, err := inteligencia.Abrir(filepath.Join(t.TempDir(), "intel.json"), inteligencia.Claves{AbuseIPDB: "prueba"}, nil)
	if err != nil {
		t.Fatal(err)
	}
	s.inteligencia = m
	ip := netip.MustParseAddr("1.1.1.1")
	agregarBloqueoDeFicha(t, s, ip, seguridad.AlcanceDireccion, netip.PrefixFrom(ip, 32))
	rango := netip.MustParsePrefix("8.8.8.0/24")
	agregarBloqueoDeFicha(t, s, rango.Addr(), seguridad.AlcanceRango, rango)

	ficha := pedirFichaIP(t, s, "?origen="+ip.String())
	if !strings.Contains(ficha, "sin actividad conservada") || !strings.Contains(ficha, "Consultar fuentes") {
		t.Fatal("falta una consulta disponible en la ficha del bloqueo exacto")
	}
	cookie, csrf := sesionAbierta(t, s)
	for _, caso := range []struct {
		ip     string
		codigo int
	}{{"8.8.8.123", http.StatusNotFound}, {ip.String(), http.StatusSeeOther}} {
		valores := url.Values{"ip": {caso.ip}, "csrf": {csrf}}
		r := httptest.NewRequest(http.MethodPost, "/seguridad/inteligencia", strings.NewReader(valores.Encode()))
		r.Header.Set("Content-Type", "application/x-www-form-urlencoded")
		r.AddCookie(cookie)
		w := httptest.NewRecorder()
		s.Rutas().ServeHTTP(w, r)
		if w.Code != caso.codigo {
			t.Errorf("consulta de %s: HTTP %d, se esperaba %d", caso.ip, w.Code, caso.codigo)
		}
	}
}

func agregarBloqueoDeFicha(t *testing.T, s *Servidor, ip netip.Addr, alcance seguridad.Alcance, prefijo netip.Prefix) {
	t.Helper()
	etiqueta := ip.String()
	if alcance == seguridad.AlcanceRango {
		etiqueta = prefijo.String()
	}
	_, err := s.lista.Anadir(seguridad.Entrada{Etiqueta: etiqueta, Alcance: alcance,
		Motivo: "Control de prueba", Tramos: []seguridad.Tramo{seguridad.TramoDe(prefijo)}},
		netip.MustParseAddr("192.168.1.10"), time.Now())
	if err != nil {
		t.Fatal(err)
	}
}

func pedirFichaIP(t *testing.T, s *Servidor, consulta string) string {
	t.Helper()
	cookie, _ := sesionAbierta(t, s)
	r := httptest.NewRequest(http.MethodGet, "/seguridad"+consulta, nil)
	r.Header.Set("X-NAS-Ficha", "1")
	r.AddCookie(cookie)
	w := httptest.NewRecorder()
	s.Rutas().ServeHTTP(w, r)
	if w.Code != http.StatusOK {
		t.Fatalf("%s -> HTTP %d", consulta, w.Code)
	}
	return w.Body.String()
}
