package web

import (
	"net/netip"
	"net/url"
	"slices"
	"strconv"
	"strings"
	"time"
	"unicode"

	"nasd/internal/geoip"
	"nasd/internal/seguridad"
)

type campoFiltro struct{ Nombre, Valor string }

// Conserva solo los parámetros reconocidos, incluso red= («Cualquier origen»).
func camposDeSeguridad(q url.Values, omitir ...string) []campoFiltro {
	var campos []campoFiltro
	for _, clave := range clavesDeFiltro {
		valor := q.Get(clave)
		if !slices.Contains(omitir, clave) && (valor != "" || clave == "red" && q.Has(clave)) {
			campos = append(campos, campoFiltro{clave, valor})
		}
	}
	return campos
}

type buscadorSeguridad struct {
	Panel, Nombre, Pista, Texto, Limpiar string
	Campos                               []campoFiltro
}

type recuentoSeguridad struct {
	Total, Coincidencias int
	Filtrado             bool
}

func buscadorDe(q url.Values, panel, nombre, pista string) buscadorSeguridad {
	clave := "buscar_" + panel
	omitir := []string{clave}
	if panel == "origenes" {
		omitir = append(omitir, "origen")
	}
	return buscadorSeguridad{
		Panel: panel, Nombre: nombre, Pista: pista, Texto: textoDeBusqueda(q.Get(clave)),
		Limpiar: enlaceDeSeguridad(q, map[string]string{clave: ""}) + "#" + panel,
		Campos:  camposDeSeguridad(q, omitir...),
	}
}

func textoDeBusqueda(texto string) string {
	texto = strings.TrimSpace(texto)
	var caracteres int
	for i := range texto {
		if caracteres == 160 {
			return strings.TrimSpace(texto[:i])
		}
		caracteres++
	}
	return texto
}

var acentosBusqueda = strings.NewReplacer("á", "a", "é", "e", "í", "i", "ó", "o", "ú", "u", "ü", "u", "ñ", "n")

func normalizarBusqueda(texto string) string {
	return acentosBusqueda.Replace(strings.Map(func(r rune) rune {
		if unicode.Is(unicode.Mn, r) {
			return -1
		}
		return unicode.ToLower(r)
	}, texto))
}

type terminoSeguridad struct {
	ip     netip.Addr
	tramo  seguridad.Tramo
	asn    uint32
	numero string
	texto  string
}

func terminosDeSeguridad(texto string) []terminoSeguridad {
	palabras := strings.Fields(normalizarBusqueda(texto))
	var terminos []terminoSeguridad
	for i := 0; i < len(palabras); i++ {
		palabra := palabras[i]
		if palabra == "as" || palabra == "asn" {
			if i+1 < len(palabras) && asnDe(palabras[i+1]) != 0 {
				palabra = "as" + palabras[i+1]
				i++
			}
		}
		var t terminoSeguridad
		if ip, err := netip.ParseAddr(palabra); err == nil && ip.Zone() == "" {
			t.ip = ip.Unmap()
		} else if prefijo, err := netip.ParsePrefix(palabra); err == nil {
			if prefijo.Addr().Is4In6() && prefijo.Bits() >= 96 {
				prefijo = netip.PrefixFrom(prefijo.Addr().Unmap(), prefijo.Bits()-96)
			}
			t.tramo = seguridad.TramoDe(prefijo.Masked())
		} else if n, err := strconv.ParseUint(palabra, 10, 64); err == nil {
			t.numero = strconv.FormatUint(n, 10)
		} else if asn := asnDe(palabra); asn != 0 {
			t.asn = asn
		} else {
			t.texto = palabra
		}
		terminos = append(terminos, t)
	}
	return terminos
}

func asnDe(texto string) uint32 {
	texto = strings.TrimPrefix(strings.TrimPrefix(strings.ToLower(texto), "asn"), "as")
	n, err := strconv.ParseUint(texto, 10, 32)
	if err != nil {
		return 0
	}
	return uint32(n)
}

type datosBusqueda struct {
	ip       netip.Addr
	geo      geoip.Info
	tramos   []seguridad.Tramo
	cubreASN uint32
	campos   []string
	numeros  []int64
}

type operadoresDeBusqueda struct {
	base  *geoip.BaseDatos
	porIP map[netip.Addr]geoip.Info
}

func (o operadoresDeBusqueda) buscar(ip netip.Addr) geoip.Info {
	ip = ip.Unmap()
	if o.base == nil || !seguridad.ClasificarRed(ip).DeFuera() {
		return geoip.Info{}
	}
	if info, existe := o.porIP[ip]; existe {
		return info
	}
	info, _ := o.base.Buscar(ip)
	o.porIP[ip] = info
	return info
}

