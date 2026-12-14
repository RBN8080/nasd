package seguridad

import (
	"net/netip"
	"slices"
)

// Infraestructura propia que toca el nodo por oficio — ADR-0122.
//
// # EL DEFECTO MEDIDO QUE ESTO CIERRA
//
// El 2026-12-14 el responsable vio en el panel «muchas conexiones desde
// ColoCrossing». Medido en el nodo: el origen externo con más toques en el
// historial de nas-sensor era la IPv6 del VPS de 06 (398 SYN al 443), y la
// IPv4 del VPS empezó a llenar el anillo de conexiones al ritmo de la sonda de
// 08 (una por minuto). Ninguna de las dos era una visita:
//
//   - El RELÉ. Todo cliente IPv4 entra por el VPS, que reparte por SNI y
//     antepone la línea PROXY v1 (ADR-0115). El sensor ve el SYN del VPS, no
//     al cliente; la conexión con el origen REAL ya la registra nasd después
//     de leer esa línea. Contar los dos es contar el mismo hecho dos veces, y
//     la segunda con la dirección equivocada.
//   - La SONDA de 08: el panel de estado de example.org/access/ pide
//     /acceso cada minuto desde el propio VPS. Es infraestructura del sistema,
//     no un tercero, y 1440 al día expulsaban del anillo a quien sí lo es.
//
// # LO QUE NO CAMBIA, Y ES LO IMPORTANTE
//
// Nada de esto toca ClasificarRed ni DeFuera: estas direcciones siguen siendo
// Internet para la sesión, la puerta y la cuarentena. Darles trato de casa
// haría que comprometer el VPS diera las acciones que solo se hacen desde casa
// (sesion.go). Aquí solo se decide qué CUENTA como visita.
//
// # ESTADO COMPARTIDO (ADR-0013)
//
// Mismo régimen que prefijosPropios: se escribe UNA vez desde la raíz de
// composición antes de que exista ningún servidor, y después es de solo
// lectura. Sin candado porque no hay un segundo escritor.
var (
	intermediarios []netip.Addr
	sondasPropias  []netip.Addr
)

// ConfigurarInfraestructura fija el relé (los proxies de confianza) y las
// sondas propias. Devuelve lo que queda en vigor para que quien llama lo
// anote en el diario.
func ConfigurarInfraestructura(rele, sondas []netip.Addr) ([]netip.Addr, []netip.Addr) {
	intermediarios = normalizar(rele)
	sondasPropias = normalizar(sondas)
	return intermediarios, sondasPropias
}

func normalizar(lista []netip.Addr) []netip.Addr {
	out := make([]netip.Addr, 0, len(lista))
	for _, ip := range lista {
		if ip.IsValid() {
			out = append(out, ip.Unmap().WithZone(""))
		}
	}
	return out
}

// EsDelRele dice si un toque viene del relé: su conexión, si llega a serlo,
// ya la registra nasd con el origen real.
func EsDelRele(ip netip.Addr) bool {
	return slices.Contains(intermediarios, ip.Unmap().WithZone(""))
}

// EsSondaPropia dice si un origen REAL es una sonda de la propia
// infraestructura. Quien llama debe haber comprobado ya que el origen lo
// declaró el proxy de confianza cuando eso importa (web/servidor.go).
func EsSondaPropia(ip netip.Addr) bool {
	return slices.Contains(sondasPropias, ip.Unmap().WithZone(""))
}
