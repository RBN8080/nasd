package web

import (
	"net/http"
	"net/http/httptest"
	"net/netip"
	"net/url"
	"os"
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
	for _, esperado := range []string{"Inteligencia externa", "Registro del NAS", "AbuseIPDB", "RDAP", "urlscan.io",
		"Contención aplicada", "/antigua", "/seguridad/soltar", "/seguridad/retirar", "Primera vista"} {
		if !strings.Contains(ficha, esperado) {
			t.Errorf("falta %q en la ficha unificada", esperado)
		}
	}
	for _, retirado := range []string{"Consultar fuentes", "Ver actividad local", "Auto · al día", "Criterio de señales", "style="} {
		if strings.Contains(ficha, retirado) {
			t.Errorf("sobra %q en la ficha unificada", retirado)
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
	if !strings.Contains(ficha, "sin actividad conservada") || !strings.Contains(ficha, "data-inteligencia-pendiente") || !m.Ver(ip).Pendiente {
		t.Fatal("abrir la ficha de una IP bloqueada debe disparar la consulta automática")
	}
	if strings.Contains(ficha, "Consultar fuentes") {
		t.Fatal("el botón Consultar fuentes debe haberse retirado")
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

func TestFichaIPMuestraTelemetriaLocalSinDuplicarNiEstilosEnLinea(t *testing.T) {
	s := servidorConAuth(t)
	ip := netip.MustParseAddr("8.8.8.8")
	s.seguridad.Anotar(seguridad.Evento{
		Momento: time.Now(),
		Origen:  ip,
		Red:     seguridad.RedInternet,
		Metodo:  "GET",
		Ruta:    "/.env",
		Estado:  404,
		Motivo:  seguridad.RutaInexistente,
		Agente:  "CensysInspect/1.1",
	})
	s.rutaToques = filepath.Join(t.TempDir(), "toques")
	ahora := time.Now().UTC().Format(time.RFC3339)
	cuerpo := "# total-visto: 3\n" +
		ahora + " 8.8.8.8 443 syn\n" +
		ahora + " 8.8.8.8 22 syn\n" +
		ahora + " 8.8.8.8 0 ping\n"
	if err := os.WriteFile(s.rutaToques, []byte(cuerpo), 0o600); err != nil {
		t.Fatal(err)
	}

	ficha := pedirFichaIP(t, s, "?origen=8.8.8.8")
	for _, esperado := range []string{
		"Tráfico y cliente observado",
		"Puertos tocados", "22, 443",
		"Paquetes ICMP", "1 ping",
		"Motivos de rechazo", "Ruta inexistente · 1",
		"UA · CensysInspect/1.1",
	} {
		if !strings.Contains(ficha, esperado) {
			t.Errorf("falta %q en la telemetría local de la ficha", esperado)
		}
	}
	if strings.Contains(ficha, "style=") {
		t.Error("la ficha incluye estilos en línea prohibidos por CSP (ADR-0060)")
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
