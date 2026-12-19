package web

import "testing"

func TestClaveLimiteAgrupaIPv6PorSuRed64(t *testing.T) {
	casos := map[string]string{
		"192.168.1.40":                           "192.168.1.40",
		"::ffff:192.168.1.40":                    "192.168.1.40",
		"3fff:2a0:101e:3d82:89b2:923d:9f94:2a43": "3fff:2a0:101e:3d82::/64",
		"3fff:2a0:101e:3d82::1":                  "3fff:2a0:101e:3d82::/64",
		"3fff:2a0:101e:3d83::1":                  "3fff:2a0:101e:3d83::/64",
		"fe80::1%eth0":                           "fe80::/64",
		"no-es-una-ip":                           "no-es-una-ip",
	}
	for origen, quiere := range casos {
		if got := claveLimite(origen); got != quiere {
			t.Errorf("claveLimite(%q) = %q; se esperaba %q", origen, got, quiere)
		}
	}
}

// Estrenar una dirección por intento dentro de la misma /64 no reinicia la
// cuenta: es lo que hizo el atacante del pentest del 2026-12-19.
func TestElLimiteNoSeSaltaCambiandoDeIPv6EnLaMismaRed(t *testing.T) {
	l := nuevoLimitador()
	for i := range maxIntentosFallidos {
		l.fallo("3fff:2a0:101e:3d82::" + string(rune('a'+i)))
	}
	if ok, _ := l.permitido("3fff:2a0:101e:3d82:89b2:923d:9f94:2a43"); ok {
		t.Error("una dirección nueva de la misma /64 sigue pudiendo intentarlo")
	}
	if ok, _ := l.permitido("3fff:2a0:101e:3d83::1"); !ok {
		t.Error("otra /64 quedó bloqueada por los fallos de la vecina")
	}
	if ok, _ := l.permitido("192.168.1.41"); !ok {
		t.Error("una IPv4 quedó bloqueada por fallos de IPv6")
	}
}
