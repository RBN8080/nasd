package web

import "sync"

const (
	// topeDetalle es cuántas líneas «peticion» del mismo origen y con el mismo
	// estado se escriben entre dos pasadas de mantenimiento (cinco minutos).
	// En 20 días de uso real el máximo fue 636; en el pentest del 2026-12-19,
	// 348.760.
	topeDetalle = 1000

	// topeCuentas acota la memoria: estas claves las escribe quien llama.
	topeCuentas = 4096
)

// claveDetalle separa por ESTADO además de por origen para que nadie pueda
// taparse: una riada de 404 agota el detalle de los 404, no el del 303 con el
// que alguien entra.
type claveDetalle struct {
	red    string // claveLimite: la IPv4 o la /64
	estado int
}

// detalleDiario decide qué peticiones se escriben una a una en el diario y
// cuáles solo se cuentan — ADR-0124.
//
// journald ya limita (20.000 líneas cada 30 s), pero descarta a ciegas: con el
// ruido se va también la línea que importaba. Su valor cero sirve tal cual.
type detalleDiario struct {
	mu     sync.Mutex
	vistas map[claveDetalle]int
}

// anotar cuenta la petición y devuelve cuántas iguales van en este periodo.
func (d *detalleDiario) anotar(origen string, estado int) int {
	clave := claveDetalle{claveLimite(origen), estado}
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.vistas == nil {
		d.vistas = make(map[claveDetalle]int)
	}
	if d.vistas[clave] == 0 && len(d.vistas) >= topeCuentas {
		return 1
	}
	d.vistas[clave]++
	return d.vistas[clave]
}

// cerrar devuelve las cuentas del periodo y empieza otro.
func (d *detalleDiario) cerrar() map[claveDetalle]int {
	d.mu.Lock()
	defer d.mu.Unlock()
	cuentas := d.vistas
	d.vistas = nil
	return cuentas
}

// resumirPeticiones escribe cuántas peticiones se quedaron sin detallar.
func (s *Servidor) resumirPeticiones() {
	for clave, n := range s.detalle.cerrar() {
		if n > topeDetalle {
			s.reg.Warn("peticiones repetidas sin detallar",
				"origen", clave.red, "estado", clave.estado, "cuantas", n-topeDetalle)
		}
	}
}
