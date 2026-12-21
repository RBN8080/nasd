package web

import (
	"fmt"
	"log/slog"
	"net/http"
	"strings"
	"testing"
)

// Hallazgo 11 de la auditoría 11: una riada deja un número acotado de líneas,
// la cuenta exacta y, sobre todo, intacto el rastro de los demás.
func TestUnaRiadaNoLlenaElDiarioNiTapaLoDemas(t *testing.T) {
	s := servidorConAuth(t)
	diario := &diarioSeguro{}
	s.reg = slog.New(slog.NewJSONHandler(diario, nil))

	rutas := s.Rutas()
	pedir := func(ruta, origen string) {
		pedirDesde(t, rutas, http.MethodGet, ruta, origen, nil)
	}

	const deMas = 50
	for range topeDetalle + deMas {
		pedir("/no-existe", "192.168.1.40:5000")
	}
	// El mismo origen con OTRO estado, y otro origen con el mismo.
	pedir("/acceso", "192.168.1.40:5000")
	pedir("/no-existe", "192.168.1.14:5000")
	s.resumirPeticiones()

	texto := diario.String()
	contar := func(trozos ...string) (n int) {
		for _, l := range strings.Split(texto, "\n") {
			todos := true
			for _, trozo := range trozos {
				todos = todos && strings.Contains(l, trozo)
			}
			if todos {
				n++
			}
		}
		return n
	}
	for _, c := range []struct {
		que    string
		quiere int
		trozos []string
	}{
		{"líneas de la riada", topeDetalle, []string{`"msg":"peticion"`, `"origen":"192.168.1.40"`, `"estado":404`}},
		{"aviso al dejar de detallar", 1, []string{"se cuentan sin detallar", `"origen":"192.168.1.40"`}},
		{"resumen con la cuenta exacta", 1, []string{"peticiones repetidas sin detallar", fmt.Sprintf(`"cuantas":%d`, deMas)}},
		{"mismo origen, otro estado", 1, []string{`"msg":"peticion"`, `"origen":"192.168.1.40"`, `"estado":200`}},
		{"otro origen", 1, []string{`"msg":"peticion"`, `"origen":"192.168.1.14"`}},
	} {
		if n := contar(c.trozos...); n != c.quiere {
			t.Errorf("%s: %d; se esperaban %d", c.que, n, c.quiere)
		}
	}

	// El periodo siguiente vuelve a detallar.
	pedir("/otra-que-no-existe", "192.168.1.40:5000")
	if !strings.Contains(diario.String(), "/otra-que-no-existe") {
		t.Error("tras el resumen el origen siguió sin detallarse")
	}
}

func TestElDetalleDelDiarioTieneMemoriaAcotada(t *testing.T) {
	var d detalleDiario
	for i := range topeCuentas + 100 {
		d.anotar(fmt.Sprintf("10.%d.%d.%d", i>>16, i>>8&255, i&255), 404)
	}
	if n := len(d.vistas); n != topeCuentas {
		t.Errorf("%d cuentas en memoria; el tope es %d", n, topeCuentas)
	}
	if n := d.anotar("10.0.0.1", 404); n != 2 {
		t.Errorf("con el tope lleno, un origen ya contado va por %d; se esperaba 2", n)
	}
}
