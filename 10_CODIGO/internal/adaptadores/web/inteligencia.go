package web

import (
	"fmt"
	"math"
	"net/http"
	"net/netip"
	"net/url"
	"strconv"
	"strings"
	"time"

	"nasd/internal/inteligencia"
	"nasd/internal/seguridad"
)

type vistaInteligencia struct {
	inteligencia.Ficha
	IP             netip.Addr
	CSRF           string
	Volver         string
	Enlace         string
	Aviso          string
	OtrasEnPrefijo int
	ANYRUN         *inteligencia.VistaANYRUN
	AvisoANYRUN    string
	Captura        capturaIP
	HayPaquetes    bool
	PaquetesDesde  time.Time
	CrucesANYRUN   []cruceANYRUN
}

func (v vistaInteligencia) UltimaConsulta() time.Time {
	var ultima time.Time
	for _, f := range v.Fuentes {
		if f.Consultado.After(ultima) {
			ultima = f.Consultado
		}
	}
	return ultima
}

func (v vistaInteligencia) TieneCreditoIP2Location() bool {
	for _, f := range v.Fuentes {
		if f.Nombre == "IP2Location.io" && !f.Consultado.IsZero() {
			return true
		}
	}
	return false
}

type capturaIP struct {
	Paquetes, Conexiones, Rechazos int
	Ultima                         time.Time
}

type cruceANYRUN struct {
	inteligencia.CoincidenciaANYRUN
	Captura capturaIP
}

type vistaCategoriaAbuso struct {
	Nombre     string
	Veces      int
	Porcentaje float64
}

type vistaFuenteInteligencia struct {
	inteligencia.Fuente
	RangoRegistrado  seguridad.Tramo
	BloqueRegistrado netip.Prefix
	OtrasEnPrefijo   int
	TieneScore       bool
	Score            int
	NivelAbuso       string
	EtiquetaAbuso    string
	CategoriasVista  []vistaCategoriaAbuso
}

func (f vistaFuenteInteligencia) TieneDetalle() bool {
	return f.BloqueRegistrado.IsValid() ||
		f.RangoRegistrado.Desde.IsValid() ||
		f.Prefijo != nil ||
		len(f.Datos) > 0 ||
		len(f.Informes) > 0 ||
		len(f.CategoriasVista) > 0 ||
		f.Enlace != "" ||
		f.Detalle != "" ||
		f.Observado != nil ||
		!f.UltimoReporte.IsZero() ||
		f.TieneScore
}

func (v vistaInteligencia) FuentesDe(nombres ...string) []vistaFuenteInteligencia {
	var fuentes []vistaFuenteInteligencia
	for _, nombre := range nombres {
		for _, f := range v.Fuentes {
			if f.Nombre != nombre {
				continue
			}
			fuente := vistaFuenteInteligencia{Fuente: f, OtrasEnPrefijo: v.OtrasEnPrefijo}
			if f.Nombre == "RDAP" && f.Estado == inteligencia.Disponible {
				fuente.RangoRegistrado, fuente.BloqueRegistrado = rangoPublicadoRDAP(f.Texto)
			}
			if f.Nombre == "AbuseIPDB" {
				if score, ok := puntuacionAbuseIPDB(f); ok {
					fuente.TieneScore = true
					fuente.Score = score
					fuente.NivelAbuso, fuente.EtiquetaAbuso = nivelAbuseIPDB(score)
				}
				fuente.CategoriasVista = vistaCategoriasAbuso(f.Categorias)
			}
			fuentes = append(fuentes, fuente)
		}
	}
	return fuentes
}

func puntuacionAbuseIPDB(f inteligencia.Fuente) (int, bool) {
	if f.Puntuacion != nil {
		return *f.Puntuacion, true
	}
	if f.Estado == inteligencia.SinDatos {
		return 0, true
	}
	if f.Estado == inteligencia.Disponible {
		if antes, _, ok := strings.Cut(f.Texto, "/100"); ok {
			if n, err := strconv.Atoi(strings.TrimSpace(antes)); err == nil && n >= 0 && n <= 100 {
				return n, true
			}
		}
	}
	return 0, false
}

