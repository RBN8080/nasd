package web

import (
	"context"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"testing"

	"nasd/internal/seguridad"
)

// ADR-0122: la sonda propia no cuenta en los SLI, y solo se la reconoce si el
// origen lo declaró el proxy de confianza.
func TestLaSondaPropiaNoCuentaEnLosSLI(t *testing.T) {
	sonda := netip.MustParseAddr("198.51.100.165")
	seguridad.ConfigurarInfraestructura(nil, []netip.Addr{sonda})
	t.Cleanup(func() { seguridad.ConfigurarInfraestructura(nil, nil) })

	for _, caso := range []struct {
		nombre   string
		origen   string
		viaProxy bool
		cuenta   bool
	}{
		{"la sonda por el proxy no cuenta", "198.51.100.165:40000", true, false},
		{"otro cliente por el proxy cuenta", "203.0.113.7:40000", true, true},
		{"la misma dirección sin proxy cuenta: no puede ser la sonda", "198.51.100.165:40000", false, true},
	} {
		t.Run(caso.nombre, func(t *testing.T) {
			s := servidorDePrueba()
			h := s.conRegistro(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
				w.WriteHeader(http.StatusOK)
			}))
			r := httptest.NewRequest(http.MethodGet, "/acceso", nil)
			r.RemoteAddr = caso.origen
			if caso.viaProxy {
				r = r.WithContext(context.WithValue(r.Context(), claveVia, true))
			}
			h.ServeHTTP(httptest.NewRecorder(), r)
			if n := s.contadores.instantanea().Peticiones; (n == 1) != caso.cuenta {
				t.Fatalf("peticiones contadas = %d; ¿debía contar? %v", n, caso.cuenta)
			}
		})
	}
}
