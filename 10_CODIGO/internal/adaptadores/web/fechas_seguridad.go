package web

import (
	"net/url"
	"time"
)

type fechasSeguridad struct {
	ClaveDesde, ClaveHasta, Desde, Hasta, Accion, Limpiar, Error string
	Campos                                                       []campoFiltro
	inicio, fin                                                  time.Time
}

func (f fechasSeguridad) Activa() bool { return !f.fin.IsZero() }

func (f fechasSeguridad) contiene(t time.Time) bool {
	return !f.Activa() || !t.Before(f.inicio) && t.Before(f.fin)
}

func (f fechasSeguridad) Etiqueta() string {
	if !f.Activa() {
		return ""
	}
	inicio := f.inicio.Format(time.DateOnly)
	fin := f.fin.AddDate(0, 0, -1).Format(time.DateOnly)
	if inicio == fin {
		return inicio
	}
	return inicio + " a " + fin
}

func leerFechas(q url.Values, claveDesde, claveHasta string) fechasSeguridad {
	f := fechasSeguridad{ClaveDesde: claveDesde, ClaveHasta: claveHasta, Desde: q.Get(claveDesde), Hasta: q.Get(claveHasta)}
	siUna := f.Desde == "" || f.Hasta == ""
	if f.Desde == "" && f.Hasta == "" {
		return f
	}
	inicio, fin := f.Desde, f.Hasta
	if siUna {
		inicio += fin
		fin = inicio
	}
	desde, errDesde := time.ParseInLocation(time.DateOnly, inicio, time.Local)
	hasta, errHasta := time.ParseInLocation(time.DateOnly, fin, time.Local)
	switch {
	case errDesde != nil || errHasta != nil || desde.Year() == 0 || hasta.Year() == 0:
		f.Error = "Elige fechas válidas."
	case hasta.Before(desde):
		f.Error = "Hasta debe ser igual o posterior a Desde."
	default:
		f.inicio, f.fin = desde, hasta.AddDate(0, 0, 1)
	}
	return f
}

func fechasDe(q url.Values, claveDesde, claveHasta, ancla string) fechasSeguridad {
	f := leerFechas(q, claveDesde, claveHasta)
	f.Accion = "/seguridad" + ancla
	f.Limpiar = enlaceDeSeguridad(q, map[string]string{claveDesde: "", claveHasta: ""}) + ancla
	f.Campos = camposDeSeguridad(q, claveDesde, claveHasta)
	return f
}
