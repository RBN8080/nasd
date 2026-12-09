package web

import (
	"bufio"
	"bytes"
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"net/http"
	"net/netip"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"

	"nasd/internal/seguridad"
)

// PROXY PROTOCOL v1 DESDE EL PROXY DE CONFIANZA — ADR-0115.
//
// El 443 del NAS no se alcanza por IPv4 (CGNAT, ADR-0044). El VPS de 06 lo
// ofrece en su IPv4: nginx `stream` lee el SNI con ssl_preread, reenvía la
// conexión SIN terminar TLS a [::]:443 de este nodo y le antepone una línea
// PROXY v1 con el origen real. Sin esa línea, todo el tráfico IPv4 llegaría
// desde la IPv6 del VPS: el limitador, la puerta, el panel y el diario verían
// una sola dirección, y apartarla dejaría fuera a todo IPv4.
//
// Especificación: W. Tarreau, «The PROXY protocol, versions 1 & 2» (HAProxy,
// revisión 2020/03/05), §2.1. Solo la versión 1, que es la única que emite
// nginx con `proxy_protocol on;` en el módulo stream. Nada de v2: no hay quien
// la mande.
//
// # LA REGLA DE CONFIANZA, QUE ES LA QUE IMPORTA
//
// La línea se decide por la dirección del SOCKET, nunca por el contenido: a
// un origen de la lista se le EXIGE (§2: «MUST not try to guess whether the
// protocol header is present or not»), y a cualquier otro jamás se le
// interpreta —si manda «PROXY …», son datos y fallarán como TLS—. Leerla de
// cualquiera dejaría a cualquiera elegir la IP con la que aparece en el panel
// (CWE-290, CWE-348). §5 de la especificación avala exactamente esto:
// aceptar la cabecera solo de fuentes conocidas.
//
// Lo que no cuadre exactamente con §2.1 cierra la conexión (§2.1: «must be
// discarded and cause the receiver to abort the connection»). También
// `UNKNOWN`, aunque §2.1 sugiera aceptarla con los datos del socket: aceptarla
// devolvería al panel la dirección del VPS, que es lo que esto existe para
// evitar, y nginx nunca la manda para un cliente TCP.
//
// # POR QUÉ LA CABECERA SE LEE ANTES DE Accept() Y NO AL PRIMER RemoteAddr()
//
// Lo natural sería leerla perezosamente, en la goroutine de la conexión, la
// primera vez que alguien pida RemoteAddr() o Read(). No sirve aquí. En
// net/http (Server.Serve, server.go de Go 1.26, líneas 3433-3464) el bucle de
// aceptación llama, ANTES de lanzar la goroutine de la conexión, a
// ConnContext y a ConnState(StateNew). Y ConnState es anotarConexion
// (seguridad.go), que pide c.RemoteAddr() para anotar la conexión y aplicar la
// puerta. Leer perezosamente dejaba dos salidas, las dos malas:
//
//   - bloquear en RemoteAddr(): una conexión lenta del VPS pararía el Accept de
//     TODO el 443, IPv6 directo incluido, hasta 5 s por conexión;
//   - no bloquear: StateNew vería la IP del VPS, y la puerta y el anillo de
//     conexiones trabajarían sobre una dirección que no es la del cliente.
//
// Así que cada conexión de confianza se resuelve en SU PROPIA goroutine y
// Accept() solo entrega conexiones cuyo RemoteAddr() ya es el definitivo. Las
// demás pasan sin espera. Serve, ConnState, ConnContext, r.RemoteAddr y todo
// lo que cuelga de ellos no cambian: ven el origen real sin saber que existe
// un proxy.

const (
	// largoMaximoProxy — §2.1: la línea más larga posible, «PROXY UNKNOWN»
	// con dos IPv6 completas, mide 107 bytes con el CRLF. Si el CRLF no
	// aparece en esos 107, la línea es inválida.
	largoMaximoProxy = 107

	// plazoCabeceraProxy — §2 permite un plazo corto y abortar al vencer.
	// nginx escribe la línea nada más conectar con el NAS, junto al saludo TLS
	// que ya leyó para ver el SNI: llega en el primer segmento. Los 5 s solo
	// cubren una red lenta, y vencidos se cierra sin entregar nada.
	plazoCabeceraProxy = 5 * time.Second
)

// ConProxyConfiable envuelve el listener del 443 para que las conexiones que
// vienen de una dirección de confianza exijan y consuman su línea PROXY v1.
// Con la lista vacía no se llama (cmd/nasd): el listener queda como siempre.
func ConProxyConfiable(ln net.Listener, confiables []netip.Addr, reg *slog.Logger) net.Listener {
	return nuevoOyenteProxy(ln, confiables, plazoCabeceraProxy, reg)
}