// Escala oficial de confianza de abuso de AbuseIPDB (0 / 1–24 / 25–74 / 75–100 %).
func nivelAbuseIPDB(score int) (clase, etiqueta string) {
	switch {
	case score <= 0:
		return "lvl-ok", "0 % · Limpio"
	case score < 25:
		return "lvl-bajo", fmt.Sprintf("%d %% · Bajo", score)
	case score < 75:
		return "lvl-medio", fmt.Sprintf("%d %% · Elevado", score)
	default:
		return "lvl-alto", fmt.Sprintf("%d %% · Crítico", score)
	}
}

func vistaCategoriasAbuso(categorias []inteligencia.CategoriaAbuso) []vistaCategoriaAbuso {
	if len(categorias) == 0 {
		return nil
	}
	maximo := 0
	for _, c := range categorias {
		if c.Veces > maximo {
			maximo = c.Veces
		}
	}
	if maximo <= 0 {
		return nil
	}
	salida := make([]vistaCategoriaAbuso, 0, len(categorias))
	for _, c := range categorias {
		pct := math.Round(float64(c.Veces)*100/float64(maximo)*100) / 100
		if c.Veces > 0 && pct < 2 {
			pct = 2
		}
		salida = append(salida, vistaCategoriaAbuso{Nombre: c.Nombre, Veces: c.Veces, Porcentaje: pct})
	}
	return salida
}

// El resultado persistido de RDAP ya conserva los dos extremos. Un prefijo
// abrevia su presentación solo cuando representa exactamente el mismo rango.
func rangoPublicadoRDAP(texto string) (seguridad.Tramo, netip.Prefix) {
	primera, ultima, _ := strings.Cut(texto, " – ")
	desde, errDesde := netip.ParseAddr(primera)
	hasta, errHasta := netip.ParseAddr(ultima)
	if errDesde != nil || errHasta != nil || desde.Zone() != "" || hasta.Zone() != "" ||
		desde.BitLen() != hasta.BitLen() || desde.Compare(hasta) > 0 {
		return seguridad.Tramo{}, netip.Prefix{}
	}
	rango := seguridad.Tramo{Desde: desde, Hasta: hasta}
	for bits := desde.BitLen(); bits >= 0; bits-- {
		p := netip.PrefixFrom(desde, bits).Masked()
		if p.Contains(hasta) {
			if seguridad.TramoDe(p) == rango {
				return rango, p
			}
			break
		}
	}
	return rango, netip.Prefix{}
}

func (o observacionesIP) enVentana(desde, hasta time.Time) capturaIP {
	var c capturaIP
	registrar := func(momento time.Time, cuenta *int) {
		if momento.Before(desde) || (!hasta.IsZero() && !momento.Before(hasta)) {
			return
		}
		(*cuenta)++
		if momento.After(c.Ultima) {
			c.Ultima = momento
		}
	}
	for _, toque := range o.Toques {
		registrar(toque.Momento, &c.Paquetes)
	}
	for _, conexion := range o.Conexiones {
		registrar(conexion.Momento, &c.Conexiones)
	}
	for _, evento := range o.Eventos {
		registrar(evento.Momento, &c.Rechazos)
	}
	return c
}

func (s *Servidor) inteligenciaDe(ip netip.Addr, csrf, volver string, o observacionesIP, hist seguridad.Historial) *vistaInteligencia {
	ficha := s.inteligencia.Ver(ip)
	anyrun := s.anyrun.Ver(ip, time.Now())
	if len(ficha.Fuentes) == 0 && anyrun == nil {
		return nil
	}
	volver = strings.TrimPrefix(strings.TrimPrefix(volverA(volver), "/seguridad"), "?")
	enlace := "/seguridad/inteligencia?" + url.Values{"ip": {ip.String()}, "volver": {volver}}.Encode()
	v := &vistaInteligencia{Ficha: ficha, IP: ip, CSRF: csrf, Volver: volver, Enlace: enlace, ANYRUN: anyrun,
		Captura: o.enVentana(time.Time{}, time.Time{}), HayPaquetes: hist.Hay, PaquetesDesde: hist.Desde}
	if anyrun != nil {
		for _, c := range anyrun.Coincidencias {
			v.CrucesANYRUN = append(v.CrucesANYRUN, cruceANYRUN{CoincidenciaANYRUN: c, Captura: o.enVentana(c.Desde, c.Hasta)})
		}
	}
	for _, fuente := range ficha.Fuentes {
		if fuente.Prefijo != nil && !fuente.Vencido {
			v.OtrasEnPrefijo = s.otrasIPEnPrefijo(ip.Unmap(), *fuente.Prefijo, hist.Toques)
			break
		}
	}
	return v
}

