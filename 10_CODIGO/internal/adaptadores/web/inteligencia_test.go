package web

import (
	"bytes"
	"mime/multipart"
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
	m, err := inteligencia.Abrir(filepath.Join(t.TempDir(), "inteligencia.json"), inteligencia.Claves{AbuseIPDB: "clave-ficticia"}, nil)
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
	for _, palabra := range []string{"Inteligencia externa", "AbuseIPDB", "RDAP", "urlscan.io", "RIPEstat", "Shodan", "IP2Location.io", "Sin clave", "Ver actividad local"} {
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

func TestInteligenciaDeRedRenderizaDatosYCuentaIPDistintas(t *testing.T) {
	s := servidorConAuth(t)
	ip := netip.MustParseAddr("8.8.8.8")
	prefijo := netip.MustParsePrefix("8.8.8.0/24")
	ahora := time.Now()
	for _, valor := range []string{"8.8.8.8", "8.8.8.4", "::ffff:8.8.8.4", "8.8.4.4"} {
		s.conexiones.Anotar(netip.MustParseAddr(valor), ahora)
	}
	v := vistaInteligencia{OtrasEnPrefijo: s.otrasIPEnPrefijo(ip, prefijo), Ficha: inteligencia.Ficha{
		Fuentes: []inteligencia.Fuente{
			{Nombre: "RIPEstat", Resultado: inteligencia.Resultado{Prefijo: &prefijo, Texto: prefijo.String()}},
			{Nombre: "Shodan", Resultado: inteligencia.Resultado{Observado: &ahora, Enlace: "https://www.shodan.io/host/8.8.8.8",
				Datos: []inteligencia.Dato{{Nombre: "Puertos observados por Shodan", Valor: "80, 443"}}}},
			{Nombre: "IP2Location.io", Resultado: inteligencia.Resultado{Consultado: ahora, Texto: "Coincidencia de proxy"}},
		},
	}}
	if v.OtrasEnPrefijo != 1 {
		t.Fatalf("otras IP en el prefijo: %d", v.OtrasEnPrefijo)
	}
	w := httptest.NewRecorder()
	if err := s.plantillas.ExecuteTemplate(w, "inteligencia-origen", v); err != nil {
		t.Fatal(err)
	}
	for _, valor := range []string{"Otras IP del prefijo", "<b>1</b>", "Última observación", "80, 443", "Ver en Shodan", `href="https://www.ip2location.io/"`} {
		if !strings.Contains(w.Body.String(), valor) {
			t.Errorf("falta en el HTML %q", valor)
		}
	}
}

func TestANYRUNImportaDesdeLaFichaSinProveedorExterno(t *testing.T) {
	s := servidorConAuth(t)
	var err error
	s.anyrun, err = inteligencia.AbrirCatalogoANYRUN(filepath.Join(t.TempDir(), "anyrun.json"))
	if err != nil {
		t.Fatal(err)
	}
	s.conexiones.Anotar(netip.MustParseAddr("8.8.8.8"), time.Now())
	cookie, csrf := sesionAbierta(t, s)
	const informe = "https://intelligence.any.run/reports/informe-de-prueba/"
	const stix = `{"type":"bundle","objects":[{"type":"indicator","spec_version":"2.1",
	"id":"indicator--01234567-0123-4321-8765-012345678901","modified":"2025-01-01T00:00:00Z",
	"valid_from":"2025-01-01T00:00:00Z","pattern_type":"stix","pattern":"[ipv4-addr:value = '8.8.8.8']",
	"name":"Indicador ficticio"}]}`
	importar := func(token, ip, archivo string) *httptest.ResponseRecorder {
		t.Helper()
		var b bytes.Buffer
		m := multipart.NewWriter(&b)
		if err := m.WriteField("csrf", token); err != nil {
			t.Fatal(err)
		}
		if err := m.WriteField("informe", informe); err != nil {
			t.Fatal(err)
		}
		parte, err := m.CreateFormFile("archivo", "informe.json")
		if err != nil {
			t.Fatal(err)
		}
		if _, err := parte.Write([]byte(archivo)); err != nil {
			t.Fatal(err)
		}
		if err := m.Close(); err != nil {
			t.Fatal(err)
		}
		r := httptest.NewRequest(http.MethodPost, "/seguridad/inteligencia/anyrun?ip="+ip, &b)
		r.Header.Set("Content-Type", m.FormDataContentType())
		r.Header.Set("X-NAS-Inteligencia", "1")
		r.AddCookie(cookie)
		w := httptest.NewRecorder()
		s.Rutas().ServeHTTP(w, r)
		return w
	}
	if w := importar("", "8.8.8.8", stix); w.Code != http.StatusForbidden {
		t.Fatalf("importación sin CSRF: HTTP %d", w.Code)
	}
	if w := importar(csrf, "8.8.4.4", stix); w.Code != http.StatusNotFound {
		t.Fatalf("importación desde una IP ausente: HTTP %d", w.Code)
	}
	if w := importar(csrf, "8.8.8.8", stix); w.Code != http.StatusOK || !strings.Contains(w.Body.String(), informe) ||
		!strings.Contains(w.Body.String(), "Coincidencia en informe") || !strings.Contains(w.Body.String(), "Indicador ficticio") ||
		strings.Contains(w.Body.String(), "Consultar fuentes") {
		t.Fatalf("el fragmento de ANY.RUN no refleja la importación local: HTTP %d", w.Code)
	}
	if w := importar(csrf, "8.8.8.8", "archivo inválido"); w.Code != http.StatusOK ||
		!strings.Contains(w.Body.String(), "Archivo no importado") || !strings.Contains(w.Body.String(), "Coincidencia en informe") {
		t.Fatalf("un STIX inválido debe conservar el catálogo: HTTP %d", w.Code)
	}
}
