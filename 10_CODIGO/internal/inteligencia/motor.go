// Package inteligencia enriquece direcciones observadas con consultas de lectura.
package inteligencia

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/netip"
	"os"
	"slices"
	"sync"
	"time"

	"nasd/internal/atomico"
	"nasd/internal/seguridad"
)

const (
	Disponible = "Consultado"
	SinDatos   = "Sin coincidencias"
	pendiente  = "Pendiente"
	sinClave   = "Sin clave"
	cuota      = "Cuota temporal"
	fallo      = "Fuente no disponible"
	topeCache  = 1024
)

type fuente int

const (
	abuso fuente = iota
	rdap
	historial
	ripe
	shodan
	ip2location
	totalFuentes
)

var nombres = [totalFuentes]string{"AbuseIPDB", "RDAP", "urlscan.io", "RIPEstat", "Shodan", "IP2Location.io"}
var cuotas = [totalFuentes]int{200, 200, 50, 100, 50, 100}

type Claves struct {
	AbuseIPDB, URLscan, Shodan, IP2Location string
}

type Resultado struct {
	Estado        string
	Texto         string
	Detalle       string
	Consultado    time.Time
	UltimoReporte time.Time
	Hasta         time.Time
	Puntuacion    *int             `json:",omitempty"`
	Categorias    []CategoriaAbuso `json:",omitempty"`
	Informes      []InformeWeb     `json:",omitempty"`
	Prefijo       *netip.Prefix    `json:",omitempty"`
	Observado     *time.Time       `json:",omitempty"`
	Enlace        string           `json:",omitempty"`
	Datos         []Dato           `json:",omitempty"`
}

type CategoriaAbuso struct {
	Nombre string
	Veces  int
}

type Dato struct{ Nombre, Valor string }

type InformeWeb struct {
	Dominio string
	Fecha   time.Time
	Enlace  string
}

type Fuente struct {
	Nombre string
	Resultado
	Vencido bool
}

type Ficha struct {
	Fuentes        []Fuente
	Pendiente      bool
	PuedeConsultar bool
}

type entrada struct {
	Datos  [totalFuentes]Resultado
	Ultima time.Time
}

// La caché de IP2Location solo vive en RAM. Los intentos y pausas sí se
// conservan para que reiniciar el servicio no reactive una cuota agotada.
func (e entrada) MarshalJSON() ([]byte, error) {
	type persistida entrada
	e.Datos[ip2location] = Resultado{}
	return json.Marshal(persistida(e))
}

type memoria struct {
	IPs      map[netip.Addr]entrada
	Intentos [totalFuentes][]time.Time
	Pausa    [totalFuentes]Resultado
}

type tarea struct {
	ip     netip.Addr
	fuente fuente
}

// Motor tiene un único consumidor. Los lectores y productores de solicitudes
// solo tocan memoria, incluso cuando la red o el almacenamiento se atascan.
type Motor struct {
	mu         sync.Mutex
	memoria    memoria
	pendientes map[tarea]bool
	cola       chan tarea
	cliente    *http.Client
	directorio [2]directorio
	claves     [totalFuentes]string
	ruta       string
	reloj      func() time.Time
	alFallar   func(error)
}

func Abrir(ruta string, claves Claves, alFallar func(error)) (*Motor, error) {
	m := &Motor{
		memoria: memoria{IPs: make(map[netip.Addr]entrada)}, pendientes: make(map[tarea]bool),
		cola: make(chan tarea, 64), cliente: clienteHTTP(),
		claves: [totalFuentes]string{abuso: claves.AbuseIPDB, historial: claves.URLscan, shodan: claves.Shodan, ip2location: claves.IP2Location},
		ruta:   ruta, reloj: time.Now, alFallar: alFallar,
	}
	if err := m.cargar(); err != nil {
		return nil, err
	}
	return m, nil
}

// El sensor acepta rangos de laboratorio. La salida externa es más estricta.
var reservadas = []netip.Prefix{
	netip.MustParsePrefix("0.0.0.0/8"), netip.MustParsePrefix("100.64.0.0/10"),
	netip.MustParsePrefix("192.0.0.0/24"), netip.MustParsePrefix("192.0.2.0/24"),
	netip.MustParsePrefix("192.88.99.0/24"), netip.MustParsePrefix("198.18.0.0/15"),
	netip.MustParsePrefix("198.51.100.0/24"), netip.MustParsePrefix("203.0.113.0/24"),
	netip.MustParsePrefix("240.0.0.0/4"),
	netip.MustParsePrefix("2001::/23"), netip.MustParsePrefix("2001:db8::/32"),
	netip.MustParsePrefix("2002::/16"), netip.MustParsePrefix("3fff::/20"),
}

