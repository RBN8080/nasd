package seguridad

import (
	"net/netip"
	"path/filepath"
	"strconv"
	"sync"
	"testing"
	"time"
)

func exencionesDePrueba(t *testing.T) *Exenciones {
	t.Helper()
	ex, err := CargarExenciones(filepath.Join(t.TempDir(), "exenciones"))
	if err != nil {
		t.Fatalf("CargarExenciones: %v", err)
	}
	return ex
}

func TestExencionDeIPEvitaCuarentenaAutomaticaPorOperadorYPorConducta(t *testing.T) {
	const (
		ipExenta = "203.0.113.42"
		asnAjeno = uint32(64510)
	)
	c, _ := conOperadores(t, deQuienFalso{ipExenta: asnAjeno})
	ex := exencionesDePrueba(t)
	c.ConExenciones(ex)
	ahora := time.Now()

	if _, creada, err := ex.AnadirIP(netip.MustParseAddr(ipExenta), "admin", ahora); err != nil || !creada {
		t.Fatalf("AnadirIP = creada:%v err:%v; se esperaba creada=true, err=nil", creada, err)
	}

	// Ni un rechazo de operador desconocido ni exploración ni fuerza bruta deben apartar la IP exenta.
	eventos := []Evento{rechazo(ipExenta, SinSesion, "/", ahora)}
	for i := range umbralExploracion {
		eventos = append(eventos, rechazo(ipExenta, RutaInexistente, "/ruta-"+strconv.Itoa(i), ahora))
	}
	for range umbralAccionFuerzaBruta {
		eventos = append(eventos, rechazo(ipExenta, CredencialIncorrecta, "/acceso", ahora))
	}
	if nuevos := c.Evaluar(PorOrigen(eventos), ahora); len(nuevos) != 0 {
		t.Fatalf("se apartó automáticamente a una IP exenta: %+v", nuevos)
	}
	if _, cubre := c.Cubre(netip.MustParseAddr(ipExenta), ahora); cubre {
		t.Fatal("Cuarentena.Cubre devolvió true para una IP exenta")
	}
}

func TestExencionDeOperadorEvitaCuarentenaEnTodasSusIPs(t *testing.T) {
	const (
		ipA       = "203.0.113.10"
		ipB       = "203.0.113.11"
		asnPropio = uint32(64511)
	)
	c, _ := conOperadores(t, deQuienFalso{ipA: asnPropio, ipB: asnPropio})
	ex := exencionesDePrueba(t)
	c.ConExenciones(ex)
	ahora := time.Now()

	if _, creada, err := ex.AnadirOperador(asnPropio, "AS64511 · OPERADOR PRUEBA · MX", "admin", ahora); err != nil || !creada {
		t.Fatalf("AnadirOperador = creada:%v err:%v", creada, err)
	}

	eventos := []Evento{rechazo(ipA, SinSesion, "/", ahora)}
	for i := range umbralExploracion {
		eventos = append(eventos, rechazo(ipB, RutaInexistente, "/otra-"+strconv.Itoa(i), ahora))
	}
	if nuevos := c.Evaluar(PorOrigen(eventos), ahora); len(nuevos) != 0 {
		t.Fatalf("se apartó a un operador exento: %+v", nuevos)
	}
}

func TestExencionDeIPProtegeInclusoConOperadorApartadoPorOtraIP(t *testing.T) {
	const (
		ipHostil = "2001:db8:42::1"
		ipAmiga  = "2001:db8:42::2"
		asnComun = uint32(64510)
	)
	c, _ := conOperadores(t, deQuienFalso{ipHostil: asnComun, ipAmiga: asnComun})
	ex := exencionesDePrueba(t)
	c.ConExenciones(ex)
	ahora := time.Now()

	// ipHostil dispara cuarentena de operador AS64510.
	c.Evaluar(PorOrigen([]Evento{rechazo(ipHostil, SinSesion, "/", ahora)}), ahora)
	if _, cubre := c.Cubre(netip.MustParseAddr(ipAmiga), ahora); !cubre {
		t.Fatal("sin exención, el apartado de operador debería cubrir ipAmiga")
	}

	// Al eximir solo ipAmiga, el apartado sigue activo para ipHostil pero NO bloquea a ipAmiga.
	if _, _, err := ex.AnadirIP(netip.MustParseAddr(ipAmiga), "admin", ahora); err != nil {
		t.Fatal(err)
	}
	if soltados := c.SoltarExentos(); len(soltados) != 0 {
		t.Fatalf("eximir solo ipAmiga no debía soltar el apartado anclado en ipHostil: %+v", soltados)
	}
	if _, cubre := c.Cubre(netip.MustParseAddr(ipAmiga), ahora); cubre {
		t.Fatal("ipAmiga exenta sigue bloqueada por el apartado de su operador")
	}
	if _, cubre := c.Cubre(netip.MustParseAddr(ipHostil), ahora); !cubre {
		t.Fatal("ipHostil no exenta dejó de estar cubierta")
	}
}

