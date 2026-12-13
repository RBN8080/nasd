package web

import (
	"bytes"
	"mime/multipart"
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
	if m.Ver(netip.MustParseAddr(ip)).Pendiente {
		t.Fatal("cargar el tablero sin ficha abierta no debe encolar consultas")
	}
	ficha := pedir("GET", "/seguridad?origen="+ip, nil)
	for _, palabra := range []string{"Inteligencia externa", "Reputación", "Contexto de red", "Servicios, web y ubicación",
		"Registro del NAS", "AbuseIPDB", "RDAP", "urlscan.io", "RIPEstat", "Shodan", "IP2Location.io", "Sin clave",
		"data-inteligencia-pendiente"} {
		if !strings.Contains(ficha.Body.String(), palabra) {
			t.Errorf("falta en la ficha %q", palabra)
		}
	}
	for _, retirado := range []string{"Ver actividad local", "Consultar fuentes", "Auto · al día", "Importar informe de ANY.RUN"} {
		if strings.Contains(ficha.Body.String(), retirado) {
			t.Errorf("sobra en la ficha %q", retirado)
		}
	}
	if !m.Ver(netip.MustParseAddr(ip)).Pendiente {
		t.Fatal("abrir la ficha de una IP observada debe encolar automáticamente las fuentes pendientes")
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

func TestAbrirFichaDeIPYaAnalizadaOmiteNuevaConsulta(t *testing.T) {
	s := servidorConAuth(t)
	ip := netip.MustParseAddr("8.8.8.8")
	s.conexiones.Anotar(ip, time.Now())

	ruta := filepath.Join(t.TempDir(), "inteligencia.json")
	ahora := time.Now().UTC().Format(time.RFC3339)
	vigente := time.Now().UTC().Add(12 * time.Hour).Format(time.RFC3339)
	cache := `{"IPs":{"8.8.8.8":{"Datos":[` +
		`{"Estado":"Consultado","Texto":"18/100 · 3 reportes","Consultado":"` + ahora + `","Hasta":"` + vigente + `"},` +
		`{"Estado":"Consultado","Texto":"8.8.8.0 – 8.8.8.255","Consultado":"` + ahora + `","Hasta":"` + vigente + `"},` +
		`{},{"Estado":"Consultado","Texto":"8.8.8.0/24","Consultado":"` + ahora + `","Hasta":"` + vigente + `"},{},{}],"Ultima":"` + ahora + `"}}}`
	if err := os.WriteFile(ruta, []byte(cache), 0o600); err != nil {
		t.Fatal(err)
	}
	m, err := inteligencia.Abrir(ruta, inteligencia.Claves{AbuseIPDB: "clave-ficticia"}, nil)
	if err != nil {
		t.Fatal(err)
	}
	s.inteligencia = m

	ficha := pedirFichaIP(t, s, "?origen=8.8.8.8")
	if m.Ver(ip).Pendiente || strings.Contains(ficha, "data-inteligencia-pendiente") {
		t.Fatal("una IP con caché vigente en todas sus fuentes habilitadas no debe volver a encolarse")
	}
	if !strings.Contains(ficha, "pill-abuse lvl-bajo") || !strings.Contains(ficha, "18 % · Bajo") {
		t.Error("la ficha no mostró la escala de color correcta para puntuación heredada de caché")
	}
}

func TestInteligenciaDeRedRenderizaDatosYCuentaIPDistintas(t *testing.T) {
	s := servidorConAuth(t)
	ip := netip.MustParseAddr("8.8.8.8")
	prefijo := netip.MustParsePrefix("8.8.8.0/24")
	ahora := time.Now()
	score := 82
	for _, valor := range []string{"8.8.8.8", "8.8.8.4", "::ffff:8.8.8.4", "8.8.4.4"} {
		s.conexiones.Anotar(netip.MustParseAddr(valor), ahora)
	}
	v := vistaInteligencia{OtrasEnPrefijo: s.otrasIPEnPrefijo(ip, prefijo, nil), Ficha: inteligencia.Ficha{
		Fuentes: []inteligencia.Fuente{
			{Nombre: "AbuseIPDB", Resultado: inteligencia.Resultado{Estado: inteligencia.Disponible, Puntuacion: &score,
				Texto: "82/100 · 47 reportes", Enlace: "https://www.abuseipdb.com/check/8.8.8.8", Consultado: ahora,
				Datos: []inteligencia.Dato{{Nombre: "Reportes (30 d)", Valor: "47 de 19 usuarios"}},
				Categorias: []inteligencia.CategoriaAbuso{
					{Nombre: "Web App Attack", Veces: 29},
					{Nombre: "Port Scan", Veces: 18},
				}}},
			{Nombre: "RDAP", Resultado: inteligencia.Resultado{Estado: inteligencia.Disponible, Texto: "2a01:4020:1:1:: – 2a01:4020:1:1:ffff:ffff:ffff:ffff"}},
			{Nombre: "RIPEstat", Resultado: inteligencia.Resultado{Prefijo: &prefijo, Texto: prefijo.String()}},
			{Nombre: "Shodan", Resultado: inteligencia.Resultado{Observado: &ahora, Enlace: "https://www.shodan.io/host/8.8.8.8",
				Datos: []inteligencia.Dato{{Nombre: "Puertos observados por Shodan", Valor: "80, 443"}}}},
			{Nombre: "IP2Location.io", Resultado: inteligencia.Resultado{Consultado: ahora, Texto: "Coincidencia de proxy",
				Datos: []inteligencia.Dato{{Nombre: "Ubicación", Valor: "Mountain View, California (US)"}}}},
		},
	}}
	if v.OtrasEnPrefijo != 1 {
		t.Fatalf("otras IP en el prefijo: %d", v.OtrasEnPrefijo)
	}
	w := httptest.NewRecorder()
	if err := s.plantillas.ExecuteTemplate(w, "inteligencia-origen", v); err != nil {
		t.Fatal(err)
	}
	html := w.Body.String()
	for _, valor := range []string{"Reputación", "Contexto de red", "Servicios, web y ubicación",
		"pill-abuse lvl-alto", "82 % · Crítico", "Categorías de ataque (30 d)", "Web App Attack", "top-cat-fill",
		"Bloque registrado", "<code>2a01:4020:1:1::/64</code>",
		"2a01:4020:1:1:ffff:ffff:ffff:ffff", "Otras IP en captura", "<b>1</b>",
		"Última observación", "80, 443", "Ver en Shodan", "Mountain View, California (US)", `href="https://www.ip2location.io/"`} {
		if !strings.Contains(html, valor) {
			t.Errorf("falta en el HTML %q", valor)
		}
	}
	if strings.Contains(html, "style=") {
		t.Error("la plantilla de inteligencia contiene estilos en línea prohibidos por CSP")
	}
	if strings.Contains(html, "Top 5 motivos reportados") {
		t.Error("debe usarse lenguaje técnico estandarizado en las categorías de abuso")
	}
}

func TestRangoRDAPNoSeAbreviaConUnPrefijoMayor(t *testing.T) {
	desde := netip.MustParseAddr("8.8.8.1")
	hasta := netip.MustParseAddr("8.8.8.200")
	rango, prefijo := rangoPublicadoRDAP(desde.String() + " – " + hasta.String())
	if rango.Desde != desde || rango.Hasta != hasta || prefijo.IsValid() {
		t.Fatalf("un rango irregular debe conservar sus extremos: %v, %s", rango, prefijo)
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
		!strings.Contains(w.Body.String(), "Captura del NAS desde la fecha de referencia · Paquetes sin historial · Conexiones TCP 1") ||
		strings.Contains(w.Body.String(), "Consultar fuentes") {
		t.Fatalf("el fragmento de ANY.RUN no refleja la importación local: HTTP %d", w.Code)
	}
	if w := importar(csrf, "8.8.8.8", "archivo inválido"); w.Code != http.StatusOK ||
		!strings.Contains(w.Body.String(), "Archivo no importado") || !strings.Contains(w.Body.String(), "Coincidencia en informe") {
		t.Fatalf("un STIX inválido debe conservar el catálogo: HTTP %d", w.Code)
	}
}

func TestCruceConLaCapturaRespetaLaVigenciaEnAmbasVistas(t *testing.T) {
	s := servidorConAuth(t)
	var err error
	s.anyrun, err = inteligencia.AbrirCatalogoANYRUN(filepath.Join(t.TempDir(), "anyrun.json"))
	if err != nil {
		t.Fatal(err)
	}
	const stix = `{"type":"bundle","objects":[{"type":"indicator","spec_version":"2.1",
	"id":"indicator--01234567-0123-4321-8765-012345678901","modified":"2025-01-01T00:00:00Z",
	"valid_from":"2025-01-01T00:00:00Z","valid_until":"2025-01-02T00:00:00Z",
	"pattern_type":"stix","pattern":"[ipv4-addr:value = '8.8.8.8']"}]}`
	if n, err := s.anyrun.Importar(strings.NewReader(stix), "https://intelligence.any.run/reports/informe-de-prueba/"); err != nil || n != 1 {
		t.Fatalf("importar prueba: %d, %v", n, err)
	}
	ip := netip.MustParseAddr("8.8.8.8")
	desde := time.Date(2025, 1, 1, 0, 0, 0, 0, time.UTC)
	hasta := desde.Add(24 * time.Hour)
	s.conexiones.Anotar(ip, desde.Add(-time.Second))
	s.conexiones.Anotar(ip, desde)
	s.conexiones.Anotar(netip.MustParseAddr("::ffff:8.8.8.8"), hasta.Add(-time.Second))
	s.conexiones.Anotar(ip, hasta)
	rechazoViejo(s, "8.8.8.8", desde.Add(time.Hour), "/", seguridad.SinSesion)
	s.rutaToques = filepath.Join(t.TempDir(), "toques")
	cuerpo := "2025-01-01T00:00:00Z 8.8.8.8 443 syn\n" +
		"2025-01-01T00:00:01Z 8.8.8.4 443 syn\n" +
		"2025-01-02T00:00:00Z 8.8.8.8 443 syn\n"
	if err := os.WriteFile(s.rutaToques, []byte(cuerpo), 0o600); err != nil {
		t.Fatal(err)
	}
	cookie, _ := sesionAbierta(t, s)
	for _, caso := range []struct {
		destino   string
		esperados []string
	}{
		{
			destino: "/seguridad?origen=8.8.8.8&horas=8",
			esperados: []string{"Registro del NAS", "<dt>Paquetes</dt><dd>2</dd>",
				"<dt>Conexiones TCP</dt><dd>4</dd>", "<dt>Rechazos HTTP</dt><dd>1</dd>",
				"Captura del NAS durante la vigencia · Paquetes 1 · Conexiones TCP 2 · Rechazos HTTP 1", "(terminada)"},
		},
		{
			destino:   "/seguridad/inteligencia?ip=8.8.8.8",
			esperados: []string{"Captura del NAS durante la vigencia · Paquetes 1 · Conexiones TCP 2 · Rechazos HTTP 1", "(terminada)"},
		},
	} {
		r := httptest.NewRequest(http.MethodGet, caso.destino, nil)
		r.Header.Set("X-NAS-Ficha", "1")
		r.AddCookie(cookie)
		w := httptest.NewRecorder()
		s.Rutas().ServeHTTP(w, r)
		if w.Code != http.StatusOK {
			t.Fatalf("%s: HTTP %d", caso.destino, w.Code)
		}
		for _, valor := range caso.esperados {
			if !strings.Contains(w.Body.String(), valor) {
				t.Errorf("%s: falta %q", caso.destino, valor)
			}
		}
	}
}
