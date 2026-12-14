package seguridad

import (
	"bufio"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/netip"
	"os"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"

	"nasd/internal/atomico"
)

// Exenciones — la decisión explícita de una PERSONA de no apartar
// automáticamente a una dirección IP ni a un operador (ASN).
//
// # EN QUÉ SE DIFERENCIA DE operadores.go Y DE lista.go
//
//   - operadores.go aprende solo cuando alguien entra con contraseña y únicamente
//     desactiva la regla de operador desconocido (SenalOperadorDesconocido).
//     No sirve para una dirección sin ASN ni para evitar un apartado automático
//     por conducta, ni se gestiona a petición desde el panel.
//   - lista.go cierra la puerta por decisión humana.
//   - Exenciones desactiva TODA cuarentena automática (tanto operador
//     desconocido como conducta) para una IP o un ASN concretos, a petición del
//     responsable, y es reversible desde el mismo panel.
//
// # LO QUE NO HACE (INVARIANTE DE SEGURIDAD)
//
//   1. No abre ninguna puerta ni omite la autenticación (PBKDF2 600 000
//      iteraciones ni el limitador de intentos de /acceso).
//   2. No anula un bloqueo puesto a mano (lista.go): en puerta.go manda
//      siempre la decisión manual de bloqueo.
//   3. No oculta tráfico en /seguridad: paquetes, conexiones y rechazos siguen
//      registrándose íntegros.

var (
	ErrExencionInvalida     = errors.New("exención inválida")
	ErrExencionesLlenas     = errors.New("la lista de exenciones está llena")
	ErrExencionNoEncontrada = errors.New("esa exención ya no está activa")
)

// topeExenciones acota el archivo de exenciones igual que topeLista acota los
// bloqueos manuales: lo gestiona el responsable, nunca un tercero.
const topeExenciones = 512

// AlcanceExencion indica si se exime una dirección concreta o el operador entero.
type AlcanceExencion uint8

const (
	ExencionIP AlcanceExencion = iota
	ExencionOperador
)

func (a AlcanceExencion) String() string {
	if a == ExencionOperador {
		return "operador"
	}
	return "ip"
}

func (a AlcanceExencion) Etiqueta() string {
	if a == ExencionOperador {
		return "Operador"
	}
	return "IP"
}

func AlcanceExencionDesde(s string) (AlcanceExencion, bool) {
	switch s {
	case "ip":
		return ExencionIP, true
	case "operador":
		return ExencionOperador, true
	default:
		return ExencionIP, false
	}
}

func (a AlcanceExencion) MarshalJSON() ([]byte, error) { return json.Marshal(a.String()) }

func (a *AlcanceExencion) UnmarshalJSON(b []byte) error {
	var clave string
	if err := json.Unmarshal(b, &clave); err != nil {
		return err
	}
	v, ok := AlcanceExencionDesde(clave)
	if !ok {
		return fmt.Errorf("alcance de exención desconocido: %q", clave)
	}
	*a = v
	return nil
}

// Exencion es una decisión persistente de excluir una IP o un operador (ASN) de
// la cuarentena automática.
type Exencion struct {
	ID       string          `json:"id"`
	Alcance  AlcanceExencion `json:"alcance"`
	IP       netip.Addr      `json:"ip,omitzero"`
	ASN      uint32          `json:"asn,omitzero"`
	Etiqueta string          `json:"etiqueta,omitempty"`
	Autor    string          `json:"autor,omitempty"`
	Desde    time.Time       `json:"desde"`
}

// Exenciones guarda en memoria y en disco (/var/lib/nasd/exenciones) las
// exenciones vigentes de cuarentena automática.
type Exenciones struct {
	mu       sync.Mutex
	ruta     string
	entradas []Exencion
	sucio    bool
}

// CargarExenciones lee el archivo de exenciones. Devuelve una estructura usable
// incluso si el archivo no existe o contiene líneas corruptas.
func CargarExenciones(ruta string) (*Exenciones, error) {
	e := &Exenciones{ruta: ruta}
	if err := e.releer(); err != nil {
		return e, err
	}
	return e, nil
}