func (o operadoresDeBusqueda) coincide(terminos []terminoSeguridad, d datosBusqueda) bool {
	var texto string
	var textoPreparado bool
	for _, t := range terminos {
		if t.texto != "" && !textoPreparado {
			campos := []string{d.geo.Nombre, d.geo.Pais, geoip.NombreDePais(d.geo.Pais)}
			if d.ip.IsValid() {
				campos = append(campos, d.ip.String())
			}
			texto = normalizarBusqueda(strings.Join(append(campos, d.campos...), "\n"))
			textoPreparado = true
		}
		if !o.coincideTermino(t, d, texto) {
			return false
		}
	}
	return true
}

func (o operadoresDeBusqueda) coincideTermino(t terminoSeguridad, d datosBusqueda, texto string) bool {
	switch {
	case t.ip.IsValid():
		return d.ip.Unmap() == t.ip || d.cubreASN != 0 && o.buscar(t.ip).ASN == d.cubreASN ||
			slices.ContainsFunc(d.tramos, func(r seguridad.Tramo) bool { return r.Contiene(t.ip) })
	case t.tramo.Desde.IsValid():
		return t.tramo.Contiene(d.ip) ||
			slices.ContainsFunc(d.tramos, func(r seguridad.Tramo) bool { return r.Solapa(t.tramo) })
	case t.asn != 0:
		return t.asn == d.geo.ASN
	case t.numero != "":
		return d.geo.ASN != 0 && t.numero == strconv.FormatUint(uint64(d.geo.ASN), 10) ||
			slices.ContainsFunc(d.numeros, func(n int64) bool { return t.numero == strconv.FormatInt(n, 10) })
	default:
		return strings.Contains(texto, t.texto)
	}
}

func fechaDeBusqueda(t time.Time, sinFecha string) string {
	if t.IsZero() {
		return sinFecha
	}
	return t.Local().Format(formatoFecha)
}

func datosDeOrigen(f filaOrigen) datosBusqueda {
	d := datosBusqueda{ip: f.IP, geo: f.Geo,
		campos:  []string{f.Red.Etiqueta(), fechaDeBusqueda(f.Primera, ""), fechaDeBusqueda(f.Ultima, "")},
		numeros: []int64{int64(f.Toques), int64(f.Conexiones), int64(f.Rechazos)}}
	if f.Bloqueo != nil {
		d.campos = append(d.campos, "Bloqueado")
	} else if f.Apartado != nil {
		d.campos = append(d.campos, "Apartado")
	}
	if f.Red.DeFuera() && !f.TieneGeo {
		d.campos = append(d.campos, "operador desconocido")
	}
	if !f.IP.IsValid() {
		d.campos = append(d.campos, "sin dirección")
	}
	d.campos = append(d.campos, f.Cuentas...)
	for _, senal := range f.Senales {
		d.campos = append(d.campos, senal.Etiqueta())
	}
	for motivo, n := range f.PorMotivo {
		d.campos = append(d.campos, motivo.Etiqueta())
		d.numeros = append(d.numeros, int64(n))
	}
	for _, puerto := range f.Puertos {
		d.numeros = append(d.numeros, int64(puerto))
	}
	return d
}

