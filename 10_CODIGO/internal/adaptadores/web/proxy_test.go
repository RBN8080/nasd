package web

import (
	"bufio"
	"bytes"
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"strings"
	"sync"
	"testing"
	"time"
)

// LA LÍNEA, CAMPO A CAMPO, contra §2.1 de la especificación de HAProxy.
func TestAnalizarLineaProxy(t *testing.T) {
	seisFs := "ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff"
	for _, caso := range []struct {
		nombre string
		linea  string
		espera string // vacío = debe rechazarse
	}{
		{"TCP4", "PROXY TCP4 203.0.113.7 198.51.100.1 50000 443\r\n", "203.0.113.7:50000"},
		{"TCP6", "PROXY TCP6 2001:db8::7 2001:db8::1 50000 443\r\n", "[2001:db8::7]:50000"},
		{"puerto cero", "PROXY TCP4 203.0.113.7 198.51.100.1 0 443\r\n", "203.0.113.7:0"},
		{"la TCP6 más larga, 104 bytes", "PROXY TCP6 " + seisFs + " " + seisFs + " 65535 65535\r\n", "[" + seisFs + "]:65535"},

		{"UNKNOWN corta", "PROXY UNKNOWN\r\n", ""},
		{"UNKNOWN larga", "PROXY UNKNOWN " + seisFs + " " + seisFs + " 65535 65535\r\n", ""},
		{"LF sin CR", "PROXY TCP4 203.0.113.7 198.51.100.1 50000 443\n", ""},
		{"CR suelto dentro", "PROXY TCP4 203.0.113.7\r 198.51.100.1 50000 443\r\n", ""},
		{"dos espacios", "PROXY  TCP4 203.0.113.7 198.51.100.1 50000 443\r\n", ""},
		{"espacio antes del CRLF", "PROXY TCP4 203.0.113.7 198.51.100.1 50000 443 \r\n", ""},
		{"minúsculas", "proxy TCP4 203.0.113.7 198.51.100.1 50000 443\r\n", ""},
		{"familia inventada", "PROXY TCP5 203.0.113.7 198.51.100.1 50000 443\r\n", ""},
		{"falta un campo", "PROXY TCP4 203.0.113.7 198.51.100.1 50000\r\n", ""},
		{"TCP4 con IPv6", "PROXY TCP4 2001:db8::7 198.51.100.1 50000 443\r\n", ""},
		{"TCP6 con IPv4", "PROXY TCP6 203.0.113.7 2001:db8::1 50000 443\r\n", ""},
		{"TCP6 con ::ffff:", "PROXY TCP6 ::ffff:203.0.113.7 2001:db8::1 50000 443\r\n", ""},
		{"TCP6 con zona", "PROXY TCP6 fe80::7%eth0 2001:db8::1 50000 443\r\n", ""},
		{"destino de otra familia", "PROXY TCP4 203.0.113.7 2001:db8::1 50000 443\r\n", ""},
		{"cero a la izquierda en la IPv4", "PROXY TCP4 203.0.113.07 198.51.100.1 50000 443\r\n", ""},
		{"cero a la izquierda en el puerto", "PROXY TCP4 203.0.113.7 198.51.100.1 050000 443\r\n", ""},
		{"puerto fuera de rango", "PROXY TCP4 203.0.113.7 198.51.100.1 65536 443\r\n", ""},
		{"puerto con signo", "PROXY TCP4 203.0.113.7 198.51.100.1 +5000 443\r\n", ""},
		{"no ASCII", "PROXY TCP4 203.0.113.7 198.51.100.1 50000 443\u00a0\r\n", ""},
		{"firma de la v2", "\r\n", ""},
		{"una petición HTTP", "GET / HTTP/1.1\r\n", ""},
	} {
		t.Run(caso.nombre, func(t *testing.T) {
			origen, err := analizarLineaProxy([]byte(caso.linea))
			if caso.espera == "" {
				if err == nil {
					t.Fatalf("se aceptó %q con origen %s", caso.linea, origen)
				}
				return
			}
			if err != nil {
				t.Fatalf("se rechazó %q: %v", caso.linea, err)
			}
			if origen.String() != caso.espera {
				t.Fatalf("origen %s; se esperaba %s", origen, caso.espera)
			}
		})
	}
}