func (s *Servidor) inteligenciaActual(ip netip.Addr, csrf, volver string) *vistaInteligencia {
	if !inteligencia.Publica(ip) {
		return nil
	}
	ip = ip.Unmap()
	hist, err := seguridad.LeerToques(s.rutaToques, time.Time{})
	if err != nil {
		s.reg.Warn("no se pudo leer el historial de toques para la ficha IP", "error", err)
	}
	return s.inteligenciaDe(ip, csrf, volver, s.observacionesDeIP(ip, hist.Toques), hist)
}

func (s *Servidor) otrasIPEnPrefijo(ip netip.Addr, prefijo netip.Prefix, toques []seguridad.Toque) int {
	var desde time.Time
	vistas := make(map[netip.Addr]struct{})
	registrar := func(otra netip.Addr) {
		otra = otra.Unmap()
		if otra != ip && prefijo.Contains(otra) && inteligencia.Publica(otra) {
			vistas[otra] = struct{}{}
		}
	}
	for _, evento := range s.seguridad.Desde(desde) {
		registrar(evento.Origen)
	}
	for _, conexion := range s.conexiones.Desde(desde) {
		registrar(conexion.Origen)
	}
	for _, toque := range toques {
		registrar(toque.Origen)
	}
	return len(vistas)
}

func (s *Servidor) verInteligencia(w http.ResponseWriter, r *http.Request) {
	ip, err := netip.ParseAddr(r.URL.Query().Get("ip"))
	if err != nil {
		http.NotFound(w, r)
		return
	}
	s.pintarInteligencia(w, r, s.inteligenciaActual(ip, s.csrfDe(r), r.URL.Query().Get("volver")))
}

func (s *Servidor) pintarInteligencia(w http.ResponseWriter, r *http.Request, v *vistaInteligencia) {
	if v == nil {
		http.NotFound(w, r)
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	if err := s.plantillas.ExecuteTemplate(w, "inteligencia-origen", v); err != nil {
		s.reg.Error("render de inteligencia del origen", "error", err)
	}
}

func (s *Servidor) consultarInteligencia(w http.ResponseWriter, r *http.Request) {
	if !s.exigirCSRF(w, r) {
		return
	}
	if err := r.ParseForm(); err != nil {
		http.Error(w, "formulario ilegible", http.StatusBadRequest)
		return
	}
	ip, err := netip.ParseAddr(r.PostForm.Get("ip"))
	if err != nil || s.inteligencia == nil || !inteligencia.Publica(ip) || !s.origenObservado(ip.Unmap()) {
		http.NotFound(w, r)
		return
	}
	enviada := s.inteligencia.Solicitar(ip, true)
	v := s.inteligenciaActual(ip, s.csrfDe(r), r.PostForm.Get("volver"))
	if r.Header.Get("X-NAS-Inteligencia") == "1" {
		if !enviada && !v.Pendiente && v.PuedeConsultar {
			v.Aviso = "Cola ocupada. Puedes volver a consultar cuando termine el trabajo en curso."
		}
		s.pintarInteligencia(w, r, v)
		return
	}
	q, _ := url.ParseQuery(v.Volver)
	http.Redirect(w, r, enlaceDeSeguridad(q, map[string]string{"origen": ip.Unmap().String()}), http.StatusSeeOther)
}

// El botón puede consultar una IP registrada por la telemetría o por un
// control exacto del panel. La comprobación de red pública precede a esta.
func (s *Servidor) origenObservado(ip netip.Addr) bool {
	ahora := time.Now()
	var exenciones []seguridad.Exencion
	if s.exenciones != nil {
		exenciones = s.exenciones.Todas()
	}
	if ipRegistrada(ip, s.cuarentena.Vigentes(ahora), s.lista.Vigentes(ahora), s.hallazgos.Todos(), exenciones) {
		return true
	}
	for _, evento := range s.seguridad.Desde(time.Time{}) {
		if evento.Origen.Unmap() == ip && evento.Red == seguridad.RedInternet {
			return true
		}
	}
	for _, conexion := range s.conexiones.Desde(time.Time{}) {
		if conexion.Origen.Unmap() == ip {
			return true
		}
	}
	historial, _ := seguridad.LeerToques(s.rutaToques, time.Time{})
	for _, toque := range historial.Toques {
		if toque.Origen.Unmap() == ip {
			return true
		}
	}
	return false
}
