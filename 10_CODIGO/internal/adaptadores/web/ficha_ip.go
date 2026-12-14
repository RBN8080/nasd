package web

import (
	"cmp"
	"net/netip"
	"net/url"
	"slices"
	"strings"
	"time"

	"nasd/internal/inteligencia"
	"nasd/internal/seguridad"
)

func (v vistaSeguridad) EnlaceIP(ip netip.Addr) string {
	return v.prefijoFichaIP + url.QueryEscape(ip.Unmap().String())
}

func direccionDeBloqueo(b seguridad.Entrada) netip.Addr {
	if b.Alcance == seguridad.AlcanceDireccion && len(b.Tramos) == 1 &&
		b.Tramos[0].Desde.Unmap() == b.Tramos[0].Hasta.Unmap() {
		return b.Tramos[0].Desde.Unmap()
	}
	return netip.Addr{}
}

type observacionesIP struct {
	Eventos    []seguridad.Evento
	Conexiones []seguridad.Conexion
	Toques     []seguridad.Toque
}

func (o observacionesIP) Hay() bool {
	return len(o.Eventos)+len(o.Conexiones)+len(o.Toques) != 0
}

func (s *Servidor) observacionesDeIP(ip netip.Addr, toques []seguridad.Toque) observacionesIP {
	var o observacionesIP
	for _, evento := range s.seguridad.Desde(time.Time{}) {
		if evento.Origen.Unmap() == ip {
			evento.Origen = ip
			o.Eventos = append(o.Eventos, evento)
		}
	}
	for _, conexion := range s.conexiones.Desde(time.Time{}) {
		if conexion.Origen.Unmap() == ip {
			conexion.Origen = ip
			o.Conexiones = append(o.Conexiones, conexion)
		}
	}
	for _, toque := range toques {
		if toque.Origen.Unmap() == ip {
			toque.Origen = ip
			o.Toques = append(o.Toques, toque)
		}
	}
	return o
}

// Un control de rango puede explicar una IP ya conocida, pero su mera
// existencia no convierte todas sus direcciones en orígenes del NAS.
func ipRegistrada(ip netip.Addr, apartados []seguridad.Apartado, bloqueos []seguridad.Entrada, hallazgos []seguridad.Hallazgo, exenciones []seguridad.Exencion) bool {
	for _, a := range apartados {
		if a.IP.Unmap() == ip {
			return true
		}
	}
	for _, b := range bloqueos {
		if direccionDeBloqueo(b) == ip {
			return true
		}
	}
	for _, h := range hallazgos {
		if h.UltimoOrigen.Unmap() == ip {
			return true
		}
	}
	for _, x := range exenciones {
		if x.Alcance == seguridad.ExencionIP && x.IP.Unmap() == ip {
			return true
		}
	}
	return false
}

func (s *Servidor) prepararFichaIP(ip netip.Addr, hist seguridad.Historial, bloqueos []seguridad.Entrada, v *vistaSeguridad) {
	o := s.observacionesDeIP(ip, hist.Toques)
	detalle := filaOrigen{IP: ip, Red: seguridad.ClasificarRed(ip)}
	if o.Hay() {
		filas := s.unirOrigenes(seguridad.PorOrigenTocado(o.Toques),
			seguridad.PorOrigenConectado(o.Conexiones), seguridad.PorOrigen(o.Eventos),
			v.Apartados, bloqueos, v.Exenciones, false)
		detalle = filas[0]
	} else {
		if !ipRegistrada(ip, v.Apartados, bloqueos, v.Hallazgos, v.Exenciones) {
			return
		}
		if detalle.Red.DeFuera() {
			detalle.Geo, detalle.TieneGeo = s.geo.Buscar(ip)
		}
		for i := range v.Apartados {
			if v.Apartados[i].IP.Unmap() == ip {
				detalle.Apartado = &v.Apartados[i]
				break
			}
		}
		for i := range bloqueos {
			if bloqueos[i].Contiene(ip) {
				detalle.Bloqueo = &bloqueos[i]
				break
			}
		}
		adjuntarExenciones(&detalle, v.Exenciones)
	}
	if detalle.Apartado != nil && detalle.Apartado.ASN != 0 && detalle.Geo.ASN == 0 {
		detalle.Geo.ASN = detalle.Apartado.ASN
		detalle.TieneGeo = true
		adjuntarExenciones(&detalle, v.Exenciones)
	}
	for _, t := range o.Toques {
		if t.Tipo == "ping" {
			detalle.Pings++
		}
	}
	if len(detalle.PorMotivo) > 0 {
		motivos := make([]motivoConteo, 0, len(detalle.PorMotivo))
		for m, veces := range detalle.PorMotivo {
			if veces > 0 {
				motivos = append(motivos, motivoConteo{Etiqueta: m.Etiqueta(), Veces: veces})
			}
		}
		slices.SortFunc(motivos, func(a, b motivoConteo) int {
			if c := cmp.Compare(b.Veces, a.Veces); c != 0 {
				return c
			}
			return strings.Compare(a.Etiqueta, b.Etiqueta)
		})
		detalle.MotivosDetalle = motivos
	}
	if len(o.Eventos) > 0 {
		detalle.HuboEventosHTTP = true
		var ultimoConAgente time.Time
		for _, ev := range o.Eventos {
			if ev.Agente != "" && (ultimoConAgente.IsZero() || ev.Momento.After(ultimoConAgente)) {
				detalle.UltimoAgente = ev.Agente
				ultimoConAgente = ev.Momento
			}
		}
	}
	for i := range v.Origenes {
		v.Origenes[i].Seleccionada = v.Origenes[i].IP.Unmap() == ip
	}
	v.TituloFicha, v.SubtituloFicha = "Origen", ip.String()
	v.Detalle = &detalle
	v.GeoFicha, v.BaseFicha = detalle.Geo, v.FechaGeo
	v.ConsultaExterior = inteligencia.Publica(ip)
	if v.ConsultaExterior && s.inteligencia != nil {
		// Consulta automática al abrir cualquier IP observada: omite las fuentes
		// ya analizadas cuya caché siga vigente (motor.Solicitar deduplica y respeta TTL).
		s.inteligencia.Solicitar(ip, true)
	}
	v.Inteligencia = s.inteligenciaDe(ip, v.Csrf, v.Volver, o, hist)
}