func (s *Servidor) aplicarBusquedas(q url.Values, v *vistaSeguridad) {
	v.BuscarContencion = buscadorDe(q, "contencion", "Contención activa y bloqueos manuales", "IP, ASN, operador o motivo")
	v.BuscarOrigenes = buscadorDe(q, "origenes", "Orígenes", "IP, ASN, operador o señal")
	v.BuscarCronologia = buscadorDe(q, "cronologia", "Cronología", "IP, ASN, operador, ruta o motivo")
	v.FechasAlta = fechasDe(q, "alta_desde", "alta_hasta", "#contencion")
	totalContencion := len(v.Apartados) + len(v.Hallazgos)
	totalBloqueos := len(v.Bloqueos)
	totalOrigenes := len(v.Origenes)
	totalEventos := len(v.Eventos)
	operadores := operadoresDeBusqueda{s.geo, make(map[netip.Addr]geoip.Info)}
	if v.BuscarCronologia.Texto != "" || v.BuscarContencion.Texto != "" {
		for _, f := range v.Origenes {
			if f.Red.DeFuera() && f.IP.IsValid() {
				operadores.porIP[f.IP.Unmap()] = f.Geo
			}
		}
	}
	if texto := v.BuscarOrigenes.Texto; texto != "" {
		terminos := terminosDeSeguridad(texto)
		var filas []filaOrigen
		for _, f := range v.Origenes {
			if operadores.coincide(terminos, datosDeOrigen(f)) {
				filas = append(filas, f)
			}
		}
		v.Origenes = filas
	}
	if texto := v.BuscarCronologia.Texto; texto != "" {
		terminos := terminosDeSeguridad(texto)
		v.Eventos = slices.DeleteFunc(v.Eventos, func(e seguridad.Evento) bool {
			cliente := e.Agente
			if cliente == "" {
				cliente = "sin identificar"
			}
			return !operadores.coincide(terminos, datosBusqueda{ip: e.Origen, geo: operadores.buscar(e.Origen),
				campos:  []string{e.Ruta, e.Motivo.Etiqueta(), cliente, e.Cuenta, e.Metodo, fechaDeBusqueda(e.Momento, "")},
				numeros: []int64{int64(e.Estado)}})
		})
	}
	v.RecuentoCronologia = recuentoSeguridad{totalEventos, len(v.Eventos), v.BuscarCronologia.Texto != ""}
	v.HayMas = len(v.Eventos) > topeCronologico
	if v.HayMas {
		v.Eventos = v.Eventos[:topeCronologico]
	}
	v.OperadoresBuscados = operadores.porIP
	contencionFiltrada := v.BuscarContencion.Texto != "" || v.FechasAlta.Activa()
	if contencionFiltrada {
		operadores.buscarContencion(v)
	}
	v.RecuentoContencion = recuentoSeguridad{totalContencion, len(v.Apartados) + len(v.Hallazgos), contencionFiltrada}
	v.RecuentoBloqueos = recuentoSeguridad{totalBloqueos, len(v.Bloqueos), contencionFiltrada}
	v.RecuentoOrigenes = recuentoSeguridad{totalOrigenes, len(v.Origenes), v.BuscarOrigenes.Texto != ""}
}

func (o operadoresDeBusqueda) buscarContencion(v *vistaSeguridad) {
	terminos := terminosDeSeguridad(v.BuscarContencion.Texto)
	v.SinContener = ""
	v.OperadoresApartados = make(map[netip.Addr]geoip.Info)
	v.OperadoresBloqueos = make(map[string]geoip.Info)
	// Orígenes conserva punteros a la misma foto de apartados.
	v.Apartados = slices.DeleteFunc(slices.Clone(v.Apartados), func(a seguridad.Apartado) bool {
		if !v.FechasAlta.contiene(a.Desde) {
			return true
		}
		if len(terminos) == 0 {
			return false
		}
		info := o.buscar(a.IP)
		if a.ASN != 0 && a.ASN != info.ASN {
			info = geoip.Info{ASN: a.ASN}
		}
		if !o.coincide(terminos, datosBusqueda{ip: a.IP, geo: info, cubreASN: a.ASN,
			campos:  []string{"Apartado", "Apartados por conducta", a.Senal.Etiqueta(), fechaDeBusqueda(a.Desde, ""), fechaDeBusqueda(a.Hasta, "sin caducidad")},
			numeros: []int64{a.Frenados}}) {
			return true
		}
		v.OperadoresApartados[a.IP] = info
		return false
	})
	v.Bloqueos = slices.DeleteFunc(v.Bloqueos, func(b filaBloqueo) bool {
		if !v.FechasAlta.contiene(b.Alta) {
			return true
		}
		if len(terminos) == 0 {
			return false
		}
		var info geoip.Info
		if b.Alcance == seguridad.AlcanceOperador {
			cabeza, _, _ := strings.Cut(b.Etiqueta, " ")
			info.ASN = asnDe(cabeza)
		} else if len(b.Tramos) > 0 {
			info = o.buscar(b.Tramos[0].Desde)
			v.OperadoresBloqueos[b.ID] = info
		}
		return !o.coincide(terminos, datosBusqueda{geo: info, tramos: b.Tramos,
			campos:  []string{"Bloqueado", "Bloqueos puestos", "Bloqueos manuales", b.Etiqueta, b.Alcance.Etiqueta(), b.Motivo, fechaDeBusqueda(b.Alta, ""), fechaDeBusqueda(b.Caduca, "sin caducidad")},
			numeros: []int64{b.Frenados, int64(len(b.Tramos))}})
	})
	v.Hallazgos = slices.DeleteFunc(v.Hallazgos, func(h seguridad.Hallazgo) bool {
		return !v.FechasAlta.contiene(h.Primera) || len(terminos) != 0 && !o.coincide(terminos,
			datosBusqueda{ip: h.UltimoOrigen, geo: o.buscar(h.UltimoOrigen),
				campos:  []string{"Respuestas inesperadas", h.Metodo, h.Ruta, fechaDeBusqueda(h.Primera, ""), fechaDeBusqueda(h.Ultima, "")},
				numeros: []int64{int64(h.Estado), h.Veces}})
	})
}