var globalIPv6 = netip.MustParsePrefix("2000::/3")

func Publica(ip netip.Addr) bool {
	if ip.Zone() != "" {
		return false
	}
	ip = ip.Unmap()
	if !ip.IsGlobalUnicast() || ip.IsPrivate() || seguridad.ClasificarRed(ip) != seguridad.RedInternet ||
		(ip.Is6() && !globalIPv6.Contains(ip)) {
		return false
	}
	for _, prefijo := range reservadas {
		if prefijo.Contains(ip) {
			return false
		}
	}
	return true
}

func (m *Motor) habilitada(f fuente) bool { return f == rdap || f == ripe || m.claves[f] != "" }

func (m *Motor) Ver(ip netip.Addr) Ficha {
	if m == nil || !Publica(ip) {
		return Ficha{}
	}
	ip = ip.Unmap()
	ahora := m.reloj()
	m.mu.Lock()
	defer m.mu.Unlock()
	datos := m.memoria.IPs[ip].Datos
	if !ahora.Before(datos[ip2location].Hasta) {
		datos[ip2location] = Resultado{}
	}
	var ficha Ficha
	for f, nombre := range nombres {
		f := fuente(f)
		v := Fuente{Nombre: nombre, Resultado: datos[f]}
		switch {
		case !m.habilitada(f):
			v.Resultado = Resultado{Estado: sinClave}
		case m.pendientes[tarea{ip, f}]:
			v.Resultado = Resultado{Estado: pendiente}
			ficha.Pendiente = true
		default:
			v.Vencido = !v.Consultado.IsZero() && !ahora.Before(v.Hasta)
			pausa := m.pausa(f, ahora)
			if v.Estado == "" || v.Vencido {
				ficha.PuedeConsultar = ficha.PuedeConsultar || pausa.Estado == ""
			}
			if v.Estado == "" {
				v.Resultado = pausa
				if v.Estado == "" {
					v.Estado = "Sin consultar"
				}
			}
		}
		ficha.Fuentes = append(ficha.Fuentes, v)
	}
	return ficha
}

func (m *Motor) pausa(f fuente, ahora time.Time) Resultado {
	p := m.memoria.Pausa[f]
	if ahora.Before(p.Hasta) {
		return p
	}
	tiempos := m.memoria.Intentos[f]
	if len(tiempos) >= cuotas[f] {
		hasta := tiempos[len(tiempos)-cuotas[f]].Add(24 * time.Hour)
		if ahora.Before(hasta) {
			return Resultado{Estado: cuota, Hasta: hasta}
		}
	}
	return Resultado{}
}

// Solicitar deduplica por dirección y fuente. El observador solo usa
// AbuseIPDB y RDAP. Las demás fuentes se consultan al abrir la ficha y pedirlas.
func (m *Motor) Solicitar(ip netip.Addr, manual bool) bool {
	if m == nil || !Publica(ip) {
		return false
	}
	ip = ip.Unmap()
	ahora := m.reloj()
	m.mu.Lock()
	defer m.mu.Unlock()
	datos := m.memoria.IPs[ip].Datos
	encolada := false
	for f := abuso; f < totalFuentes; f++ {
		t := tarea{ip, f}
		if !m.habilitada(f) || (!manual && f != abuso && f != rdap) || m.pendientes[t] ||
			ahora.Before(datos[f].Hasta) || m.pausa(f, ahora).Estado != "" {
			continue
		}
		select {
		case m.cola <- t:
			m.pendientes[t] = true
			encolada = true
		default:
			return encolada
		}
	}
	return encolada
}

func (m *Motor) Atender(ctx context.Context) {
	if m == nil {
		return
	}
	vencimientos := time.NewTicker(time.Hour)
	defer vencimientos.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-vencimientos.C:
			m.purgarIP2Location()
		case t := <-m.cola:
			if ctx.Err() != nil {
				return
			}
			m.atender(ctx, t)
		}
	}
}

func (m *Motor) purgarIP2Location() {
	ahora := m.reloj()
	m.mu.Lock()
	defer m.mu.Unlock()
	for ip, e := range m.memoria.IPs {
		hasta := e.Datos[ip2location].Hasta
		if !hasta.IsZero() && !ahora.Before(hasta) {
			e.Datos[ip2location] = Resultado{}
			m.memoria.IPs[ip] = e
		}
	}
}

