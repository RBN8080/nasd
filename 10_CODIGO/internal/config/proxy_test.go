package config

import (
	"slices"
	"testing"
)

// red.proxy_confiable — ADR-0115. Ausente o vacía es el comportamiento de
// siempre; lo que no pueda casar nunca con el socket tcp6 del 443 no arranca.
func TestProxyConfiable(t *testing.T) {
	for _, caso := range []struct {
		nombre string
		toml   string
		espera []string // nil = debe fallar
	}{
		{"ausente: sin proxy", "", []string{}},
		{"vacía: sin proxy", "[red]\nproxy_confiable = \"\"\n", []string{}},
		{"una", "[red]\nproxy_confiable = \"2001:db8::53\"\n", []string{"2001:db8::53"}},
		{"varias, separadas por comas", "[red]\nproxy_confiable = \"2001:db8::53, 2001:db8::54\"\n", []string{"2001:db8::53", "2001:db8::54"}},

		{"IPv4: el 443 no la vería nunca", "[red]\nproxy_confiable = \"198.51.100.1\"\n", nil},
		{"IPv4 en forma ::ffff:", "[red]\nproxy_confiable = \"::ffff:198.51.100.1\"\n", nil},
		{"con zona", "[red]\nproxy_confiable = \"fe80::1%eth0\"\n", nil},
		{"de enlace", "[red]\nproxy_confiable = \"fe80::1\"\n", nil},
		{"bucle local", "[red]\nproxy_confiable = \"::1\"\n", nil},
		{"no es una dirección", "[red]\nproxy_confiable = \"vps\"\n", nil},
		{"un prefijo no es una dirección", "[red]\nproxy_confiable = \"2001:db8::/64\"\n", nil},
	} {
		t.Run(caso.nombre, func(t *testing.T) {
			c, err := conTOML(t, caso.toml)
			if caso.espera == nil {
				if err == nil {
					t.Fatalf("se aceptó %v", c.ProxyConfiable)
				}
				return
			}
			if err != nil {
				t.Fatalf("Cargar: %v", err)
			}
			var leidas []string
			for _, ip := range c.ProxyConfiable {
				leidas = append(leidas, ip.String())
			}
			if !slices.Equal(leidas, caso.espera) {
				t.Fatalf("ProxyConfiable = %v; se esperaba %v", leidas, caso.espera)
			}
		})
	}
}

// El ejemplo no declara proxy: lo escribe 05_instalar_servicio.sh en el nodo
// que lo tiene. Un nodo nuevo copiado del ejemplo no confía en nadie.
func TestElEjemploNoConfiaEnNingunProxy(t *testing.T) {
	c, err := Cargar("../../despliegue/nasd.toml.ejemplo")
	if err != nil {
		t.Fatalf("el ejemplo del repositorio no se puede leer: %v", err)
	}
	if len(c.ProxyConfiable) != 0 {
		t.Errorf("el ejemplo confía en %v; debe dejar red.proxy_confiable comentada", c.ProxyConfiable)
	}
}
