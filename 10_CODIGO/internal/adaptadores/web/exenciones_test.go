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

	"nasd/internal/seguridad"
)

func exencionesWebDePrueba(t *testing.T) *seguridad.Exenciones {
	t.Helper()
	ex, err := seguridad.CargarExenciones(filepath.Join(t.TempDir(), "exenciones"))
	if err != nil {
		t.Fatalf("CargarExenciones: %v", err)
	}
	return ex
}

func TestPanelYFichaOfrecenYAlternanExencionPorIPYOperador(t *testing.T) {
	s := conGeo(t, servidorConAuth(t))
	op, _, err := seguridad.CargarOperadores(filepath.Join(t.TempDir(), "operadores"))
	if err != nil {
		t.Fatal(err)
	}
	s.operadores = op
	s.cuarentena.ConOperadores(s.geo, op)

	const ipTexto = "2602:fa5d::8b"
	ip := netip.MustParseAddr(ipTexto)
	ahora := time.Now()
	s.seguridad.Anotar(seguridad.Evento{
		Momento: ahora,
		Origen:  ip,
		Red:     seguridad.RedInternet,
		Metodo:  "GET",
		Ruta:    "/",
		Estado:  404,
		Motivo:  seguridad.SinSesion,
	})
	s.cuarentena.Evaluar(seguridad.PorOrigen(s.seguridad.Desde(time.Time{})), ahora)
	if len(s.cuarentena.Vigentes(ahora)) != 1 {
		t.Fatal("el escenario debía arrancar con el operador apartado automáticamente")
	}

	// 1. Antes de eximir: menú ⋯ en Orígenes y Contención activa + ficha IP ofrecen ambas acciones.
	pagina := panelSeguridad(t, s, "?horas=24")
	for _, seccionID := range []string{"origenes", "contencion"} {
		sec := seccionBuscada(t, pagina, seccionID)
		for _, quiero := range []string{`/seguridad/no-apartar`, "No apartar esta IP", "No apartar operador (AS44382)"} {
			if !strings.Contains(sec, quiero) {
				t.Errorf("en %s falta %q", seccionID, quiero)
			}
		}
	}
	ficha := pedirFichaIP(t, s, "?horas=24&origen="+url.QueryEscape(ipTexto))
	for _, quiero := range []string{`/seguridad/no-apartar`, "No apartar esta IP", "No apartar operador (AS44382)"} {
		if !strings.Contains(ficha, quiero) {
			t.Errorf("en la ficha IP falta %q", quiero)
		}
	}
	if strings.Contains(ficha, "style=") {
		t.Error("la ficha incluye estilos en línea prohibidos por CSP (ADR-0060)")
	}

	// 2. Eximir el operador: suelta el apartado vigente de inmediato e impide re-apartar.
	cookie, csrf := sesionAbierta(t, s)
	w := postFormulario(t, s, cookie, "/seguridad/no-apartar", url.Values{
		"csrf":    {csrf},
		"ip":      {ipTexto},
		"alcance": {"operador"},
		"volver":  {"horas=24"},
	})
	if w.Code != http.StatusSeeOther || w.Header().Get("Location") != "/seguridad?horas=24" {
		t.Fatalf("POST /seguridad/no-apartar -> %d (%q)", w.Code, w.Header().Get("Location"))
	}
	if len(s.cuarentena.Vigentes(time.Now())) != 0 {
		t.Fatal("eximir al operador debía soltar su apartado vigente de inmediato")
	}
	if nuevos := s.cuarentena.Evaluar(seguridad.PorOrigen(s.seguridad.Desde(time.Time{})), time.Now()); len(nuevos) != 0 {
		t.Fatalf("la cuarentena volvió a apartar al operador exento: %+v", nuevos)
	}

	// 3. La UI muestra la exención activa y ofrece retirarla en menú, ficha y lista persistente.
	paginaTras := panelSeguridad(t, s, "?horas=24")
	for _, quiero := range []string{"Sin bloqueo auto", "Exenciones automáticas", "Quitar exención AS44382", "/seguridad/permitir-apartar"} {
		if !strings.Contains(paginaTras, quiero) {
			t.Errorf("tras eximir falta %q en el panel", quiero)
		}
	}
	fichaTras := pedirFichaIP(t, s, "?horas=24&origen="+url.QueryEscape(ipTexto))
	for _, quiero := range []string{"Exención automática", "AS44382 · WHITELABEL · US", "Quitar exención AS44382", "No apartar esta IP"} {
		if !strings.Contains(fichaTras, quiero) {
			t.Errorf("tras eximir falta %q en la ficha IP", quiero)
		}
	}

	// 4. Retirar la exención rehabilita la cuarentena automática.
	exID := s.exenciones.Todas()[0].ID
	wRet := postFormulario(t, s, cookie, "/seguridad/permitir-apartar", url.Values{
		"csrf":   {csrf},
		"id":     {exID},
		"volver": {"https://externo.invalid/salto"},
	})
	if wRet.Code != http.StatusSeeOther || wRet.Header().Get("Location") != "/seguridad" {
		t.Fatalf("retirar con volver malicioso -> %d (%q); debe sanearse a /seguridad", wRet.Code, wRet.Header().Get("Location"))
	}
	if s.exenciones.Cuantas() != 0 {
		t.Fatal("la exención siguió activa tras retirarla")
	}
	if nuevos := s.cuarentena.Evaluar(seguridad.PorOrigen(s.seguridad.Desde(time.Time{})), time.Now()); len(nuevos) != 1 {
		t.Fatalf("tras retirar la exención no se reanudó el guardia automático: %+v", nuevos)
	}
}

