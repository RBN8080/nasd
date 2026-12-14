package seguridad

import (
	"net/netip"
	"path/filepath"
	"testing"
	"time"
)

// conInfraestructura fija el relé y las sondas para una prueba y deja el
// estado del paquete como estaba al terminar.
func conInfraestructura(t *testing.T, rele, sondas []string) {
	t.Helper()
	viejoRele, viejasSondas := intermediarios, sondasPropias
	t.Cleanup(func() { intermediarios, sondasPropias = viejoRele, viejasSondas })
	var r, s []netip.Addr
	for _, x := range rele {
		r = append(r, netip.MustParseAddr(x))
	}
	for _, x := range sondas {
		s = append(s, netip.MustParseAddr(x))
	}
	ConfigurarInfraestructura(r, s)
}

const (
	releDePrueba  = "2001:db8:6::b811"
	sondaDePrueba = "198.51.100.165"
)

// ADR-0122: el SYN del relé no es un toque de un tercero —su conexión ya
// consta con el origen real—, y la forma larga que escribe nas-sensor casa
// igual que la corta.
func TestElReleNoCuentaComoToqueDeFuera(t *testing.T) {
	AprenderRedesPropias(nil)
	conInfraestructura(t, []string{releDePrueba}, nil)
	ahora := time.Now().UTC().Truncate(time.Second)
	viejo := ahora.Add(-48 * time.Hour).Format(time.RFC3339)
	f := ahora.Format(time.RFC3339)
	ruta := archivoDeToques(t,
		viejo+" 2001:db8:6:0:0:0:0:b811 443 syn", // el relé, en la forma larga del sensor
		f+" 2001:db8:6::b811 443 syn",
		f+" 203.0.113.7 23 syn",
	)
	h, err := LeerToques(ruta, time.Time{})
	if err != nil {
		t.Fatalf("LeerToques: %v", err)
	}
	if len(h.Toques) != 1 || h.Toques[0].Origen.String() != "203.0.113.7" {
		t.Fatalf("toques de fuera = %v; solo debía quedar 203.0.113.7", h.Toques)
	}
	if h.DelRele != 2 {
		t.Errorf("DelRele = %d; se esperaban 2", h.DelRele)
	}
	// La profundidad del registro de Internet no la marca el relé.
	if !h.Desde.Equal(ahora) {
		t.Errorf("Desde = %v; se esperaba %v (el toque del relé de hace 48 h no cuenta)", h.Desde, ahora)
	}
	if conVentana, _ := LeerToques(ruta, ahora.Add(-time.Hour)); conVentana.DelRele != 1 {
		t.Errorf("con ventana de 1 h, DelRele = %d; se esperaba 1", conVentana.DelRele)
	}
}

// La sonda propia no entra en el anillo de conexiones, ni al anotar ni al
// releer lo que guardó una versión anterior.
func TestLaSondaPropiaNoEsUnaConexionDeFuera(t *testing.T) {
	ruta := filepath.Join(t.TempDir(), "conexiones")
	momento := time.Now().Add(-time.Minute).Truncate(time.Second)

	c, err := CargarConexiones(ruta)
	if err != nil {
		t.Fatal(err)
	}
	// Sin configurar: una versión anterior la guardaba.
	c.Anotar(netip.MustParseAddr(sondaDePrueba), momento)
	c.Anotar(netip.MustParseAddr("203.0.113.7"), momento)
	if err := c.Volcar(); err != nil {
		t.Fatal(err)
	}

	conInfraestructura(t, nil, []string{sondaDePrueba})
	if c.Anotar(netip.MustParseAddr(sondaDePrueba), momento) {
		t.Error("la sonda propia se anotó como conexión de Internet")
	}
	otro, err := CargarConexiones(ruta)
	if err != nil {
		t.Fatal(err)
	}
	leidas := otro.Desde(time.Time{})
	if len(leidas) != 1 || leidas[0].Origen.String() != "203.0.113.7" {
		t.Fatalf("al releer quedan %v; la sonda debía apartarse", leidas)
	}
}

// LO QUE NO CAMBIA (ADR-0122): ni el relé ni la sonda pasan a ser de casa.
// Si esto fallara, comprometer el VPS daría las acciones de casa.
func TestLaInfraestructuraPropiaSigueSiendoInternet(t *testing.T) {
	AprenderRedesPropias(nil)
	conInfraestructura(t, []string{releDePrueba}, []string{sondaDePrueba})
	for _, x := range []string{releDePrueba, sondaDePrueba, "::ffff:" + sondaDePrueba} {
		if !ClasificarRed(netip.MustParseAddr(x)).DeFuera() {
			t.Errorf("%s dejó de ser Internet", x)
		}
	}
	if !EsSondaPropia(netip.MustParseAddr("::ffff:" + sondaDePrueba)) {
		t.Error("la forma ::ffff: de la sonda no se reconoce")
	}
	if EsSondaPropia(netip.MustParseAddr("203.0.113.7")) || EsDelRele(netip.MustParseAddr("203.0.113.7")) {
		t.Error("un tercero se reconoció como infraestructura propia")
	}
}

// El caso real del nodo: más vistas que capacidad y sondas guardadas por una
// versión anterior. Apartarlas al releer no puede dejar casillas vacías que
// Volcar escribiría como líneas ilegibles y harían fallar el arranque.
func TestApartarSondasConElAnilloLlenoNoDejaHuecos(t *testing.T) {
	ruta := filepath.Join(t.TempDir(), "conexiones")
	base := time.Now().Add(-3 * time.Hour).Truncate(time.Second)
	c, err := CargarConexiones(ruta)
	if err != nil {
		t.Fatal(err)
	}
	for i := range Capacidad + 500 {
		ip := "203.0.113.7"
		if i%200 == 0 {
			ip = sondaDePrueba
		}
		c.Anotar(netip.MustParseAddr(ip), base.Add(time.Duration(i)*time.Second))
	}
	if err := c.Volcar(); err != nil {
		t.Fatal(err)
	}

	conInfraestructura(t, nil, []string{sondaDePrueba})
	otro, err := CargarConexiones(ruta)
	if err != nil {
		t.Fatal(err)
	}
	leidas := otro.Desde(time.Time{})
	if len(leidas) != Capacidad-10 {
		t.Fatalf("quedan %d; se esperaban %d", len(leidas), Capacidad-10)
	}
	for _, cx := range leidas {
		if !cx.Origen.IsValid() || cx.Origen.String() == sondaDePrueba {
			t.Fatalf("entrada indebida tras apartar: %+v", cx)
		}
	}
	otro.Anotar(netip.MustParseAddr("203.0.113.8"), time.Now())
	if err := otro.Volcar(); err != nil {
		t.Fatal(err)
	}
	if _, err := CargarConexiones(ruta); err != nil {
		t.Fatalf("el archivo volcado ya no se puede releer: %v", err)
	}
}