// leerDePipe escribe lo dado en un extremo de un net.Pipe y lee la cabecera
// en el otro, como lo haría la goroutine de la conexión.
func leerDePipe(t *testing.T, datos string, plazo time.Duration) (*conexionProxy, net.Conn, error) {
	t.Helper()
	nodo, vps := net.Pipe()
	t.Cleanup(func() { nodo.Close(); vps.Close() })
	if datos != "" {
		go func() { _, _ = io.WriteString(vps, datos) }()
	}
	pc, err := leerCabeceraProxy(nodo, plazo)
	return pc, vps, err
}

// LO QUE VIENE DETRÁS DE LA LÍNEA SE ENTREGA INTACTO: nginx manda la línea y
// el saludo TLS juntos, y una sola lectura se lleva parte de los dos.
func TestLaCabeceraDejaIntactoLoQueVieneDetras(t *testing.T) {
	detras := strings.Repeat("saludo TLS ", 40) // más largo que el lector de 107
	pc, _, err := leerDePipe(t, "PROXY TCP4 203.0.113.7 198.51.100.1 50000 443\r\n"+detras, time.Second)
	if err != nil {
		t.Fatalf("leerCabeceraProxy: %v", err)
	}
	if got := pc.RemoteAddr().String(); got != "203.0.113.7:50000" {
		t.Fatalf("RemoteAddr = %s; se esperaba el origen de la línea", got)
	}
	leido := make([]byte, len(detras))
	if _, err := io.ReadFull(pc, leido); err != nil {
		t.Fatalf("leer lo que seguía: %v", err)
	}
	if string(leido) != detras {
		t.Fatalf("lo que seguía a la línea llegó alterado: %q", leido)
	}
}

func TestLaCabeceraSinCRLFEnSusPrimeros107BytesSeRechaza(t *testing.T) {
	_, _, err := leerDePipe(t, "PROXY TCP4 "+strings.Repeat("9", 200), time.Second)
	if err == nil || !strings.Contains(err.Error(), "107") {
		t.Fatalf("una línea de más de 107 bytes no se rechazó por larga: %v", err)
	}
}

func TestLaCabeceraQueNoLlegaVenceSuPlazo(t *testing.T) {
	inicio := time.Now()
	_, _, err := leerDePipe(t, "", 50*time.Millisecond)
	var red net.Error
	if !errors.As(err, &red) || !red.Timeout() {
		t.Fatalf("se esperaba un plazo vencido; llegó: %v", err)
	}
	if time.Since(inicio) > time.Second {
		t.Fatalf("el plazo de 50 ms tardó %s", time.Since(inicio))
	}
}

// MÍNIMO PRIVILEGIO: ni el proxy de confianza puede presentar a alguien como
// de casa, del túnel o del propio nodo. Abriría soloDesdeDentro y la puerta.
func TestElProxyNoPuedePresentarANadieComoDeCasa(t *testing.T) {
	for _, origen := range []string{"192.168.1.18", "10.77.0.2", "127.0.0.1"} {
		linea := fmt.Sprintf("PROXY TCP4 %s 198.51.100.1 50000 443\r\n", origen)
		if _, _, err := leerDePipe(t, linea, time.Second); err == nil {
			t.Errorf("se aceptó %s como origen llegado por el proxy", origen)
		}
	}
}

// oyenteDePrueba abre un listener tcp6 en ::1, como el del 443, y lo envuelve.
func oyenteDePrueba(t *testing.T, confiable string, plazo time.Duration) *oyenteProxy {
	t.Helper()
	ln, err := net.Listen("tcp6", "[::1]:0")
	if err != nil {
		t.Fatalf("abrir el listener de prueba: %v", err)
	}
	o := nuevoOyenteProxy(ln, []netip.Addr{netip.MustParseAddr(confiable)}, plazo,
		slog.New(slog.NewJSONHandler(io.Discard, nil)))
	t.Cleanup(func() { o.Close() })
	return o
}

func conectar(t *testing.T, o net.Listener, datos string) net.Conn {
	t.Helper()
	c, err := net.DialTimeout("tcp6", o.Addr().String(), 2*time.Second)
	if err != nil {
		t.Fatalf("conectar: %v", err)
	}
	t.Cleanup(func() { c.Close() })
	if datos != "" {
		if _, err := io.WriteString(c, datos); err != nil {
			t.Fatalf("escribir: %v", err)
		}
	}
	return c
}

