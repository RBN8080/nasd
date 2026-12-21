package web

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"nasd/internal/autenticacion"
	"nasd/internal/seguridad"
)

// Hallazgo 15 de la auditoría 11: otra página no puede iniciar sesión por ti.
// La contraseña es SIEMPRE la buena: lo único que decide es de dónde sale el
// formulario.
func TestElAccesoSoloValeDesdeSuPropiaPagina(t *testing.T) {
	const casa = "nas.example.org"
	casos := []struct {
		nombre    string
		cabeceras map[string]string
		entra     bool
	}{
		{"el formulario del NAS", map[string]string{"Sec-Fetch-Site": "same-origin", "Origin": "https://" + casa}, true},
		{"navegador sin Sec-Fetch-Site", map[string]string{"Origin": "https://" + casa}, true},
		{"cliente que no es un navegador", nil, true},
		{"otra web", map[string]string{"Sec-Fetch-Site": "cross-site", "Origin": "https://example.com"}, false},
		{"un subdominio vecino", map[string]string{"Sec-Fetch-Site": "same-site", "Origin": "https://www.example.org"}, false},
		{"otra web, navegador sin Sec-Fetch-Site", map[string]string{"Origin": "https://example.com"}, false},
	}
	for _, c := range casos {
		t.Run(c.nombre, func(t *testing.T) {
			s := servidorConAuth(t)
			r := httptest.NewRequest(http.MethodPost, "https://"+casa+"/acceso",
				strings.NewReader(credenciales(autenticacion.NombreSuperusuario, claveDePrueba)))
			r.Header.Set("Content-Type", "application/x-www-form-urlencoded")
			for k, v := range c.cabeceras {
				r.Header.Set(k, v)
			}
			w := httptest.NewRecorder()
			s.Rutas().ServeHTTP(w, r)

			if c.entra {
				if w.Code != http.StatusSeeOther {
					t.Fatalf("-> %d; se esperaba 303", w.Code)
				}
				return
			}
			if w.Code != http.StatusUnauthorized {
				t.Fatalf("-> %d; se esperaba el 401 genérico", w.Code)
			}
			for _, ck := range w.Result().Cookies() {
				if ck.Name == nombreCookie && ck.Value != "" {
					t.Error("entregó cookie de sesión")
				}
			}
			if got := ultimoEvento(t, s).Motivo; got != seguridad.TestigoCSRF {
				t.Errorf("se anotó %q; se esperaba %q", got.Etiqueta(), seguridad.TestigoCSRF.Etiqueta())
			}
			if len(s.limitador.fallidos) != 0 {
				t.Error("contó como fallo: otra web podría agotar los intentos de la víctima")
			}
		})
	}
}
