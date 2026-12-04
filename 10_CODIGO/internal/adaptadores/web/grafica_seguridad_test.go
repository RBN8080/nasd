package web

import (
	"math"
	"slices"
	"strings"
	"testing"
	"time"

	"nasd/internal/seguridad"
)

func serieDePrueba(rechazos ...int) []seguridad.Dia {
	dias := make([]seguridad.Dia, len(rechazos))
	base := time.Date(2026, 8, 29, 0, 0, 0, 0, time.Local)
	for i, n := range rechazos {
		dias[i] = seguridad.Dia{Fecha: base.AddDate(0, 0, i), Rechazos: n}
	}
	return dias
}

func TestElEjeSeAdaptaConPasosEnterosYEquidistantes(t *testing.T) {
	casos := map[int][]uint64{
		0:    {1, 0},
		1:    {1, 0},
		4:    {4, 3, 2, 1, 0},
		7:    {8, 6, 4, 2, 0},
		1852: {2000, 1500, 1000, 500, 0},
		6200: {8000, 6000, 4000, 2000, 0},
	}
	for pico, esperado := range casos {
		var valores []uint64
		for _, marca := range marcasDelEje(pico) {
			valores = append(valores, marca.Valor)
		}
		if !slices.Equal(valores, esperado) {
			t.Errorf("pico %d: marcas %v, se esperaban %v", pico, valores, esperado)
		}
	}
	for _, pico := range []int{0, 4, 7, 22, 104, 953, 1852, 63072, math.MaxInt} {
		marcas := marcasDelEje(pico)
		if len(marcas) < 2 || len(marcas) > 5 || marcas[0].Valor < uint64(pico) || marcas[len(marcas)-1].Valor != 0 {
			t.Fatalf("pico %d: eje inválido: %+v", pico, marcas)
		}
		salto := marcas[0].Valor - marcas[1].Valor
		altura := marcas[1].YGrafica - marcas[0].YGrafica
		for i := 1; i < len(marcas); i++ {
			anterior, actual := marcas[i-1], marcas[i]
			if salto == 0 || anterior.Valor-actual.Valor != salto || math.Abs(actual.YGrafica-anterior.YGrafica-altura) > 0.002 {
				t.Errorf("pico %d: marcas irregulares: %+v", pico, marcas)
			}
			if math.Abs(actual.Y-actual.YGrafica/altoGrafica*altoEje) > 0.001 {
				t.Errorf("pico %d: rótulo y rejilla desalineados en %+v", pico, actual)
			}
		}
	}
}

func TestLaGraficaServidaComparteUnEjeYConservaLosValoresExactos(t *testing.T) {
	s := servidorConAuth(t)
	ahora := time.Now()
	mediodia := time.Date(ahora.Year(), ahora.Month(), ahora.Day(), 12, 0, 0, 0, ahora.Location())
	anteayer, ayer := mediodia.AddDate(0, 0, -2), mediodia.AddDate(0, 0, -1)
	conSensor(t, s, anteayer, anteayer.Add(time.Minute), anteayer.Add(2*time.Minute), ayer, ayer.Add(time.Minute))

	cuerpo := seccionBuscada(t, panelSeguridad(t, s, ""), "actividad")
	if strings.Count(cuerpo, `class="gre"`) != 1 {
		t.Fatal("las dos series deben compartir un único eje de fechas")
	}
	for _, texto := range []string{"Sin registros conservados", "Valores por día", "<td>3</td>", "<td>—</td>", `viewBox="0 0 46 72"`} {
		if !strings.Contains(cuerpo, texto) {
			t.Errorf("falta %q en el mosaico de actividad", texto)
		}
	}
	for _, texto := range []string{"lineal", "· máx", "paquetes desde"} {
		if strings.Contains(cuerpo, texto) {
			t.Errorf("la gráfica repite metadatos del eje: %q", texto)
		}
	}
}

func TestCadaPanelTieneSuPropioMaximo(t *testing.T) {
	serie := serieDePrueba(0, 1, 5, 0, 0, 0, 2, 0, 1, 4, 0, 0)
	for i := range serie {
		serie[i].Toques = serie[i].Rechazos * 7
	}
	paneles := graficaDeActividad(serie, true, serie[0].Fecha).Paneles
	if len(paneles) != 2 {
		t.Fatalf("con sensor tienen que salir dos paneles; salieron %d", len(paneles))
	}
	if paneles[0].Rotulo != "Paquetes" || paneles[1].Rotulo != "Rechazos" {
		t.Fatalf("el orden de las series cambió: %q y %q", paneles[0].Rotulo, paneles[1].Rotulo)
	}
	if paneles[0].Max != 35 || paneles[1].Max != 5 || paneles[0].Marcas[0].Valor != 40 || paneles[1].Marcas[0].Valor != 6 {
		t.Errorf("escalas incorrectas: paquetes %+v, rechazos %+v", paneles[0].Marcas, paneles[1].Marcas)
	}
	if paneles[0].Relleno == "" || paneles[1].Relleno != "" {
		t.Error("solo paquetes debe mostrar relleno")
	}
}

func TestLaFaltaDeHistorialNoSeTrazaComoCero(t *testing.T) {
	serie := serieDePrueba(1, 0, 2, 0)
	serie[2].Toques = 4
	actividad := graficaDeActividad(serie, true, serie[2].Fecha.Add(7*time.Hour))
	paquetes := actividad.Paneles[0]
	if paquetes.AnchoSinRegistro != 50 || strings.HasPrefix(paquetes.Trazo, "12.5,") {
		t.Errorf("el trazo debe comenzar con el primer día conservado: %+v", paquetes)
	}
	if len(strings.Fields(paquetes.Trazo)) != 2 || !strings.HasPrefix(paquetes.Trazo, "62.5,") {
		t.Errorf("trazo de los dos días conservados: %s", paquetes.Trazo)
	}
	if actividad.Dias[0].Paquetes != "—" || actividad.Dias[2].Paquetes != "4" || actividad.Dias[3].Paquetes != "0" {
		t.Errorf("los valores deben distinguir día sin historial, valor y cero: %+v", actividad.Dias)
	}
	sinHistorial := graficaDeActividad(serieDePrueba(0, 0), true, time.Time{}).Paneles[0]
	if sinHistorial.Trazo != "" || sinHistorial.AnchoSinRegistro != 100 {
		t.Errorf("un sensor sin registros conserva el hueco completo: %+v", sinHistorial)
	}
}
