package web

import (
	"crypto/tls"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"testing"

	"nasd/internal/seguridad"
)

// ADR-0123: lo que llega en claro desde la LAN se manda a HTTPS; el túnel, el
// propio nodo y lo que ya viene por TLS se sirven como siempre.
func TestLaLANEnClaroSeDesviaAHTTPS(t *testing.T) {
	seguridad.ConfigurarNodo([]netip.Addr{netip.MustParseAddr("192.168.1.38")})
	t.Cleanup(func() { seguridad.ConfigurarNodo(nil) })
	s, _ := servidorDeApertura(t)
	s.RedirigirLANaHTTPS("nas.ejemplo.org")
	h := s.Rutas()

	pedir := func(origen string, conTLS bool) *httptest.ResponseRecorder {
		r := httptest.NewRequest(http.MethodGet, "http://192.168.1.38/ver/fotos?orden=fecha", nil)
		r.RemoteAddr = origen + ":51000"
		if conTLS {
			r.TLS = &tls.ConnectionState{}
		}
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		return w
	}

	w := pedir("192.168.1.14", false)
	if w.Code != http.StatusTemporaryRedirect {
		t.Fatalf("LAN en claro -> %d; se esperaba 307", w.Code)
	}
	if loc := w.Header().Get("Location"); loc != "https://nas.ejemplo.org/ver/fotos?orden=fecha" {
		t.Errorf("Location = %q; se esperaba el mismo camino por HTTPS", loc)
	}

	for nombre, caso := range map[string]struct {
		origen string
		tls    bool
	}{
		"túnel":          {"10.77.0.2", false},
		"bucle local":    {"127.0.0.1", false},
		"IP del nodo":    {"192.168.1.38", false},
		"LAN ya por TLS": {"192.168.1.14", true},
	} {
		if w := pedir(caso.origen, caso.tls); w.Code == http.StatusTemporaryRedirect {
			t.Errorf("%s se desvió a HTTPS y no debía", nombre)
		}
	}
}

// Sin nombre de certificado no hay adónde desviar: todo sigue como antes.
func TestSinNombreNoHayDesvio(t *testing.T) {
	s, _ := servidorDeApertura(t)
	r := httptest.NewRequest(http.MethodGet, "http://192.168.1.38/acceso", nil)
	r.RemoteAddr = "192.168.1.14:51000"
	w := httptest.NewRecorder()
	s.Rutas().ServeHTTP(w, r)
	if w.Code == http.StatusTemporaryRedirect {
		t.Error("sin nombre configurado la LAN se desvió igualmente")
	}
}

func TestElNombreSaleDelCertificado(t *testing.T) {
	cert, clave := generarPar(t, t.TempDir(), "nas.ejemplo.org")
	c, err := NuevoCargadorCert(cert, clave)
	if err != nil {
		t.Fatal(err)
	}
	if got := c.Nombre(); got != "nas.ejemplo.org" {
		t.Errorf("Nombre() = %q; se esperaba nas.ejemplo.org", got)
	}
}
