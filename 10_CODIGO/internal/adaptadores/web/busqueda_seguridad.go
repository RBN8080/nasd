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
		if (t.texto != "" || t.numero != "") && !textoPreparado {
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
			slices.ContainsFunc(d.numeros, func(n int64) bool { return t.numero == strconv.FormatInt(n, 10) }) ||
			slices.Contains(strings.FieldsFunc(texto, func(r rune) bool { return r < '0' || r > '9' }), t.numero)
	default:
		return strings.Contains(texto, t.texto) ||
			strings.ContainsAny(t.texto, ".:") && slices.ContainsFunc(d.tramos, func(r seguridad.Tramo) bool {
				return strings.Contains(r.String(), t.texto)
			})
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
	if f.Exenta() {
		d.campos = append(d.campos, "Sin bloqueo auto", "exento")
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
	v.BuscarContencion = buscadorDe(q, "contencion", "Contención activa", "IP, ASN, operador o motivo")
	v.BuscarBloqueos = buscadorDe(q, "bloqueos", "Bloqueos manuales", "IP, ASN, operador o motivo")
	v.BuscarOrigenes = buscadorDe(q, "origenes", "Orígenes", "IP, ASN, operador o señal")
	v.BuscarCronologia = buscadorDe(q, "cronologia", "Cronología", "IP, ASN, operador, ruta o motivo")
	v.FechasAlta = fechasDe(q, "alta_desde", "alta_hasta", "#contencion")
	totalContencion := len(v.Apartados) + len(v.Hallazgos) + len(v.Exenciones)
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
	bloqueosFiltrados := v.BuscarBloqueos.Texto != "" || v.FechasAlta.Activa()
	if bloqueosFiltrados {
		operadores.buscarBloqueos(v)
	}
	v.RecuentoContencion = recuentoSeguridad{totalContencion, len(v.Apartados) + len(v.Hallazgos) + len(v.Exenciones), contencionFiltrada}
	v.RecuentoBloqueos = recuentoSeguridad{totalBloqueos, len(v.Bloqueos), bloqueosFiltrados}
	v.RecuentoOrigenes = recuentoSeguridad{totalOrigenes, len(v.Origenes), v.BuscarOrigenes.Texto != ""}
}

func (o operadoresDeBusqueda) buscarContencion(v *vistaSeguridad) {
	terminos := terminosDeSeguridad(v.BuscarContencion.Texto)
	v.OperadoresApartados = make(map[netip.Addr]geoip.Info)
	// Orígenes conserva punteros a la misma foto de apartados.
	v.Apartados = slices.DeleteFunc(slices.Clone(v.Apartados), func(a seguridad.Apartado) bool {
		if !v.FechasAlta.contiene(a.Desde) {
			return true
		}
		if len(terminos) == 0 {
			return false
		}
		info := atribucionApartado(a, o.buscar(a.IP))
		if !o.coincide(terminos, datosBusqueda{ip: a.IP, geo: info, cubreASN: a.ASN,
			campos: []string{"Apartado", a.Senal.Etiqueta(), fechaDeBusqueda(a.Desde, ""),
				fechaDeBusqueda(a.Hasta, "sin caducidad"), fechaDeBusqueda(a.UltimoFrenado, "")},
			numeros: []int64{a.Frenados}}) {
			return true
		}
		v.OperadoresApartados[a.IP] = info
		return false
	})
	v.Hallazgos = slices.DeleteFunc(v.Hallazgos, func(h seguridad.Hallazgo) bool {
		return !v.FechasAlta.contiene(h.Primera) || len(terminos) != 0 && !o.coincide(terminos,
			datosBusqueda{ip: h.UltimoOrigen, geo: o.buscar(h.UltimoOrigen),
				campos:  []string{"Respuestas inesperadas", h.Metodo, h.Ruta, fechaDeBusqueda(h.Primera, ""), fechaDeBusqueda(h.Ultima, "")},
				numeros: []int64{int64(h.Estado), h.Veces}})
	})
	v.Exenciones = slices.DeleteFunc(slices.Clone(v.Exenciones), func(x seguridad.Exencion) bool {
		if !v.FechasAlta.contiene(x.Desde) {
			return true
		}
		if len(terminos) == 0 {
			return false
		}
		var info geoip.Info
		if x.Alcance == seguridad.ExencionIP && x.IP.IsValid() {
			info = o.buscar(x.IP)
		} else if x.ASN != 0 {
			info = geoip.Info{ASN: x.ASN}
		}
		return !o.coincide(terminos, datosBusqueda{
			ip: x.IP, geo: info, cubreASN: x.ASN,
			campos: []string{"Exenciones automáticas", "Sin bloqueo auto", x.Alcance.Etiqueta(), x.Etiqueta, x.Autor, fechaDeBusqueda(x.Desde, "")},
		})
	})
}

func (o operadoresDeBusqueda) buscarBloqueos(v *vistaSeguridad) {
	terminos := terminosDeSeguridad(v.BuscarBloqueos.Texto)
	v.Bloqueos = slices.DeleteFunc(v.Bloqueos, func(b filaBloqueo) bool {
		if !v.FechasAlta.contiene(b.Alta) {
			return true
		}
		if len(terminos) == 0 {
			return false
		}
		campos := []string{"Bloqueado", b.Etiqueta, b.Alcance.Etiqueta(), b.Motivo, b.Autor,
			fechaDeBusqueda(b.Alta, ""), fechaDeBusqueda(b.Caduca, "sin caducidad"),
			fechaDeBusqueda(b.BaseGeo, ""), fechaDeBusqueda(b.UltimoFrenado, "")}
		if b.BaseMasNueva {
			campos = append(campos, "Base ASN actualizada")
		}
		autor, _ := netip.ParseAddr(b.Autor)
		return !o.coincide(terminos, datosBusqueda{ip: autor, geo: b.Geo, tramos: b.Tramos,
			campos: campos, numeros: []int64{b.Frenados, int64(len(b.Tramos))}})
	})
}

func atribucionApartado(a seguridad.Apartado, info geoip.Info) geoip.Info {
	if a.ASN != 0 && a.ASN != info.ASN {
		return geoip.Info{ASN: a.ASN}
	}
	return info
}

func (s *Servidor) atribucionBloqueo(b seguridad.Entrada) geoip.Info {
	if b.Alcance == seguridad.AlcanceOperador {
		partes := strings.SplitN(b.Etiqueta, " · ", 3)
		info := geoip.Info{ASN: asnDe(partes[0])}
		if len(partes) > 1 {
			info.Nombre = partes[1]
		}
		if len(partes) == 3 {
			info.Pais = partes[2]
		}
		return info
	}
	if len(b.Tramos) == 1 {
		t := b.Tramos[0]
		if t.Desde == t.Hasta {
			info, _ := s.geo.Buscar(t.Desde)
			return info
		}
		if r, ok := s.geo.BuscarRango(t.Desde); ok && r.Desde == t.Desde && r.Hasta == t.Hasta {
			return r.Info
		}
	}
	return geoip.Info{}
}
