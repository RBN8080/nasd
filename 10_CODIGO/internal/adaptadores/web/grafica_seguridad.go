package web

import (
	"fmt"
	"math"
	"slices"
	"strconv"
	"strings"
	"time"

	"nasd/internal/seguridad"
)

// Las coordenadas viajan en atributos SVG para respetar la política de estilos.
// El eje usa su propio viewBox a escala 1:1 para que el texto conserve su forma.
const (
	altoGrafica   = 100.0
	margenGrafica = 8.0
	altoEje       = 72.0
)

type marcaEje struct {
	Valor    uint64
	Rotulo   string
	Y        float64
	YGrafica float64
}

type bandaGrafica struct {
	X, Ancho float64
	Titulo   string
}

type trazoGrafica struct {
	Trazo, Relleno string
}

type panelGrafica struct {
	trazoGrafica
	Rotulo, Clase        string
	Max                  int
	Marcas               []marcaEje
	Bandas               []bandaGrafica
	AnchoSinRegistro     float64
	RotuloDentroDelHueco bool
	Mini                 trazoGrafica
}

type diaActividad struct {
	Fecha                time.Time
	Etiqueta, FechaBreve string
	Paquetes, Rechazos   string
	Movil                bool
}

type actividadDiaria struct {
	Paneles      []panelGrafica
	Dias         []diaActividad
	SinRegistros bool
}

// Se redondea al menor paso de la serie 1, 2, 5 × 10ⁿ que quepa en cuatro
// tramos. El techo es múltiplo del paso y cubre el mayor recuento. Se usa
// uint64 porque ese redondeo puede llevar el techo por encima del máximo int.
func marcasDelEje(pico int) []marcaEje {
	limite := uint64(max(1, pico))
	minimo := 1 + (limite-1)/4
	base := uint64(1)
	for 5*base < minimo {
		base *= 10
	}
	paso := base
	if paso < minimo {
		paso = 2 * base
	}
	if paso < minimo {
		paso = 5 * base
	}
	tramos := 1 + (limite-1)/paso
	techo := tramos * paso

	marcas := make([]marcaEje, 0, tramos+1)
	for i := tramos + 1; i > 0; i-- {
		valor := (i - 1) * paso
		y := alturaEnGrafica(float64(valor)/float64(techo), margenGrafica)
		marcas = append(marcas, marcaEje{
			Valor: valor, Rotulo: rotuloDeEje(valor),
			Y: redondear(y / altoGrafica * altoEje), YGrafica: y,
		})
	}
	return marcas
}

func rotuloDeEje(valor uint64) string {
	// Para cifras largas se abrevian solo múltiplos exactos. El detalle
	// conserva el recuento entero, incluso cuando la escala se abrevia.
	if valor >= 100_000 {
		unidad := uint64(1_000_000_000_000_000_000)
		for _, sufijo := range "EPTGMk" {
			if valor >= unidad && valor%unidad == 0 {
				return strconv.FormatUint(valor/unidad, 10) + string(sufijo)
			}
			unidad /= 1000
		}
	}
	return recuentoDeActividad(valor)
}

func recuentoDeActividad(valor uint64) string {
	cifra := strconv.FormatUint(valor, 10)
	for i := len(cifra) - 3; i > 0; i -= 3 {
		cifra = cifra[:i] + "\u202f" + cifra[i:]
	}
	return cifra
}

func alturaEnGrafica(fraccion, margen float64) float64 {
	return redondear(altoGrafica - margen - fraccion*(altoGrafica-2*margen))
}

func trazarSerie(valores []int, inicio int, ancho float64, conArea bool, suelo float64, altura func(int) float64) trazoGrafica {
	if inicio == len(valores) {
		return trazoGrafica{}
	}
	centro := func(i int) float64 { return redondear((float64(i) + 0.5) * ancho) }
	puntos := make([]string, 0, len(valores)-inicio)
	for i := inicio; i < len(valores); i++ {
		puntos = append(puntos, fmt.Sprintf("%g,%g", centro(i), altura(valores[i])))
	}
	trazo := trazoGrafica{Trazo: strings.Join(puntos, " ")}
	if len(puntos) == 1 {
		// Da superficie visible al único recuento diario, sin prolongarlo a otro día.
		izquierda := redondear(centro(inicio) - ancho/10)
		derecha := redondear(centro(inicio) + ancho/10)
		return trazoGrafica{Trazo: fmt.Sprintf("%g,%g %g,%g", izquierda, altura(valores[inicio]), derecha, altura(valores[inicio]))}
	}
	if conArea {
		trazo.Relleno = fmt.Sprintf("%g,%g %s %g,%g", centro(inicio), suelo, trazo.Trazo, centro(len(valores)-1), suelo)
	}
	return trazo
}

