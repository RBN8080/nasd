package web

import (
	"net/netip"
	"net/url"
	"strconv"
	"strings"
	"testing"
	"time"

	"nasd/internal/seguridad"
)

func seccionBuscada(t *testing.T, html, id string) string {
	t.Helper()
	_, seccion, ok := strings.Cut(html, `id="`+id+`">`)
	if !ok {
		t.Fatalf("falta la sección %s", id)
	}
	cuerpo, _, ok := strings.Cut(seccion, "</section>")
	if !ok {
		t.Fatalf("la sección %s quedó incompleta", id)
	}
	return cuerpo
}

func TestBuscaNombreDeOperadorEnLosTresPanelesAntesDelRecorte(t *testing.T) {
	s := servidorConAuth(t)
	s.geo = baseGeoDePrueba(t)
	t.Cleanup(func() { s.geo.Cerrar() })
	ahora := time.Now()
	apartar(t, s, "8.8.8.8")
	apartar(t, s, "203.0.113.8")
	rechazoViejo(s, "8.8.8.8", ahora.Add(-time.Hour), "/coincidencia-antigua", seguridad.SinSesion)
	for i := range topeCronologico + 1 {
		rechazoViejo(s, "203.0.113.7", ahora.Add(time.Duration(i-topeCronologico-1)*time.Second), "/otro-evento", seguridad.SinSesion)
	}
	q := url.Values{"red": {""}, "buscar_contencion": {"google"}, "buscar_origenes": {"AS 15169 GOOGLE"}, "buscar_cronologia": {"Google sin sesion"}}
	html := panelSeguridad(t, s, "?"+q.Encode())
	for id, noCoincide := range map[string]string{"contencion": "203.0.113.8", "origenes": "203.0.113.7", "cronologia": "/otro-evento"} {
		seccion := seccionBuscada(t, html, id)
		if !strings.Contains(seccion, "8.8.8.8") || !strings.Contains(seccion, "GOOGLE") || strings.Contains(seccion, noCoincide) {
			t.Errorf("%s no acotó las filas al operador pedido", id)
		}
	}
	if !strings.Contains(seccionBuscada(t, html, "cronologia"), "/coincidencia-antigua") {
		t.Error("la búsqueda perdió el evento que estaba después del límite de renderizado")
	}
	if !strings.Contains(html, `name="red" value=""`) || !strings.Contains(html, `red=#cronologia`) {
		t.Error("buscar o limpiar perdió Cualquier origen")
	}
	if valorDeCifra(t, html, "rechazos") != strconv.Itoa(topeCronologico+2) {
		t.Error("la búsqueda de filas alteró la cifra de rechazos")
	}
}

func TestBuscaIPv6YSegmentosQueCubrenUnBloqueo(t *testing.T) {
	s := servidorConAuth(t)
	ahora := time.Now()
	ip := "2001:db8:1::3"
	rechazoViejo(s, ip, ahora, "/en-el-segmento", seguridad.SinSesion)
	_, err := s.lista.Anadir(seguridad.Entrada{
		Alcance: seguridad.AlcanceRango, Etiqueta: "Segmento de prueba", Motivo: "Prueba visual",
		Tramos: []seguridad.Tramo{seguridad.TramoDe(netip.MustParsePrefix("2001:db8:1::/48"))},
	}, netip.MustParseAddr("192.168.1.10"), ahora)
	if err != nil {
		t.Fatal(err)
	}
	q := url.Values{"buscar_contencion": {"2001:db8:1:2::/64"}, "buscar_origenes": {"2001:0DB8:1:0:0:0:0:3"}, "buscar_cronologia": {ip}}
	html := panelSeguridad(t, s, "?"+q.Encode())
	for id, valor := range map[string]string{"bloqueos": "Segmento de prueba", "origenes": ip, "cronologia": "/en-el-segmento"} {
		if !strings.Contains(seccionBuscada(t, html, id), valor) {
			t.Errorf("%s no mostró %s", id, valor)
		}
	}
	q.Set("buscar_contencion", ip)
	if !strings.Contains(seccionBuscada(t, panelSeguridad(t, s, "?"+q.Encode()), "bloqueos"), "Segmento de prueba") {
		t.Error("buscar por una dirección interior no mostró el bloqueo que la cubre")
	}
}