func TestExencionPorIPRechazaLANUsuarioNormalYSinOperador(t *testing.T) {
	s := servidorConAuth(t) // sin GeoIP
	cookie, csrf := sesionAbierta(t, s)

	// LAN rechazada.
	wLAN := postFormulario(t, s, cookie, "/seguridad/no-apartar", url.Values{
		"csrf": {csrf}, "ip": {"192.168.1.25"}, "alcance": {"ip"},
	})
	if wLAN.Code != http.StatusBadRequest {
		t.Errorf("eximir LAN -> %d; se esperaba 400", wLAN.Code)
	}

	// Operador sin GeoIP ni apartado con ASN -> 400.
	wSinASN := postFormulario(t, s, cookie, "/seguridad/no-apartar", url.Values{
		"csrf": {csrf}, "ip": {"203.0.113.55"}, "alcance": {"operador"},
	})
	if wSinASN.Code != http.StatusBadRequest {
		t.Errorf("eximir operador sin ASN -> %d; se esperaba 400", wSinASN.Code)
	}

	// IP pública sin GeoIP SÍ se puede eximir por IP.
	wIP := postFormulario(t, s, cookie, "/seguridad/no-apartar", url.Values{
		"csrf": {csrf}, "ip": {"203.0.113.55"}, "alcance": {"ip"},
	})
	if wIP.Code != http.StatusSeeOther {
		t.Fatalf("eximir IP pública -> %d; se esperaba 303", wIP.Code)
	}
	// La ficha de una IP exenta abre incluso sin eventos en los anillos.
	ficha := pedirFichaIP(t, s, "?origen=203.0.113.55")
	if !strings.Contains(ficha, "Exención automática") || !strings.Contains(ficha, "Quitar exención IP") {
		t.Errorf("la ficha de una IP exenta sin actividad no muestra su estado:\n%s", ficha)
	}

	// Una cuenta normal no puede acceder (403).
	if err := s.usuarios.Alta("invitado", "clave-larga-segura"); err != nil {
		t.Fatal(err)
	}
	tokNormal, err := s.sesiones.Abrir("invitado")
	if err != nil {
		t.Fatal(err)
	}
	csrfNormal, _ := s.sesiones.Csrf(tokNormal)
	wNormal := postFormulario(t, s, &http.Cookie{Name: nombreCookie, Value: tokNormal}, "/seguridad/no-apartar", url.Values{
		"csrf": {csrfNormal}, "ip": {"203.0.113.56"}, "alcance": {"ip"},
	})
	if wNormal.Code != http.StatusForbidden {
		t.Errorf("usuario normal en /seguridad/no-apartar -> %d; se esperaba 403", wNormal.Code)
	}
}

func postFormulario(t *testing.T, s *Servidor, cookie *http.Cookie, ruta string, campos url.Values) *httptest.ResponseRecorder {
	t.Helper()
	r := desdeCasa(httptest.NewRequest(http.MethodPost, ruta, strings.NewReader(campos.Encode())))
	r.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	if cookie != nil {
		r.AddCookie(cookie)
	}
	w := httptest.NewRecorder()
	s.Rutas().ServeHTTP(w, r)
	return w
}