func nuevoOyenteProxy(ln net.Listener, confiables []netip.Addr, plazo time.Duration, reg *slog.Logger) *oyenteProxy {
	o := &oyenteProxy{
		Listener:   ln,
		confiables: confiables,
		plazo:      plazo,
		reg:        reg,
		listas:     make(chan net.Conn),
		fallos:     make(chan error),
		cerrado:    make(chan struct{}),
	}
	go o.aceptar()
	return o
}

type oyenteProxy struct {
	net.Listener
	confiables []netip.Addr
	plazo      time.Duration
	reg        *slog.Logger

	// listas lleva a Accept() las conexiones ya resueltas; fallos, los errores
	// del Accept de debajo, para que Serve aplique su propia espera ante los
	// temporales igual que sin envoltorio. Sin búfer: el bucle de abajo no se
	// adelanta a Serve, y la cola de espera sigue siendo la del núcleo.
	listas  chan net.Conn
	fallos  chan error
	cerrado chan struct{}
	cerrar  sync.Once
}

func (o *oyenteProxy) Accept() (net.Conn, error) {
	select {
	case c := <-o.listas:
		return c, nil
	case err := <-o.fallos:
		return nil, err
	case <-o.cerrado:
		return nil, net.ErrClosed
	}
}

func (o *oyenteProxy) Close() error {
	o.cerrar.Do(func() { close(o.cerrado) })
	return o.Listener.Close()
}

// aceptar es el único que llama al Accept de debajo. No lee nada: decide por
// la dirección del socket y, si hay que leer, lo delega a otra goroutine.
func (o *oyenteProxy) aceptar() {
	for {
		c, err := o.Listener.Accept()
		if err != nil {
			select {
			case o.fallos <- err:
			case <-o.cerrado:
				return
			}
			if errors.Is(err, net.ErrClosed) {
				return
			}
			continue
		}
		if !o.deConfianza(c) {
			o.entregar(c)
			continue
		}
		go o.resolver(c)
	}
}

func (o *oyenteProxy) deConfianza(c net.Conn) bool {
	ta, ok := c.RemoteAddr().(*net.TCPAddr)
	if !ok {
		return false
	}
	return slices.Contains(o.confiables, ta.AddrPort().Addr().Unmap())
}

func (o *oyenteProxy) resolver(c net.Conn) {
	pc, err := leerCabeceraProxy(c, o.plazo)
	if err != nil {
		// Solo puede escribir aquí el proxy de confianza, así que no es
		// ruido de Internet: es un VPS mal configurado o que dejó de hablar
		// PROXY, y cada línea lo dice.
		o.reg.Warn("conexión del proxy de confianza sin línea PROXY v1 válida: se cierra",
			"proxy", c.RemoteAddr().String(), "error", err.Error())
		_ = c.Close()
		return
	}
	o.entregar(pc)
}

func (o *oyenteProxy) entregar(c net.Conn) {
	select {
	case o.listas <- c:
	case <-o.cerrado:
		_ = c.Close()
	}
}

// leerCabeceraProxy consume la línea PROXY v1 y devuelve la conexión con el
// origen real. Lo que viniera detrás en la misma lectura —el saludo TLS— queda
// en el lector y se entrega intacto en el primer Read.
func leerCabeceraProxy(c net.Conn, plazo time.Duration) (*conexionProxy, error) {
	if err := c.SetReadDeadline(time.Now().Add(plazo)); err != nil {
		return nil, err
	}
	lector := bufio.NewReaderSize(c, largoMaximoProxy)
	linea, err := lector.ReadSlice('\n')
	if errors.Is(err, bufio.ErrBufferFull) {
		return nil, fmt.Errorf("sin CRLF en los primeros %d bytes", largoMaximoProxy)
	}
	if err != nil {
		return nil, fmt.Errorf("leer la línea PROXY: %w", err)
	}
	origen, err := analizarLineaProxy(linea)
	if err != nil {
		return nil, err
	}
	// MÍNIMO PRIVILEGIO (Saltzer y Schroeder, 1975): todo lo que entra por el
	// VPS viene de Internet. Un origen de casa o del túnel abriría las rutas
	// de soloDesdeDentro y saltaría la puerta, así que ni el VPS puede
	// presentarlo. ClasificarRed falla cerrado: lo que no reconoce es Internet.
	if !seguridad.ClasificarRed(origen.Addr()).DeFuera() {
		return nil, fmt.Errorf("origen %s fuera de Internet: el proxy no puede presentar a nadie como de casa", origen.Addr())
	}
	// El plazo de la línea no sigue vivo: a partir de aquí mandan los de
	// net/http (saludo TLS, cabeceras, ADR-0026).
	if err := c.SetReadDeadline(time.Time{}); err != nil {
		return nil, err
	}
	return &conexionProxy{Conn: c, origen: net.TCPAddrFromAddrPort(origen), lector: lector}, nil
}