func TestRecuentosSeparanContencionYBloqueos(t *testing.T) {
	s := servidorConAuth(t)
	ahora := time.Now()
	for i := 1; i <= 6; i++ {
		apartar(t, s, "2001:db8:1::"+strconv.Itoa(i))
		ip := netip.MustParseAddr("2001:db8:2::" + strconv.Itoa(i))
		_, err := s.lista.Anadir(seguridad.Entrada{
			Alcance: seguridad.AlcanceDireccion, Etiqueta: ip.String(), Motivo: "Bloqueo de prueba",
			Tramos: []seguridad.Tramo{{Desde: ip, Hasta: ip}},
		}, netip.MustParseAddr("192.168.1.10"), ahora.Add(time.Duration(i)*time.Millisecond))
		if err != nil {
			t.Fatal(err)
		}
	}
	html := panelSeguridad(t, s, "")
	for id, accion := range map[string]string{"contencion": "/seguridad/soltar", "bloqueos": "/seguridad/retirar"} {
		seccion := seccionBuscada(t, html, id)
		if !strings.Contains(seccion, "Total <b>6</b>") || !strings.Contains(seccion, `data-limite-lista="5"`) || strings.Count(seccion, accion) != 6 {
			t.Errorf("%s debe conservar sus seis registros y limitar el alto a cinco", id)
		}
	}
	q := url.Values{"buscar_contencion": {"2001:db8:2::6"}}
	filtrado := panelSeguridad(t, s, "?"+q.Encode())
	contencion := seccionBuscada(t, filtrado, "contencion")
	bloqueos := seccionBuscada(t, filtrado, "bloqueos")
	if !strings.Contains(contencion, "0 coincidencias de 6 registros") || !strings.Contains(bloqueos, "1 coincidencia de 6 registros") || strings.Contains(bloqueos, `data-limite-lista=`) {
		t.Error("la misma búsqueda debe mostrar un recuento separado por lista y omitir el desplazamiento si cabe")
	}
}

func TestFechasAcotanLasTresCapasYElFlujo(t *testing.T) {
	s := servidorConAuth(t)
	inicio := time.Date(2026, 10, 15, 0, 0, 0, 0, time.Local)
	fin := inicio.AddDate(0, 0, 1)
	momentos := []time.Time{inicio.Add(-time.Second), inicio, fin.Add(-time.Second), fin}
	for i, momento := range momentos {
		e := rechazoViejo(s, "203.0.113.7", momento, []string{"/antes", "/al-abrir", "/antes-de-cerrar", "/al-cerrar"}[i], seguridad.SinSesion)
		s.conexiones.Anotar(e.Origen, momento)
	}
	conSensor(t, s, momentos...)
	q := url.Values{"desde": {"2026-10-15"}}
	cuerpo := panelSeguridad(t, s, "?"+q.Encode())
	cronologia := seccionBuscada(t, cuerpo, "cronologia")
	if !strings.Contains(cronologia, "/al-abrir") || !strings.Contains(cronologia, "/antes-de-cerrar") || strings.Contains(cronologia, "/al-cerrar") {
		t.Error("el día elegido no tomó ambas fronteras como se esperaba")
	}
	f, _, _ := filtroDeSeguridad(q)
	marco := s.marcoDeSeguridad(f)
	for _, cifra := range marco.Cifras {
		if cifra.Clave == "paquetes" || cifra.Clave == "conexiones" || cifra.Clave == "rechazos" {
			if inicial := valorDeCifra(t, cuerpo, cifra.Clave); inicial != "2" || cifra.Valor != inicial {
				t.Errorf("%s: página %q, flujo %q, se esperaba 2", cifra.Clave, inicial, cifra.Valor)
			}
		}
	}
	if !strings.Contains(cuerpo, `href="/seguridad?horas=168"`) {
		t.Error("elegir una ventana rápida debe salir del rango de fechas")
	}
	q.Set("hasta", "2026-10-14")
	if html := panelSeguridad(t, s, "?"+q.Encode()); !strings.Contains(html, "Hasta debe ser igual o posterior a Desde.") {
		t.Error("un rango invertido quedó sin indicación")
	}
}