func TestSoltarExentosRetiraApartadoVigenteAlEximirYRetirarRehabilita(t *testing.T) {
	const (
		ipPrueba = "198.51.100.77"
		asnNuevo = uint32(64512)
	)
	c, _ := conOperadores(t, deQuienFalso{ipPrueba: asnNuevo})
	ex := exencionesDePrueba(t)
	c.ConExenciones(ex)
	ahora := time.Now()

	c.Evaluar(PorOrigen([]Evento{rechazo(ipPrueba, SinSesion, "/", ahora)}), ahora)
	if len(c.Vigentes(ahora)) != 1 {
		t.Fatal("se esperaba un apartado vigente")
	}

	entry, _, err := ex.AnadirOperador(asnNuevo, "AS64512", "admin", ahora)
	if err != nil {
		t.Fatal(err)
	}
	soltados := c.SoltarExentos()
	if len(soltados) != 1 || soltados[0].ASN != asnNuevo {
		t.Fatalf("SoltarExentos = %+v; se esperaba soltar el apartado de AS%d", soltados, asnNuevo)
	}
	if len(c.Vigentes(ahora)) != 0 {
		t.Fatal("quedaron apartados vigentes tras SoltarExentos")
	}

	// Retirar la exención vuelve a permitir que el guardia actúe.
	if _, err := ex.Retirar(entry.ID); err != nil {
		t.Fatalf("Retirar: %v", err)
	}
	if nuevos := c.Evaluar(PorOrigen([]Evento{rechazo(ipPrueba, SinSesion, "/", ahora)}), ahora); len(nuevos) != 1 {
		t.Fatalf("tras retirar la exención no se volvió a apartar: %+v", nuevos)
	}
}

func TestExencionNoAnulaBloqueoManual(t *testing.T) {
	const ipPrueba = "203.0.113.99"
	ip := netip.MustParseAddr(ipPrueba)
	c, _ := conOperadores(t, deQuienFalso{ipPrueba: 64510})
	ex := exencionesDePrueba(t)
	c.ConExenciones(ex)
	l := listaDePrueba(t)
	ahora := time.Now()

	if _, _, err := ex.AnadirIP(ip, "admin", ahora); err != nil {
		t.Fatal(err)
	}
	if _, err := l.Anadir(Entrada{
		Alcance:  AlcanceDireccion,
		Etiqueta: ipPrueba,
		Tramos:   []Tramo{{Desde: ip, Hasta: ip}},
		Motivo:   "bloqueo manual explícito",
		Autor:    "admin",
	}, netip.MustParseAddr("192.168.1.10"), ahora); err != nil {
		t.Fatal(err)
	}

	cierre := Decidir(c, l, ip, ahora)
	if !cierre.Cierra() || cierre.Responsable() != PoliticaLista {
		t.Fatalf("cierre = %v (%v); el bloqueo manual debe mandar sobre una exención automática",
			cierre.Cierra(), cierre.Responsable())
	}
}

func TestExencionesPersistenIdempotentesYValidanEntradas(t *testing.T) {
	ruta := filepath.Join(t.TempDir(), "exenciones")
	ahora := time.Now()

	ex, err := CargarExenciones(ruta)
	if err != nil {
		t.Fatal(err)
	}
	// Rechaza red local y ASN 0.
	if _, _, err := ex.AnadirIP(netip.MustParseAddr("192.168.1.50"), "admin", ahora); err == nil {
		t.Error("se aceptó eximir una IP de LAN")
	}
	if _, _, err := ex.AnadirOperador(0, "", "admin", ahora); err == nil {
		t.Error("se aceptó eximir ASN 0")
	}

	ip := netip.MustParseAddr("203.0.113.5")
	e1, creada1, err := ex.AnadirIP(ip, "admin", ahora)
	if err != nil || !creada1 {
		t.Fatalf("primera alta IP: creada=%v err=%v", creada1, err)
	}
	e2, creada2, err := ex.AnadirIP(ip, "admin", ahora.Add(time.Second))
	if err != nil || creada2 || e2.ID != e1.ID {
		t.Fatalf("segunda alta IP debe ser idempotente: creada=%v id=%q!=%q err=%v", creada2, e2.ID, e1.ID, err)
	}
	op, creadaOp, err := ex.AnadirOperador(64513, "AS64513 · EJEMPLO", "admin", ahora)
	if err != nil || !creadaOp {
		t.Fatalf("alta operador: creada=%v err=%v", creadaOp, err)
	}
	if err := ex.Volcar(); err != nil {
		t.Fatalf("Volcar: %v", err)
	}

	re, err := CargarExenciones(ruta)
	if err != nil {
		t.Fatalf("CargarExenciones tras reiniciar: %v", err)
	}
	if re.Cuantas() != 2 {
		t.Fatalf("Cuantas = %d; se esperaban 2", re.Cuantas())
	}
	if got, ok := re.CubreIP(ip); !ok || got.ID != e1.ID {
		t.Errorf("CubreIP tras recarga = (%+v, %v)", got, ok)
	}
	if got, ok := re.CubreASN(64513); !ok || got.ID != op.ID {
		t.Errorf("CubreASN tras recarga = (%+v, %v)", got, ok)
	}
}

func TestExencionesConcurrencia(t *testing.T) {
	ip := netip.MustParseAddr("203.0.113.88")
	c, _ := conOperadores(t, deQuienFalso{ip.String(): 64514})
	ex := exencionesDePrueba(t)
	c.ConExenciones(ex)
	ahora := time.Now()

	var wg sync.WaitGroup
	for range 4 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for range 20 {
				e, _, _ := ex.AnadirIP(ip, "admin", ahora)
				_ = ex.Cubre(ip, 64514)
				_ = c.SoltarExentos()
				_, _ = c.Cubre(ip, ahora)
				_ = c.Evaluar(PorOrigen([]Evento{rechazo(ip.String(), SinSesion, "/", ahora)}), ahora)
				_, _ = ex.Retirar(e.ID)
			}
		}()
	}
	wg.Wait()
}