// aceptarEn devuelve las conexiones que vaya entregando Accept.
func aceptarEn(o net.Listener) <-chan net.Conn {
	entregadas := make(chan net.Conn, 4)
	go func() {
		for {
			c, err := o.Accept()
			if err != nil {
				return
			}
			entregadas <- c
		}
	}()
	return entregadas
}

func TestElOrigenConfiableEntraConSuOrigenReal(t *testing.T) {
	o := oyenteDePrueba(t, "::1", time.Second)
	entregadas := aceptarEn(o)
	conectar(t, o, "PROXY TCP4 203.0.113.7 198.51.100.1 50000 443\r\nhola")

	select {
	case c := <-entregadas:
		defer c.Close()
		if got := c.RemoteAddr().String(); got != "203.0.113.7:50000" {
			t.Fatalf("RemoteAddr = %s; se esperaba el origen de la línea", got)
		}
		leido := make([]byte, 4)
		if _, err := io.ReadFull(c, leido); err != nil || string(leido) != "hola" {
			t.Fatalf("tras la línea se leyó %q (%v)", leido, err)
		}
		if !porProxy(httptest.NewRequest(http.MethodGet, "/", nil).WithContext(marcarVia(context.Background(), c))) {
			t.Error("la conexión resuelta no quedó marcada como llegada por el proxy")
		}
	case <-time.After(2 * time.Second):
		t.Fatal("Accept no entregó la conexión del proxy")
	}
}

// esperarCierre comprueba que el nodo cuelga sin contestar y que Accept no
// entregó nada a Serve.
func esperarCierre(t *testing.T, c net.Conn, entregadas <-chan net.Conn) {
	t.Helper()
	_ = c.SetReadDeadline(time.Now().Add(3 * time.Second))
	n, err := c.Read(make([]byte, 64))
	if err == nil {
		t.Fatalf("el nodo contestó %d bytes; tenía que cerrar", n)
	}
	var red net.Error
	if errors.As(err, &red) && red.Timeout() {
		t.Fatal("la conexión siguió abierta; tenía que cerrarse")
	}
	select {
	case e := <-entregadas:
		t.Fatalf("Accept entregó una conexión que debía cerrarse (RemoteAddr %s)", e.RemoteAddr())
	case <-time.After(100 * time.Millisecond):
	}
}

// §2: al origen de confianza se le EXIGE la línea. Sin ella no se adivina.
func TestElOrigenConfiableSinCabeceraSeCierra(t *testing.T) {
	o := oyenteDePrueba(t, "::1", time.Second)
	entregadas := aceptarEn(o)
	c := conectar(t, o, "GET / HTTP/1.1\r\nHost: nas\r\n\r\n")
	esperarCierre(t, c, entregadas)
}

func TestElOrigenConfiableCalladoSeCierraAlVencerElPlazo(t *testing.T) {
	o := oyenteDePrueba(t, "::1", 100*time.Millisecond)
	entregadas := aceptarEn(o)
	c := conectar(t, o, "")
	esperarCierre(t, c, entregadas)
}

func TestElOrigenConfiableConUNKNOWNSeCierra(t *testing.T) {
	o := oyenteDePrueba(t, "::1", time.Second)
	entregadas := aceptarEn(o)
	c := conectar(t, o, "PROXY UNKNOWN\r\n")
	esperarCierre(t, c, entregadas)
}

// LA SUPLANTACIÓN QUE ESTO NO PUEDE PERMITIR (CWE-290, CWE-348): quien no está
// en la lista manda «PROXY …» y no pasa nada. Son datos, y llegan tal cual.
func TestUnOrigenNoConfiableQueMandaPROXYSoloMandaDatos(t *testing.T) {
	o := oyenteDePrueba(t, "2001:db8::53", time.Second)
	entregadas := aceptarEn(o)
	linea := "PROXY TCP4 192.168.1.18 198.51.100.1 50000 443\r\n"
	conectar(t, o, linea)

	select {
	case c := <-entregadas:
		defer c.Close()
		ap, err := netip.ParseAddrPort(c.RemoteAddr().String())
		if err != nil || ap.Addr() != netip.MustParseAddr("::1") {
			t.Fatalf("RemoteAddr = %s; tenía que ser el socket, ::1", c.RemoteAddr())
		}
		leido := make([]byte, len(linea))
		if _, err := io.ReadFull(c, leido); err != nil || string(leido) != linea {
			t.Fatalf("la línea no llegó como datos: %q (%v)", leido, err)
		}
		if porProxy(httptest.NewRequest(http.MethodGet, "/", nil).WithContext(marcarVia(context.Background(), c))) {
			t.Error("una conexión directa quedó marcada como llegada por el proxy")
		}
	case <-time.After(2 * time.Second):
		t.Fatal("Accept no entregó la conexión directa")
	}
}

