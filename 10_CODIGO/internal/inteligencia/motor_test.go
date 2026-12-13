package inteligencia

import (
	"context"
	"io"
	"net/http"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

type transporte func(*http.Request) (*http.Response, error)

func (f transporte) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func respuesta(codigo int, cuerpo string) *http.Response {
	return &http.Response{StatusCode: codigo, Header: make(http.Header), Body: io.NopCloser(strings.NewReader(cuerpo))}
}

func TestSoloDireccionesPublicas(t *testing.T) {
	for _, texto := range []string{"192.168.1.38", "10.77.0.3", "100.64.10.2", "192.0.2.7", "198.51.100.7",
		"::ffff:203.0.113.7", "127.0.0.1", "240.0.0.1", "fe80::1%eth0", "2001:db8::1", "3fff::1", "fd00::1"} {
		if Publica(netip.MustParseAddr(texto)) {
			t.Errorf("se habría enviado la dirección especial %s", texto)
		}
	}
	for _, texto := range []string{"8.8.8.8", "::ffff:8.8.8.8", "2606:4700:4700::1111"} {
		if !Publica(netip.MustParseAddr(texto)) {
			t.Errorf("se rechazó una dirección pública: %s", texto)
		}
	}
}

func TestConsultaDeduplicadaConRegistroAutoritativoYCacheDurable(t *testing.T) {
	ruta := filepath.Join(t.TempDir(), "inteligencia.json")
	m, err := Abrir(ruta, Claves{AbuseIPDB: "clave-ficticia"}, nil)
	if err != nil {
		t.Fatal(err)
	}
	ip := netip.MustParseAddr("8.8.8.8")
	var consultas []string
	m.cliente.Transport = transporte(func(r *http.Request) (*http.Response, error) {
		consultas = append(consultas, r.URL.Hostname())
		switch r.URL.Hostname() {
		case "api.abuseipdb.com":
			if r.Method != http.MethodGet || r.Header.Get("Key") != "clave-ficticia" ||
				r.URL.Query().Get("ipAddress") != ip.String() || r.URL.Query().Get("maxAgeInDays") != "30" {
				t.Fatalf("consulta de AbuseIPDB inesperada: %v", r.URL)
			}
			return respuesta(200, `{"data":{"ipAddress":"8.8.8.8","abuseConfidenceScore":82,"totalReports":18,"lastReportedAt":"2026-12-04T04:00:00Z"}}`), nil
		case "data.iana.org":
			if r.Header.Get("Key") != "" || r.URL.Path != "/rdap/ipv4.json" {
				t.Fatal("el bootstrap recibió una credencial o ruta incorrecta")
			}
			return respuesta(200, `{"services":[[["8.0.0.0/8"],["https://rdap-otro.example/"]],[["8.8.8.0/24"],["https://rdap.example/registry/"]]]}`), nil
		case "rdap.example":
			if r.URL.Path != "/registry/ip/8.8.8.8" || r.Header.Get("Key") != "" {
				t.Fatal("el registro RDAP recibió la ruta incorrecta o una credencial ajena")
			}
			return respuesta(200, `{"startAddress":"8.8.8.0","endAddress":"8.8.8.255","name":"RED-DE-PRUEBA"}`), nil
		default:
			t.Fatalf("proveedor inesperado: %v", r.URL)
			return nil, nil
		}
	})
	if !m.Solicitar(ip, false) || m.Solicitar(ip, false) || !m.Ver(ip).Pendiente {
		t.Fatal("se perdió la consulta o se encoló dos veces")
	}
	for len(m.cola) > 0 {
		m.atender(context.Background(), <-m.cola)
	}
	if len(consultas) != 3 {
		t.Fatalf("consultas: %v", consultas)
	}
	recargado, err := Abrir(ruta, Claves{AbuseIPDB: "clave-ficticia"}, nil)
	if err != nil {
		t.Fatal(err)
	}
	f := recargado.Ver(ip)
	if f.Pendiente || !f.PuedeConsultar || f.Fuentes[ripe].Estado != "Sin consultar" || f.Fuentes[0].Texto != "82/100 · 18 reportes" ||
		f.Fuentes[0].UltimoReporte.IsZero() || f.Fuentes[1].Detalle != "RED-DE-PRUEBA" || f.Fuentes[2].Estado != sinClave {
		t.Fatalf("ficha conservada: %+v", f)
	}
	datos, err := os.ReadFile(ruta)
	if err != nil || strings.Contains(string(datos), "clave-ficticia") {
		t.Fatal("la caché no debe guardar la clave")
	}
}

func TestCuotaDelProveedorDetieneOtrasIPDespuesDeReinicio(t *testing.T) {
	ruta := filepath.Join(t.TempDir(), "inteligencia.json")
	m, err := Abrir(ruta, Claves{AbuseIPDB: "clave-ficticia"}, nil)
	if err != nil {
		t.Fatal(err)
	}
	m.cliente.Transport = transporte(func(r *http.Request) (*http.Response, error) {
		if r.URL.Hostname() != "api.abuseipdb.com" {
			t.Fatalf("proveedor inesperado: %s", r.URL.Hostname())
		}
		res := respuesta(http.StatusTooManyRequests, "{}")
		res.Header.Set("Retry-After", "90")
		return res, nil
	})
	m.atender(context.Background(), tarea{netip.MustParseAddr("8.8.8.8"), abuso})
	recargado, err := Abrir(ruta, Claves{AbuseIPDB: "clave-ficticia"}, nil)
	if err != nil {
		t.Fatal(err)
	}
	otra := netip.MustParseAddr("1.1.1.1")
	if f := recargado.Ver(otra).Fuentes[0]; f.Estado != cuota || f.Hasta.Before(time.Now().Add(time.Minute)) {
		t.Fatalf("pausa no conservada: %+v", f)
	}
	if !recargado.Solicitar(otra, false) || len(recargado.cola) != 1 || (<-recargado.cola).fuente != rdap {
		t.Fatal("la cuota de abuso no debe consumir otra solicitud ni frenar RDAP")
	}
}

func TestUrlscanSoloBajoDemandaYEscapaIPv6(t *testing.T) {
	m, err := Abrir(filepath.Join(t.TempDir(), "inteligencia.json"), Claves{URLscan: "clave-urlscan"}, nil)
	if err != nil {
		t.Fatal(err)
	}
	ip := netip.MustParseAddr("2606:4700:4700::1111")
	if !m.Solicitar(ip, false) || len(m.cola) != 1 || (<-m.cola).fuente != rdap {
		t.Fatal("se debe omitir urlscan en la selección automática")
	}
	if !m.Solicitar(ip, true) || len(m.cola) != 2 || (<-m.cola).fuente != historial || (<-m.cola).fuente != ripe {
		t.Fatal("la ficha debe poder encolar urlscan sin repetir RDAP")
	}
	m.cliente.Transport = transporte(func(r *http.Request) (*http.Response, error) {
		if r.Method != http.MethodGet || r.URL.Path != "/api/v1/search/" ||
			r.URL.Query().Get("q") != "page.ip:\"2606:4700:4700::1111\"" ||
			r.URL.Query().Get("size") != "3" || r.Header.Get("Api-Key") != "clave-urlscan" {
			t.Fatalf("búsqueda inesperada: %v", r.URL)
		}
		return respuesta(200, `{"total":3,"has_more":false,"results":[
			{"task":{"uuid":"508ba620-d723-4753-be65-4feeeed97f37","time":"2026-12-04T04:00:00.123Z"},
			 "page":{"ip":"2606:4700:4700::1111","domain":"sitio.example"}},
			{"task":{"uuid":"508ba620-d723-4753-be65-4feeeed97f38"},
			 "page":{"ip":"2606:4700:4700::1001","domain":"otra-ip.example"}},
			{"task":{"uuid":"https://otro.example/"},
			 "page":{"ip":"2606:4700:4700::1111","domain":"enlace-ajeno.example"}}
		]}`), nil
	})
	m.atender(context.Background(), tarea{ip, historial})
	if f := m.Ver(ip).Fuentes[2]; f.Texto != "3 análisis archivados" ||
		len(f.Informes) != 1 || f.Informes[0].Dominio != "sitio.example" || f.Informes[0].Fecha.IsZero() ||
		f.Informes[0].Enlace != "https://urlscan.io/result/508ba620-d723-4753-be65-4feeeed97f37/" {
		t.Fatalf("historial de urlscan: %+v", f)
	}
}

func TestAbuseIPDBVerboseExtraeTop5CategoriasYRespaldoAcotado(t *testing.T) {
	m, err := Abrir(filepath.Join(t.TempDir(), "inteligencia.json"), Claves{AbuseIPDB: "clave-ficticia"}, nil)
	if err != nil {
		t.Fatal(err)
	}
	ip := netip.MustParseAddr("8.8.8.8")
	m.cliente.Transport = transporte(func(r *http.Request) (*http.Response, error) {
		if r.URL.Hostname() != "api.abuseipdb.com" || r.URL.Query().Get("verbose") != "true" {
			t.Fatalf("petición inesperada: %v", r.URL)
		}
		return respuesta(200, `{"data":{
			"ipAddress":"8.8.8.8",
			"abuseConfidenceScore":82,
			"totalReports":6,
			"numDistinctUsers":4,
			"usageType":"Data Center/Web Hosting/Transit",
			"isp":"Cloudflare, Inc.",
			"lastReportedAt":"2026-12-13T02:14:00Z",
			"reports":[
				{"categories":[21,14,21,999]},
				{"categories":[21,15]},
				{"categories":[21,14]},
				{"categories":[18,19]},
				{"categories":[22]},
				{"categories":[23]}
			]
		}}`), nil
	})
	m.atender(context.Background(), tarea{ip, abuso})
	f := m.Ver(ip).Fuentes[abuso]
	if f.Puntuacion == nil || *f.Puntuacion != 82 || f.Enlace != "https://www.abuseipdb.com/check/8.8.8.8" {
		t.Fatalf("puntuación o enlace de AbuseIPDB inesperados: %+v", f)
	}
	if len(f.Categorias) != 5 || f.Categorias[0].Nombre != "Web App Attack" || f.Categorias[0].Veces != 3 ||
		f.Categorias[1].Nombre != "Port Scan" || f.Categorias[1].Veces != 2 || f.Categorias[2].Nombre != "Bad Web Bot" {
		t.Fatalf("top 5 de categorías inesperado: %+v", f.Categorias)
	}
	if len(f.Datos) != 3 || f.Datos[0].Valor != "6 de 4 usuarios" || f.Datos[1].Valor != "Data Center/Web Hosting/Transit" || f.Datos[2].Valor != "Cloudflare, Inc." {
		t.Fatalf("datos estructurados de AbuseIPDB inesperados: %+v", f.Datos)
	}

	// Caso limpio (0 %): conserva puntuación 0 y enlace para mostrar la pastilla verde.
	limpia := netip.MustParseAddr("1.1.1.1")
	m.cliente.Transport = transporte(func(r *http.Request) (*http.Response, error) {
		return respuesta(200, `{"data":{"ipAddress":"1.1.1.1","abuseConfidenceScore":0,"totalReports":0,"isp":"Cloudflare, Inc."}}`), nil
	})
	m.atender(context.Background(), tarea{limpia, abuso})
	fl := m.Ver(limpia).Fuentes[abuso]
	if fl.Estado != SinDatos || fl.Puntuacion == nil || *fl.Puntuacion != 0 || fl.Enlace != "https://www.abuseipdb.com/check/1.1.1.1" {
		t.Fatalf("IP limpia en AbuseIPDB: %+v", fl)
	}

	// Respaldo acotado si la respuesta verbose supera el límite.
	grande := netip.MustParseAddr("9.9.9.9")
	llamadas := 0
	m.cliente.Transport = transporte(func(r *http.Request) (*http.Response, error) {
		llamadas++
		if r.URL.Query().Has("verbose") {
			return respuesta(200, `{"data":{"comment":"`+strings.Repeat("a", (6<<20)+64)+`"}}`), nil
		}
		return respuesta(200, `{"data":{"ipAddress":"9.9.9.9","abuseConfidenceScore":48,"totalReports":12,"numDistinctUsers":5}}`), nil
	})
	m.atender(context.Background(), tarea{grande, abuso})
	fg := m.Ver(grande).Fuentes[abuso]
	if llamadas != 2 || fg.Puntuacion == nil || *fg.Puntuacion != 48 || len(fg.Categorias) != 0 {
		t.Fatalf("el respaldo sin verbose falló: llamadas=%d, resultado=%+v", llamadas, fg)
	}
}