// analizarLineaProxy valida la línea entera contra §2.1 y devuelve el origen:
//
//	PROXY TCP4|TCP6 <origen> <destino> <puerto origen> <puerto destino>\r\n
//
// Un solo espacio entre campos, CRLF y no un LF suelto, sin ceros a la
// izquierda, y cada dirección de la familia anunciada. El destino es la IPv4
// del VPS: se valida, pero no se usa.
func analizarLineaProxy(linea []byte) (netip.AddrPort, error) {
	cuerpo, ok := bytes.CutSuffix(linea, []byte("\r\n"))
	if !ok {
		return netip.AddrPort{}, errors.New("la línea no termina en CRLF")
	}
	campos := strings.Split(string(cuerpo), " ")
	if len(campos) < 2 || campos[0] != "PROXY" {
		return netip.AddrPort{}, errors.New("no empieza por «PROXY »")
	}
	familia := campos[1]
	switch familia {
	case "TCP4", "TCP6":
	case "UNKNOWN":
		return netip.AddrPort{}, errors.New("familia UNKNOWN: no trae origen")
	default:
		return netip.AddrPort{}, errors.New("familia desconocida")
	}
	if len(campos) != 6 {
		return netip.AddrPort{}, errors.New("se esperaban seis campos separados por un solo espacio")
	}
	origen, err := direccionProxy(familia, campos[2])
	if err != nil {
		return netip.AddrPort{}, fmt.Errorf("origen: %w", err)
	}
	if _, err := direccionProxy(familia, campos[3]); err != nil {
		return netip.AddrPort{}, fmt.Errorf("destino: %w", err)
	}
	puerto, err := puertoProxy(campos[4])
	if err != nil {
		return netip.AddrPort{}, fmt.Errorf("puerto de origen: %w", err)
	}
	if _, err := puertoProxy(campos[5]); err != nil {
		return netip.AddrPort{}, fmt.Errorf("puerto de destino: %w", err)
	}
	return netip.AddrPortFrom(origen, puerto), nil
}

// direccionProxy lee una dirección de la familia anunciada. netip ya rechaza
// los ceros a la izquierda en IPv4, que §2.1 prohíbe para no confundirlos con
// octal. En TCP6 §2.1 pide grupos hexadecimales: ni la forma con puntos ni
// una zona.
func direccionProxy(familia, s string) (netip.Addr, error) {
	if familia == "TCP6" && strings.ContainsAny(s, ".%") {
		return netip.Addr{}, fmt.Errorf("%q no es IPv6 en hexadecimal", s)
	}
	ip, err := netip.ParseAddr(s)
	if err != nil {
		return netip.Addr{}, err
	}
	if (familia == "TCP4") != ip.Is4() {
		return netip.Addr{}, fmt.Errorf("%q no es de la familia %s", s, familia)
	}
	return ip, nil
}

func puertoProxy(s string) (uint16, error) {
	if len(s) > 1 && s[0] == '0' {
		return 0, fmt.Errorf("%q lleva ceros a la izquierda", s)
	}
	n, err := strconv.ParseUint(s, 10, 16)
	if err != nil {
		return 0, err
	}
	return uint16(n), nil
}

// conexionProxy es una conexión del VPS ya resuelta: RemoteAddr() es el
// cliente real y Read() empieza por lo que siguió a la línea PROXY.
type conexionProxy struct {
	net.Conn
	origen *net.TCPAddr
	lector *bufio.Reader
}

func (c *conexionProxy) Read(p []byte) (int, error) { return c.lector.Read(p) }

func (c *conexionProxy) RemoteAddr() net.Addr { return c.origen }

// LA VÍA, para lo que depende de por dónde entró la conexión y no de la
// dirección: la pantalla de acceso sale en inglés si llegó por el VPS. Se
// decide por la vía y no por ip.Is4(), porque la LAN (192.168.1.38:80) y el
// túnel (10.77.0.x) también son IPv4 y siguen en español.
//
// Es el ConnContext de HTTPServer. Corre en el bucle de aceptación, así que
// solo mira el tipo de la conexión: no lee nada ni pide RemoteAddr().
type claveDeVia struct{}

var claveVia claveDeVia

func marcarVia(ctx context.Context, c net.Conn) context.Context {
	if t, ok := c.(*tls.Conn); ok {
		c = t.NetConn()
	}
	if _, ok := c.(*conexionProxy); ok {
		return context.WithValue(ctx, claveVia, true)
	}
	return ctx
}

// porProxy dice si la petición llegó por el proxy de confianza.
func porProxy(r *http.Request) bool {
	v, _ := r.Context().Value(claveVia).(bool)
	return v
}