// EL BUCLE DE ACEPTACIÓN NO ESPERA A NADIE: una conexión del proxy que no
// manda su línea no frena a la siguiente.
func TestUnaCabeceraLentaNoFrenaElAccept(t *testing.T) {
	o := oyenteDePrueba(t, "::1", 3*time.Second)
	entregadas := aceptarEn(o)
	conectar(t, o, "") // callada: su plazo vence dentro de 3 s
	time.Sleep(50 * time.Millisecond)
	conectar(t, o, "PROXY TCP4 203.0.113.8 198.51.100.1 50001 443\r\n")

	select {
	case c := <-entregadas:
		defer c.Close()
		if got := c.RemoteAddr().String(); got != "203.0.113.8:50001" {
			t.Fatalf("se entregó %s; se esperaba la segunda conexión", got)
		}
	case <-time.After(time.Second):
		t.Fatal("la conexión callada frenó el Accept de la siguiente")
	}
}

func TestCerrarElOyenteDesbloqueaAccept(t *testing.T) {
	o := oyenteDePrueba(t, "::1", time.Second)
	fallo := make(chan error, 1)
	go func() {
		_, err := o.Accept()
		fallo <- err
	}()
	o.Close()
	select {
	case err := <-fallo:
		if !errors.Is(err, net.ErrClosed) {
			t.Fatalf("Accept tras Close devolvió %v; se esperaba net.ErrClosed", err)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("Accept siguió bloqueado tras Close")
	}
}

// --- La pila de producción entera: oyente, TLS y HTTPServer ---------------

// diarioSeguro recoge el registro de varias goroutines a la vez.
type diarioSeguro struct {
	mu  sync.Mutex
	buf bytes.Buffer
}

func (d *diarioSeguro) Write(p []byte) (int, error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.buf.Write(p)
}

func (d *diarioSeguro) String() string {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.buf.String()
}

// servirTrasProxy monta el 443 como en cmd/nasd: listener tcp6 envuelto,
// TLS en ServeTLS y el servidor de HTTPServer. Confía en ::1, que hace de VPS.
func servirTrasProxy(t *testing.T, s *Servidor) string {
	t.Helper()
	ln, err := net.Listen("tcp6", "[::1]:0")
	if err != nil {
		t.Fatalf("abrir el listener de prueba: %v", err)
	}
	cert, clave := generarPar(t, t.TempDir(), "nas.example")
	cargador, err := NuevoCargadorCert(cert, clave)
	if err != nil {
		t.Fatalf("NuevoCargadorCert: %v", err)
	}
	srv := s.HTTPServer("::1", 0)
	srv.TLSConfig = cargador.Config()
	go srv.ServeTLS(nuevoOyenteProxy(ln, []netip.Addr{netip.MustParseAddr("::1")}, time.Second, s.reg), "", "")
	t.Cleanup(func() { srv.Close() })
	return ln.Addr().String()
}

// porElVPS conecta como lo hace nginx: la línea PROXY v1 y, detrás, el
// saludo TLS del cliente.
func porElVPS(t *testing.T, direccion, origen string) *tls.Conn {
	t.Helper()
	c, err := net.DialTimeout("tcp6", direccion, 2*time.Second)
	if err != nil {
		t.Fatalf("conectar: %v", err)
	}
	if _, err := fmt.Fprintf(c, "PROXY TCP4 %s 198.51.100.1 50000 443\r\n", origen); err != nil {
		t.Fatalf("escribir la línea PROXY: %v", err)
	}
	// El certificado no es lo que se prueba: es autofirmado y sin SAN.
	tc := tls.Client(c, &tls.Config{InsecureSkipVerify: true})
	_ = tc.SetDeadline(time.Now().Add(5 * time.Second))
	t.Cleanup(func() { tc.Close() })
	return tc
}

func pedirPor(t *testing.T, c net.Conn, metodo, ruta, cuerpo string) (int, string) {
	t.Helper()
	r, err := http.NewRequest(metodo, "https://nas.example"+ruta, strings.NewReader(cuerpo))
	if err != nil {
		t.Fatal(err)
	}
	r.Header.Set("Accept", "text/html")
	if cuerpo != "" {
		r.Header.Set("Content-Type", tipoFormularioAcceso)
	}
	r.Close = true
	if err := r.Write(c); err != nil {
		t.Fatalf("%s %s: %v", metodo, ruta, err)
	}
	resp, err := http.ReadResponse(bufio.NewReader(c), r)
	if err != nil {
		t.Fatalf("leer la respuesta: %v", err)
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(resp.Body)
	return resp.StatusCode, string(b)
}

// EL LIMITADOR, EL ANILLO DE CONEXIONES, EL DE RECHAZOS Y EL DIARIO VEN AL
// CLIENTE, no al VPS. El socket es ::1 —el propio nodo—, así que si algo de
// esto mirara el socket se notaría aquí.
func TestTrasElProxyTodoVeElOrigenReal(t *testing.T) {
	s := servidorConAuth(t)
	diario := &diarioSeguro{}
	s.reg = slog.New(slog.NewJSONHandler(diario, nil))
	direccion := servirTrasProxy(t, s)
	const cliente = "203.0.113.7"

	estado, cuerpo := pedirPor(t, porElVPS(t, direccion, cliente), http.MethodPost, "/acceso", "usuario=juan&clave=no-es-esta")
	if estado != http.StatusUnauthorized {
		t.Fatalf("POST /acceso fallido -> %d; se esperaba 401", estado)
	}
	if !strings.Contains(cuerpo, accesoIngles.Fallido) {
		t.Errorf("el aviso de acceso fallido no salió en inglés:\n%s", cuerpo)
	}

	s.limitador.mu.Lock()
	_, limitado := s.limitador.fallidos[cliente]
	n := len(s.limitador.fallidos)
	s.limitador.mu.Unlock()
	if !limitado || n != 1 {
		t.Errorf("el limitador no contó el fallo a %s (cuenta %d orígenes)", cliente, n)
	}

	esperarA(t, func() bool { return len(s.conexiones.Desde(time.Time{})) == 1 }, "la conexión no se anotó")
	if c := s.conexiones.Desde(time.Time{})[0]; c.Origen != netip.MustParseAddr(cliente) {
		t.Errorf("el anillo de conexiones anotó %s; se esperaba %s", c.Origen, cliente)
	}

	esperarA(t, func() bool { return len(s.seguridad.Desde(time.Time{})) == 1 }, "el rechazo no se anotó")
	if e := s.seguridad.Desde(time.Time{})[0]; e.Origen != netip.MustParseAddr(cliente) || !e.Red.DeFuera() {
		t.Errorf("el rechazo se anotó desde %s (%v); se esperaba %s, de Internet", e.Origen, e.Red, cliente)
	}

	esperarA(t, func() bool { return strings.Contains(diario.String(), `"msg":"peticion"`) }, "la petición no llegó al diario")
	texto := diario.String()
	for _, debe := range []string{`"origen":"` + cliente + `"`, `"via":"proxy"`} {
		if !strings.Contains(texto, debe) {
			t.Errorf("el diario no dice %s:\n%s", debe, texto)
		}
	}
	if strings.Contains(texto, `"origen":"::1"`) {
		t.Errorf("el diario anotó el socket del VPS como origen:\n%s", texto)
	}
}

// LA PUERTA CIERRA AL APARTADO AUNQUE ENTRE POR EL VPS, y deja pasar al vecino
// que entra por el mismo VPS. Por el socket, ::1, la puerta ni miraría.
func TestLaPuertaCierraAlApartadoQueEntraPorElProxy(t *testing.T) {
	s := servidorConAuth(t)
	apartar(t, s, "203.0.113.7")
	direccion := servirTrasProxy(t, s)

	if err := porElVPS(t, direccion, "203.0.113.7").Handshake(); err == nil {
		t.Fatal("el apartado completó el saludo TLS entrando por el proxy")
	}
	estado, _ := pedirPor(t, porElVPS(t, direccion, "203.0.113.8"), http.MethodGet, "/acceso", "")
	if estado != http.StatusOK {
		t.Fatalf("otro origen por el mismo proxy -> %d; se esperaba 200", estado)
	}
}

// EL IDIOMA LO DECIDE LA VÍA: por el VPS, inglés.
func TestElAccesoPorElProxySaleEnIngles(t *testing.T) {
	s := servidorConAuth(t)
	direccion := servirTrasProxy(t, s)

	estado, cuerpo := pedirPor(t, porElVPS(t, direccion, "203.0.113.7"), http.MethodGet, "/acceso", "")
	if estado != http.StatusOK {
		t.Fatalf("GET /acceso por el proxy -> %d", estado)
	}
	for _, debe := range []string{`<html lang="en">`, "<title>Sign in</title>", ">Username", ">Password", ">Sign in</button>"} {
		if !strings.Contains(cuerpo, debe) {
			t.Errorf("falta %q en el acceso por el proxy:\n%s", debe, cuerpo)
		}
	}
	for _, sobra := range []string{"Contraseña", "Entrar", "NAS"} {
		if strings.Contains(cuerpo, sobra) {
			t.Errorf("sobra %q en el acceso por el proxy", sobra)
		}
	}
}

// Y TODO LO DEMÁS, EN ESPAÑOL, IPv4 incluida: la LAN y el túnel no son la vía
// del VPS aunque sean IPv4.
func TestElAccesoDirectoSigueEnEspanol(t *testing.T) {
	s := servidorConAuth(t)
	for _, remoto := range []string{"192.168.1.18:51000", "10.77.0.2:51000", "203.0.113.9:51000", "[2001:db8::9]:51000"} {
		r := httptest.NewRequest(http.MethodGet, "/acceso", nil)
		r.RemoteAddr = remoto
		r.Header.Set("Accept", "text/html")
		w := httptest.NewRecorder()
		s.Rutas().ServeHTTP(w, r)
		cuerpo := w.Body.String()
		for _, debe := range []string{`<html lang="es">`, "<title>Acceso</title>", ">Usuario", ">Contraseña", ">Entrar</button>"} {
			if !strings.Contains(cuerpo, debe) {
				t.Errorf("desde %s falta %q:\n%s", remoto, debe, cuerpo)
			}
		}
		if strings.Contains(cuerpo, "NAS") {
			t.Errorf("desde %s la pantalla de acceso sigue diciendo NAS", remoto)
		}
	}
}

// El enlace de cambio de usuario en los dos idiomas, con la inicial en su sitio.
func TestElCambioDeUsuarioEnLosDosIdiomas(t *testing.T) {
	s := servidorConAuth(t)
	for _, caso := range []struct {
		proxy bool
		texto string
	}{
		{false, "¿No eres J?, cambiar de usuario"},
		{true, "Not J? Switch user"},
	} {
		r := httptest.NewRequest(http.MethodGet, "/acceso", nil)
		r.AddCookie(&http.Cookie{Name: cookieUsuario, Value: "juan"})
		if caso.proxy {
			r = r.WithContext(context.WithValue(r.Context(), claveVia, true))
		}
		w := httptest.NewRecorder()
		s.Rutas().ServeHTTP(w, r)
		if !strings.Contains(w.Body.String(), caso.texto) {
			t.Errorf("falta %q:\n%s", caso.texto, w.Body.String())
		}
	}
}

// «Regresar» lleva a la portada de 08 en el mismo idioma de la pantalla.
func TestRegresarALaPortadaEnLosDosIdiomas(t *testing.T) {
	s := servidorConAuth(t)
	for _, caso := range []struct {
		proxy  bool
		enlace string
	}{
		{false, `<a class="salir" href="https://example.org/?lang=es">Regresar</a>`},
		{true, `<a class="salir" href="https://example.org/">Back</a>`},
	} {
		r := httptest.NewRequest(http.MethodGet, "/acceso", nil)
		if caso.proxy {
			r = r.WithContext(context.WithValue(r.Context(), claveVia, true))
		}
		w := httptest.NewRecorder()
		s.Rutas().ServeHTTP(w, r)
		if !strings.Contains(w.Body.String(), caso.enlace) {
			t.Errorf("falta %q:\n%s", caso.enlace, w.Body.String())
		}
	}
}
