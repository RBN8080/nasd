package inteligencia

import (
	"context"
	"net/http"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestFuentesDeRedSoloManualesYCredencialesSeparadas(t *testing.T) {
	ruta := filepath.Join(t.TempDir(), "inteligencia.json")
	claves := Claves{Shodan: "prueba-shodan", IP2Location: "prueba-location"}
	m, err := Abrir(ruta, claves, nil)
	if err != nil {
		t.Fatal(err)
	}
	ip := netip.MustParseAddr("2606:4700:4700::1111")
	m.cliente.Transport = transporte(func(r *http.Request) (*http.Response, error) {
		q := r.URL.Query()
		if r.Method != http.MethodGet {
			t.Fatalf("método inesperado: %s", r.Method)
		}
		switch r.URL.Hostname() {
		case "stat.ripe.net":
			if q.Get("resource") != ip.String() || r.Header.Get("Authorization") != "" || q.Has("key") {
				t.Fatal("RIPEstat debe recibir la dirección exacta y ninguna clave")
			}
			switch r.URL.Path {
			case "/data/network-info/data.json":
				return respuesta(200, `{"data":{"asns":["13335"],"prefix":"2606:4700::/32"}}`), nil
			case "/data/abuse-contact-finder/data.json":
				return respuesta(200, `{"data":{"abuse_contacts":["abuse@example.org","<script>"]}}`), nil
			}
		case "api.shodan.io":
			if r.URL.Path != "/shodan/host/"+ip.String() || q.Get("key") != claves.Shodan ||
				q.Get("minify") != "true" || q.Has("history") || r.Header.Get("Authorization") != "" {
				t.Fatal("consulta resumida de Shodan incorrecta")
			}
			return respuesta(200, `{"ip_str":"2606:4700:4700::1111","ports":[443,80,443],"last_update":"2026-12-05T15:20:10.123456","vulns":["IGNORAR"],"data":[{"data":"IGNORAR"}]}`), nil
		case "api.ip2location.io":
			if q.Get("ip") != ip.String() || q.Has("key") || r.Header.Get("Authorization") != "Bearer "+claves.IP2Location {
				t.Fatal("consulta de IP2Location incorrecta")
			}
			return respuesta(200, `{"ip":"2606:4700:4700::1111","is_proxy":true}`), nil
		}
		t.Fatal("proveedor o ruta inesperados")
		return nil, nil
	})
	if !m.Solicitar(ip, false) || len(m.cola) != 1 || (<-m.cola).fuente != rdap {
		t.Fatal("las nuevas fuentes deben esperar a la consulta manual")
	}
	if !m.Solicitar(ip, true) || len(m.cola) != 3 || m.Solicitar(ip, true) {
		t.Fatal("las tres fuentes nuevas deben encolarse una sola vez")
	}
	for len(m.cola) > 0 {
		m.atender(context.Background(), <-m.cola)
	}
	f := m.Ver(ip).Fuentes
	if f[ripe].Texto != "2606:4700::/32" || len(f[ripe].Datos) != 2 || f[ripe].Datos[1].Valor != "abuse@example.org" ||
		f[shodan].Texto != "2 puertos registrados" || f[shodan].Observado == nil || f[shodan].Datos[0].Valor != "80, 443" ||
		f[ip2location].Texto != "Coincidencia de proxy" {
		t.Fatalf("resultados inesperados: %+v", f)
	}
	disco, err := os.ReadFile(ruta)
	if err != nil || strings.Contains(string(disco), "prueba-") || strings.Contains(string(disco), "Coincidencia de proxy") || strings.Contains(string(disco), "IGNORAR") {
		t.Fatal("se persistió una clave o un resultado fuera del alcance de la caché")
	}
	recargado, err := Abrir(ruta, claves, nil)
	if err != nil || recargado.Ver(ip).Fuentes[ripe].Texto != "2606:4700::/32" ||
		recargado.Ver(ip).Fuentes[ip2location].Estado != "Sin consultar" || len(recargado.memoria.Intentos[ip2location]) != 1 {
		t.Fatal("al reiniciar se debe conservar el presupuesto y la ruta, con la caché de proxy vacía")
	}
	consulta := m.reloj()
	m.reloj = func() time.Time { return consulta.Add(25 * time.Hour) }
	m.purgarIP2Location()
	if m.memoria.IPs[ip].Datos[ip2location].Texto != "" {
		t.Fatal("caducó el resultado de IP2Location y debe liberarse de la memoria")
	}

	// Ubicación opcional de IP2Location.io (solo en RAM, nunca persistida).
	otra := netip.MustParseAddr("8.8.8.8")
	m.cliente.Transport = transporte(func(r *http.Request) (*http.Response, error) {
		return respuesta(200, `{"ip":"8.8.8.8","is_proxy":false,"city_name":"Mountain View","region_name":"California","country_code":"US"}`), nil
	})
	m.atender(context.Background(), tarea{otra, ip2location})
	fi := m.Ver(otra).Fuentes[ip2location]
	if fi.Texto != "Sin coincidencia de proxy" || len(fi.Datos) != 1 || fi.Datos[0].Valor != "Mountain View, California (US)" {
		t.Fatalf("ubicación de IP2Location inesperada: %+v", fi)
	}
	disco2, err := os.ReadFile(ruta)
	if err != nil || strings.Contains(string(disco2), "Mountain View") {
		t.Fatal("la ubicación de IP2Location no debe persistirse en disco")
	}
}
