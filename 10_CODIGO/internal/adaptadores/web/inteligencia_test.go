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
)

func TestInteligenciaSoloEnFichaYDeUnOrigenObservado(t *testing.T) {
	s := servidorConAuth(t)
	m, err := inteligencia.Abrir(filepath.Join(t.TempDir(), "inteligencia.json"), "clave-ficticia", "", nil)
	if err != nil {
		t.Fatal(err)
	}
	s.inteligencia = m
	const ip = "8.8.8.8"
	s.conexiones.Anotar(netip.MustParseAddr(ip), time.Now())
	cookie, csrf := sesionAbierta(t, s)
	pedir := func(metodo, ruta string, valores url.Values) *httptest.ResponseRecorder {
		r := httptest.NewRequest(metodo, ruta, strings.NewReader(valores.Encode()))
		r.Header.Set("Content-Type", "application/x-www-form-urlencoded")
		r.Header.Set("X-NAS-Inteligencia", "1")
		r.AddCookie(cookie)
		w := httptest.NewRecorder()
		s.Rutas().ServeHTTP(w, r)
		return w
	}
	pagina := pedir("GET", "/seguridad", nil)
	if pagina.Code != 200 || strings.Contains(pagina.Body.String(), "Inteligencia externa") {
		t.Fatal("la vista principal debe conservar sus secciones")
	}
	ficha := pedir("GET", "/seguridad?origen="+ip, nil)
	for _, palabra := range []string{"Inteligencia externa", "AbuseIPDB", "RDAP", "urlscan.io", "Sin clave", "Ver actividad local"} {
		if !strings.Contains(ficha.Body.String(), palabra) {
			t.Errorf("falta en la ficha %q", palabra)
		}
	}
	if m.Ver(netip.MustParseAddr(ip)).Pendiente {
		t.Fatal("un GET no debe encolar consultas")
	}
	ruta := "/seguridad/inteligencia"
	if w := pedir("POST", ruta, url.Values{"ip": {ip}}); w.Code != http.StatusForbidden {
		t.Fatalf("consulta sin CSRF -> %d", w.Code)
	}
	if w := pedir("POST", ruta, url.Values{"ip": {"1.1.1.1"}, "csrf": {csrf}}); w.Code != http.StatusNotFound {
		t.Fatalf("consulta de IP que el NAS no observó -> %d", w.Code)
	}
	w := pedir("POST", ruta, url.Values{"ip": {ip}, "csrf": {csrf}})
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `data-inteligencia-pendiente`) {
		t.Fatalf("consulta del origen observado -> %d", w.Code)
	}
}