func (e *Exenciones) releer() error {
	f, err := os.Open(e.ruta)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return fmt.Errorf("abrir las exenciones %q: %w", e.ruta, err)
	}
	defer f.Close()

	s := bufio.NewScanner(f)
	for s.Scan() {
		linea := s.Bytes()
		if len(linea) == 0 || linea[0] == '#' {
			continue
		}
		var item Exencion
		if err := json.Unmarshal(linea, &item); err != nil {
			continue
		}
		if item.ID == "" {
			continue
		}
		switch item.Alcance {
		case ExencionIP:
			if !item.IP.IsValid() {
				continue
			}
			item.IP = item.IP.Unmap()
			if item.Etiqueta == "" {
				item.Etiqueta = item.IP.String()
			}
		case ExencionOperador:
			if item.ASN == 0 {
				continue
			}
			if item.Etiqueta == "" {
				item.Etiqueta = "AS" + strconv.FormatUint(uint64(item.ASN), 10)
			}
		default:
			continue
		}
		e.entradas = append(e.entradas, item)
		if len(e.entradas) >= topeExenciones {
			break
		}
	}
	return s.Err()
}

// AnadirIP añade una exención para una IP pública concreta. Es idempotente: si
// ya existe, la devuelve con creada=false sin duplicar.
func (e *Exenciones) AnadirIP(ip netip.Addr, autor string, ahora time.Time) (Exencion, bool, error) {
	if !ip.IsValid() {
		return Exencion{}, false, ErrExencionInvalida
	}
	ip = ip.Unmap()
	if !ClasificarRed(ip).DeFuera() {
		return Exencion{}, false, ErrExencionInvalida
	}

	e.mu.Lock()
	defer e.mu.Unlock()
	for _, existente := range e.entradas {
		if existente.Alcance == ExencionIP && existente.IP == ip {
			return existente, false, nil
		}
	}
	if len(e.entradas) >= topeExenciones {
		return Exencion{}, false, ErrExencionesLlenas
	}
	nueva := Exencion{
		ID:       e.nuevoIDBloqueado(ahora),
		Alcance:  ExencionIP,
		IP:       ip,
		Etiqueta: ip.String(),
		Autor:    strings.TrimSpace(autor),
		Desde:    ahora,
	}
	e.entradas = append(e.entradas, nueva)
	e.sucio = true
	return nueva, true, nil
}

// AnadirOperador añade una exención para todo un operador (ASN). Es idempotente:
// si el ASN ya está exento, lo devuelve con creada=false sin duplicar.
func (e *Exenciones) AnadirOperador(asn uint32, etiqueta, autor string, ahora time.Time) (Exencion, bool, error) {
	if asn == 0 {
		return Exencion{}, false, ErrExencionInvalida
	}

	e.mu.Lock()
	defer e.mu.Unlock()
	for _, existente := range e.entradas {
		if existente.Alcance == ExencionOperador && existente.ASN == asn {
			return existente, false, nil
		}
	}
	if len(e.entradas) >= topeExenciones {
		return Exencion{}, false, ErrExencionesLlenas
	}
	etiqueta = strings.TrimSpace(etiqueta)
	if etiqueta == "" {
		etiqueta = "AS" + strconv.FormatUint(uint64(asn), 10)
	}
	nueva := Exencion{
		ID:       e.nuevoIDBloqueado(ahora),
		Alcance:  ExencionOperador,
		ASN:      asn,
		Etiqueta: etiqueta,
		Autor:    strings.TrimSpace(autor),
		Desde:    ahora,
	}
	e.entradas = append(e.entradas, nueva)
	e.sucio = true
	return nueva, true, nil
}

// nuevoIDBloqueado genera un identificador único en base 36, incluso si dos
// altas ocurren dentro del mismo nanosegundo. Exige e.mu tomado.
func (e *Exenciones) nuevoIDBloqueado(ahora time.Time) string {
	base := ahora.UnixNano()
	for {
		id := strconv.FormatInt(base, 36)
		if !slices.ContainsFunc(e.entradas, func(x Exencion) bool { return x.ID == id }) {
			return id
		}
		base++
	}
}

