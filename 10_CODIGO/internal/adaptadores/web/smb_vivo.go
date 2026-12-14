package web

import (
	"context"
	"encoding/json"
	"net"
	"sync"
	"time"
)

// lectorSMB consulta las escrituras SMB activas al ayudante privilegiado
// «nas-smb-estado» por socket Unix (/run/nas-smb/estado.sock).
//
// # SEPARACIÓN DE PRIVILEGIOS Y CERO COSTE EN REPOSO
//
// smbstatus exige root; nasd corre como usuario «nas» con NoNewPrivileges=yes
// y sin capacidades extra (Saltzer & Schroeder, mínimo privilegio). En lugar
// de elevar nasd o parsear locking.tdb sin contrato estable, un ayudante
// activado por socket systemd responde {"escrituras": N} solo cuando alguien
// consulta /estado y se apaga tras 30 s de inactividad (0 % CPU y 0 escrituras
// a disco en reposo, P9).
//
// # NO BLOQUEA EL FLUJO DE 250 ms
//
// Mismo patrón que volumenReciente (marco.go): devuelve el último valor
// cacheado sin esperar y dispara una sola consulta en segundo plano si la
// lectura tiene más de vidaLecturaSMB (2 s). Si el socket no existe o falla,
// marca disponible=false en vez de inventar un cero.
const (
	vidaLecturaSMB  = 2 * time.Second
	plazoLecturaSMB = 2 * time.Second
)

type lectorSMB struct {
	ruta string
	leer func(context.Context) (int, bool)

	mu         sync.Mutex
	escrituras int
	disponible bool
	cuando     time.Time
	midiendo   bool
}

func nuevoLectorSMB(ruta string) *lectorSMB {
	if ruta == "" {
		return nil
	}
	l := &lectorSMB{ruta: ruta}
	l.leer = l.consultarSocket
	return l
}

// reciente entrega la última lectura conocida sin bloquear y lanza un refresco
// en segundo plano si ya caducó. Nil-safe para entornos sin ayudante SMB.
func (l *lectorSMB) reciente() (escrituras int, disponible bool) {
	if l == nil {
		return 0, false
	}
	l.mu.Lock()
	if !l.midiendo && (l.cuando.IsZero() || time.Since(l.cuando) >= vidaLecturaSMB) {
		l.midiendo = true
		go l.refrescar()
	}
	escrituras, disponible = l.escrituras, l.disponible
	l.mu.Unlock()
	return escrituras, disponible
}

func (l *lectorSMB) refrescar() {
	ctx, cancelar := context.WithTimeout(context.Background(), plazoLecturaSMB)
	defer cancelar()
	n, ok := l.leer(ctx)

	l.mu.Lock()
	l.escrituras = n
	l.disponible = ok
	l.cuando = time.Now()
	l.midiendo = false
	l.mu.Unlock()
}

type respuestaEstadoSMB struct {
	Escrituras int `json:"escrituras"`
}

func (l *lectorSMB) consultarSocket(ctx context.Context) (int, bool) {
	var d net.Dialer
	conn, err := d.DialContext(ctx, "unix", l.ruta)
	if err != nil {
		return 0, false
	}
	defer conn.Close()

	if plazo, ok := ctx.Deadline(); ok {
		_ = conn.SetDeadline(plazo)
	}
	var resp respuestaEstadoSMB
	if err := json.NewDecoder(conn).Decode(&resp); err != nil {
		return 0, false
	}
	if resp.Escrituras < 0 {
		return 0, false
	}
	return resp.Escrituras, true
}