// Las minigráficas de los mosaicos conservan su escala previa. La escala
// lineal adaptativa y los límites de historial corresponden al gráfico diario.
func minigrafica(valores []int, pico int, ancho float64, conArea bool) trazoGrafica {
	if pico == 0 {
		return trazoGrafica{}
	}
	var activos []int
	for _, valor := range valores {
		if valor > 0 {
			activos = append(activos, valor)
		}
	}
	slices.Sort(activos)
	mediana := activos[len(activos)/2]
	raiz := len(activos) >= 3 && float64(pico) > 10*float64(mediana)
	const margen = 4.0
	return trazarSerie(valores, 0, ancho, conArea, altoGrafica-margen, func(valor int) float64 {
		fraccion := float64(valor) / float64(pico)
		if raiz {
			fraccion = math.Sqrt(float64(valor)) / math.Sqrt(float64(pico))
		}
		return alturaEnGrafica(fraccion, margen)
	})
}

func panelDeSerie(serie []seguridad.Dia, valores []int, omitidos int, rotulo, clase, unidad string, conArea bool) panelGrafica {
	pico := 0
	for _, valor := range valores[omitidos:] {
		pico = max(pico, valor)
	}
	ancho := altoGrafica / float64(len(serie))
	marcas := marcasDelEje(pico)
	techo := float64(marcas[0].Valor)
	p := panelGrafica{
		Rotulo: rotulo, Clase: clase, Max: pico, Marcas: marcas,
		Bandas:               make([]bandaGrafica, len(serie)),
		AnchoSinRegistro:     redondear(float64(omitidos) * ancho),
		RotuloDentroDelHueco: omitidos >= 9,
	}
	p.trazoGrafica = trazarSerie(valores, omitidos, ancho, conArea, altoGrafica-margenGrafica, func(valor int) float64 {
		return alturaEnGrafica(float64(valor)/techo, margenGrafica)
	})
	p.Mini = minigrafica(valores, slices.Max(valores), ancho, conArea)
	for i, d := range serie {
		detalle := recuentoDeActividad(uint64(valores[i])) + " " + unidad
		if i < omitidos {
			detalle = "Sin registros conservados"
		}
		p.Bandas[i] = bandaGrafica{
			X: redondear(float64(i) * ancho), Ancho: redondear(ancho),
			Titulo: d.Fecha.Format("02/01") + " · " + detalle,
		}
	}
	return p
}

func graficaDeActividad(serie []seguridad.Dia, conPaquetes bool, paquetesDesde time.Time) actividadDiaria {
	if len(serie) == 0 {
		return actividadDiaria{}
	}
	var omitidos int
	if conPaquetes {
		desde := paquetesDesde.Local()
		primerDia := time.Date(desde.Year(), desde.Month(), desde.Day(), 0, 0, 0, 0, desde.Location())
		for omitidos < len(serie) && (paquetesDesde.IsZero() || serie[omitidos].Fecha.Before(primerDia)) {
			omitidos++
		}
	}
	meses := [...]string{"ene", "feb", "mar", "abr", "may", "jun", "jul", "ago", "sep", "oct", "nov", "dic"}
	rechazos := make([]int, len(serie))
	paquetes := make([]int, len(serie))
	dias := make([]diaActividad, len(serie))
	for i, d := range serie {
		rechazos[i], paquetes[i] = d.Rechazos, d.Toques
		numero := strconv.Itoa(d.Fecha.Day())
		fechaBreve := numero + " " + meses[d.Fecha.Month()-1]
		etiqueta := numero
		if i == 0 || i == len(serie)-1 || d.Fecha.Day() == 1 {
			etiqueta = fechaBreve
		}
		paq := "—"
		if i >= omitidos {
			paq = recuentoDeActividad(uint64(d.Toques))
		}
		dias[i] = diaActividad{
			Fecha: d.Fecha, FechaBreve: fechaBreve, Etiqueta: etiqueta,
			Paquetes: paq, Rechazos: recuentoDeActividad(uint64(d.Rechazos)),
			Movil: i == 0 || i == 4 || i == 8 || i == len(serie)-1,
		}
	}
	a := actividadDiaria{Dias: dias, SinRegistros: omitidos > 0}
	if conPaquetes {
		a.Paneles = append(a.Paneles, panelDeSerie(serie, paquetes, omitidos, "Paquetes", "gp", "paquetes", true))
	}
	a.Paneles = append(a.Paneles, panelDeSerie(serie, rechazos, 0, "Rechazos", "gl", "rechazos", false))
	return a
}