// Retirar elimina una exención por su ID y devuelve la entrada retirada.
func (e *Exenciones) Retirar(id string) (Exencion, error) {
	e.mu.Lock()
	defer e.mu.Unlock()
	i := slices.IndexFunc(e.entradas, func(x Exencion) bool { return x.ID == id })
	if i < 0 {
		return Exencion{}, ErrExencionNoEncontrada
	}
	retirada := e.entradas[i]
	e.entradas = slices.Delete(e.entradas, i, i+1)
	e.sucio = true
	return retirada, nil
}

// CubreIP indica si existe una exención específica para esa dirección IP.
func (e *Exenciones) CubreIP(ip netip.Addr) (Exencion, bool) {
	if !ip.IsValid() {
		return Exencion{}, false
	}
	ip = ip.Unmap()
	e.mu.Lock()
	defer e.mu.Unlock()
	for _, x := range e.entradas {
		if x.Alcance == ExencionIP && x.IP == ip {
			return x, true
		}
	}
	return Exencion{}, false
}

// CubreASN indica si existe una exención para ese operador (ASN).
func (e *Exenciones) CubreASN(asn uint32) (Exencion, bool) {
	if asn == 0 {
		return Exencion{}, false
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	for _, x := range e.entradas {
		if x.Alcance == ExencionOperador && x.ASN == asn {
			return x, true
		}
	}
	return Exencion{}, false
}

// Cubre dice si la dirección o su operador están exentos de cuarentena
// automática.
func (e *Exenciones) Cubre(ip netip.Addr, asn uint32) bool {
	var valida bool
	if ip.IsValid() {
		ip = ip.Unmap()
		valida = true
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	for _, x := range e.entradas {
		if valida && x.Alcance == ExencionIP && x.IP == ip {
			return true
		}
		if asn != 0 && x.Alcance == ExencionOperador && x.ASN == asn {
			return true
		}
	}
	return false
}

// Todas devuelve una copia de las exenciones vigentes, de más reciente a más
// antigua.
func (e *Exenciones) Todas() []Exencion {
	e.mu.Lock()
	defer e.mu.Unlock()
	out := slices.Clone(e.entradas)
	slices.SortFunc(out, func(x, y Exencion) int {
		if c := y.Desde.Compare(x.Desde); c != 0 {
			return c
		}
		return strings.Compare(x.ID, y.ID)
	})
	return out
}

// Cuantas devuelve el número de exenciones vigentes.
func (e *Exenciones) Cuantas() int {
	e.mu.Lock()
	defer e.mu.Unlock()
	return len(e.entradas)
}

// Mantener vuelca cada minuto y una última vez al cerrarse el canal.
func (e *Exenciones) Mantener(hecho <-chan struct{}, alFallar func(error)) {
	t := time.NewTicker(intervaloVolcado)
	defer t.Stop()
	for {
		select {
		case <-hecho:
			if err := e.Volcar(); err != nil {
				alFallar(err)
			}
			return
		case <-t.C:
			if err := e.Volcar(); err != nil {
				alFallar(err)
			}
		}
	}
}

// Volcar persiste las exenciones de forma atómica (ADR-0024).
func (e *Exenciones) Volcar() error {
	e.mu.Lock()
	if !e.sucio {
		e.mu.Unlock()
		return nil
	}
	orden := slices.Clone(e.entradas)
	e.sucio = false
	e.mu.Unlock()

	err := atomico.Escribir(e.ruta, ".exenciones-*", func(w io.Writer) error {
		if _, err := fmt.Fprint(w, "# Exenciones de cuarentena automática — una decisión por línea, en JSON.\n"); err != nil {
			return err
		}
		if _, err := fmt.Fprint(w, "# Impide el bloqueo automático de estas IPs u operadores; los bloqueos manuales siguen aplicando.\n"); err != nil {
			return err
		}
		enc := json.NewEncoder(w)
		for _, item := range orden {
			if err := enc.Encode(item); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		e.mu.Lock()
		e.sucio = true
		e.mu.Unlock()
	}
	return err
}