func (m *Motor) atender(ctx context.Context, t tarea) {
	ahora := m.reloj()
	m.mu.Lock()
	if m.pausa(t.fuente, ahora).Estado != "" {
		delete(m.pendientes, t)
		m.mu.Unlock()
		return
	}
	vigentes := slices.DeleteFunc(m.memoria.Intentos[t.fuente], func(hora time.Time) bool {
		return !ahora.Before(hora.Add(24 * time.Hour))
	})
	m.memoria.Intentos[t.fuente] = append(vigentes, ahora)
	m.mu.Unlock()

	// Persistir el intento antes de salir a Internet evita recuperar cuota con
	// reinicios. El escritor es esta goroutine y guarda sin retener el mutex.
	r := Resultado{Estado: fallo, Hasta: ahora.Add(10 * time.Minute)}
	var espera Resultado
	if m.persistir() {
		r, espera = m.consultar(ctx, t, ahora)
	}
	r.Consultado = m.reloj()
	m.mu.Lock()
	e, conocida := m.memoria.IPs[t.ip]
	if !conocida && len(m.memoria.IPs) >= topeCache {
		var masVieja netip.Addr
		var fecha time.Time
		for ip, entrada := range m.memoria.IPs {
			if !masVieja.IsValid() || entrada.Ultima.Before(fecha) {
				masVieja, fecha = ip, entrada.Ultima
			}
		}
		delete(m.memoria.IPs, masVieja)
	}
	e.Datos[t.fuente] = r
	e.Ultima = r.Consultado
	m.memoria.IPs[t.ip] = e
	if espera.Estado != "" {
		m.memoria.Pausa[t.fuente] = espera
	}
	delete(m.pendientes, t)
	m.mu.Unlock()
	m.persistir()
}

func (m *Motor) consultar(ctx context.Context, t tarea, ahora time.Time) (r Resultado, pausa Resultado) {
	var err error
	switch t.fuente {
	case abuso:
		r, err = consultarAbuso(ctx, m.cliente, m.claves[abuso], t.ip)
	case rdap:
		familia := 0
		if t.ip.Is6() {
			familia = 1
		}
		r, err = m.directorio[familia].consultar(ctx, m.cliente, t.ip, ahora)
	case historial:
		r, err = consultarHistorial(ctx, m.cliente, m.claves[historial], t.ip)
	case ripe:
		r, err = consultarRIPEstat(ctx, m.cliente, t.ip)
	case shodan:
		r, err = consultarShodan(ctx, m.cliente, m.claves[shodan], t.ip)
	case ip2location:
		r, err = consultarIP2Location(ctx, m.cliente, m.claves[ip2location], t.ip)
	}
	if err == nil {
		r.Hasta = ahora.Add(24 * time.Hour)
		if r.Estado == SinDatos {
			r.Hasta = ahora.Add(6 * time.Hour)
		}
		return r, pausa
	}
	var api errorHTTP
	if errors.As(err, &api) {
		switch api.codigo {
		case http.StatusNotFound:
			if t.fuente == rdap || t.fuente == shodan {
				return Resultado{Estado: SinDatos, Texto: "Sin registro para la dirección", Hasta: ahora.Add(6 * time.Hour)}, pausa
			}
		case http.StatusUnauthorized, http.StatusForbidden:
			if m.claves[t.fuente] != "" {
				r = Resultado{Estado: "Acceso rechazado por el proveedor", Hasta: ahora.Add(time.Hour)}
				return r, r
			}
		case http.StatusTooManyRequests:
			r = Resultado{Estado: cuota, Hasta: api.hasta(ahora)}
			return r, r
		}
	}
	return Resultado{Estado: fallo, Hasta: ahora.Add(10 * time.Minute)}, pausa
}

func (m *Motor) cargar() error {
	f, err := os.Open(m.ruta)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	defer f.Close()
	const tope = 4 << 20
	b, err := io.ReadAll(io.LimitReader(f, tope+1))
	if err != nil {
		return err
	}
	if len(b) > tope {
		return errors.New("la caché de inteligencia supera su límite")
	}
	if err := json.Unmarshal(b, &m.memoria); err != nil {
		return err
	}
	if m.memoria.IPs == nil || len(m.memoria.IPs) > topeCache {
		return errors.New("caché de inteligencia inválida")
	}
	return nil
}

func (m *Motor) persistir() bool {
	if err := m.guardar(); err != nil {
		if m.alFallar != nil {
			m.alFallar(err)
		}
		return false
	}
	return true
}

func (m *Motor) guardar() error {
	return atomico.Escribir(m.ruta, ".inteligencia-*", func(w io.Writer) error {
		return json.NewEncoder(w).Encode(m.memoria)
	})
}
