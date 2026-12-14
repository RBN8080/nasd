package web

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"regexp"
	"strings"
	"testing"
	"time"

	"nasd/internal/adaptadores/sistema"
)

func TestTiempoNodoUsaSegundosYSoloSeSirveAlSuperusuario(t *testing.T) {
	if got := textoTiempoNodo((365+23)*24*time.Hour + 4*time.Hour + 8*time.Minute + 37*time.Second); got != "1 a 23 d 04 h 08 min 37 s" {
		t.Fatalf("tiempo de arranque: %q", got)
	}
	s, _ := servidorMultiusuario(t)
	rutas := s.Rutas()
	const origen = "192.168.1.18:5000"
	const ruta = "/estado/uptime"
	if w := pedirDesde(t, rutas, http.MethodGet, ruta, origen, nil); w.Code == http.StatusOK {
		t.Fatal("se entregó el tiempo del nodo sin sesión")
	}
	cuenta := sesionAbiertaPara(t, s, "juan")
	if w := pedirDesde(t, rutas, http.MethodGet, ruta, origen, cuenta); w.Code != http.StatusForbidden {
		t.Fatalf("una cuenta de archivos recibió %d al pedir el tiempo del nodo", w.Code)
	}
	if w := pedirDesde(t, rutas, http.MethodGet, "/", origen, cuenta); strings.Contains(w.Body.String(), `data-uptime-ms=`) {
		t.Fatal("el rail de una cuenta de archivos revela el tiempo del nodo")
	}
	w := pedirDesde(t, rutas, http.MethodGet, ruta, origen, superusuarioEn(t, s))
	if _, err := sistema.LeerUptime(); err != nil {
		if w.Code != http.StatusServiceUnavailable {
			t.Fatalf("el nodo sin medición respondió %d", w.Code)
		}
		return
	}
	var ms int64
	if w.Code != http.StatusOK || w.Header().Get("Cache-Control") != "no-store" || json.Unmarshal(w.Body.Bytes(), &ms) != nil || ms < 0 {
		t.Fatalf("respuesta de tiempo inválida: %d, %q", w.Code, w.Body.String())
	}
}

func TestSalirMovilSegunCuentaYModulo(t *testing.T) {
	s, _ := servidorMultiusuario(t)
	rutas := s.Rutas()
	origen := "192.168.1.18:5000"
	formulario := regexp.MustCompile(`(?s)<form method="post" action="/salir" class="form-salir">\s*<input type="hidden" name="csrf" value="([^"]+)">`)

	for _, caso := range []struct {
		nombre, ruta, origen, vista, rol string
		cookie                           *http.Cookie
		directo                          bool
	}{
		{"administrador por Internet", "/resumen", "203.0.113.7:44001", `class="sesion-resumen"`, "Administrador", superusuarioEn(t, s), true},
		{"administrador en Seguridad", "/seguridad", origen, `class="sesion-resumen"`, "Administrador", superusuarioEn(t, s), false},
		{"cuenta de archivos", "/", origen, `class="tabs tabs-archivos"`, "Cuenta de archivos", sesionAbiertaPara(t, s, "juan"), true},
	} {
		t.Run(caso.nombre, func(t *testing.T) {
			respuesta := pedirDesde(t, rutas, http.MethodGet, caso.ruta, caso.origen, caso.cookie)
			cuerpo := respuesta.Body.String()
			if respuesta.Code != http.StatusOK || !strings.Contains(cuerpo, `class="menu menu-sesion"`) || !strings.Contains(cuerpo, caso.rol) {
				t.Fatalf("la cuenta no tiene acceso al menú de sesión: %d", respuesta.Code)
			}
			if strings.Contains(cuerpo, caso.vista) != caso.directo {
				t.Fatal("la salida directa no coincide con el módulo y la cuenta")
			}
			formularios := formulario.FindAllStringSubmatch(cuerpo, -1)
			cuantos := 2 // Rail y menú móvil.
			if caso.directo {
				cuantos++
			}
			if len(formularios) != cuantos {
				t.Fatalf("hay %d formularios de salida con testigo, se esperaban %d", len(formularios), cuantos)
			}

			datos := url.Values{"csrf": {formularios[len(formularios)-1][1]}}
			r := httptest.NewRequest(http.MethodPost, "/salir", strings.NewReader(datos.Encode()))
			r.RemoteAddr = caso.origen
			r.Header.Set("Content-Type", "application/x-www-form-urlencoded")
			r.AddCookie(caso.cookie)
			w := httptest.NewRecorder()
			rutas.ServeHTTP(w, r)
			if w.Code != http.StatusSeeOther || w.Header().Get("Location") != "/acceso" || s.sesiones.Valida(caso.cookie.Value) {
				t.Fatal("Salir no devolvió al acceso e invalidó la sesión")
			}
		})
	}
}

// El rail (ADR-0075) no vuelve a derivar autoridad: lee usuarioDe y
// acotadoPorRed, las MISMAS funciones que ya deciden quién entra por la
// puerta real (sesion.go). Estas pruebas comprueban que lo que el rail
// ENSEÑA coincide con lo que el servidor de verdad PERMITE — la asimetría
// que D-21 obliga a comprobar vía por vía y no por muestreo.
func TestElRailSoloPintaLosModulosQueLaSesionPuedeAbrir(t *testing.T) {
	s, _ := servidorMultiusuario(t)

	casos := []struct {
		nombre   string
		cookie   *http.Cookie
		origen   string
		quiere   []string
		noQuiere []string
	}{
		{
			nombre: "superusuario desde casa ve los cinco",
			cookie: superusuarioEn(t, s),
			origen: "192.168.1.18:5000",
			quiere: []string{"/resumen", "/", "/estado", "/seguridad", "/administracion"},
		},
		{
			nombre:   "superusuario desde Internet NO ve Cuentas",
			cookie:   superusuarioEn(t, s),
			origen:   "203.0.113.7:44001",
			quiere:   []string{"/resumen", "/", "/estado", "/seguridad"},
			noQuiere: []string{"/administracion"},
		},
		{
			nombre:   "cuenta normal solo ve Archivos",
			cookie:   sesionAbiertaPara(t, s, "juan"),
			origen:   "192.168.1.18:5000",
			quiere:   []string{"/"},
			noQuiere: []string{"/resumen", "/estado", "/seguridad", "/administracion"},
		},
	}

	for _, c := range casos {
		t.Run(c.nombre, func(t *testing.T) {
			w := pedirDesde(t, s.Rutas(), http.MethodGet, "/", c.origen, c.cookie)
			cuerpo := w.Body.String()
			rail := extraerRail(t, cuerpo)
			for _, ruta := range c.quiere {
				if !strings.Contains(rail, `href="`+ruta+`"`) {
					t.Errorf("%s: el rail no ofrece %q\nrail: %s", c.nombre, ruta, rail)
				}
			}
			for _, ruta := range c.noQuiere {
				if strings.Contains(rail, `href="`+ruta+`"`) {
					t.Errorf("%s: el rail ofrece %q, que esta sesión no puede abrir\nrail: %s", c.nombre, ruta, rail)
				}
			}
		})
	}
}

// extraerRail acota la comprobación al <nav class="rail">, y no a la página
// entera: "/" aparece también como acción de «Cancelar» o como href de
// «Archivos» en las pestañas móviles, y buscar en todo el cuerpo daría falsos
// positivos que esconderían justo el defecto que esta prueba busca.
func extraerRail(t *testing.T, cuerpo string) string {
	t.Helper()
	re := regexp.MustCompile(`(?s)<aside class="rail">.*?</aside>`)
	m := re.FindString(cuerpo)
	if m == "" {
		t.Fatal("no se encontró <aside class=\"rail\"> en la página")
	}
	return m
}

// LA PROMESA DE ADR-0075: añadir un módulo no obliga a tocar el cromo. Se
// comprueba de la única forma que no miente — añadiendo uno de verdad a la
// tabla que marco.go ya usa, sin escribir una sola línea nueva en
// _marco.html ni en el CSS del rail — y viendo que aparece solo.
func TestAnadirUnModuloNoObligaATocarElCromo(t *testing.T) {
	original := modulos
	t.Cleanup(func() { modulos = original })
	modulos = append(append([]modulo(nil), original...), modulo{
		clave: "prueba", rotulo: "Módulo De Prueba", ruta: "/prueba-de-extensibilidad",
	})

	s := servidorConAuth(t)
	w := peticionConSesion(t, s, "/")
	rail := extraerRail(t, w.Body.String())
	if !strings.Contains(rail, `href="/prueba-de-extensibilidad"`) ||
		!strings.Contains(rail, "Módulo De Prueba") {
		t.Errorf("el módulo añadido a la tabla no apareció en el rail sin tocar ninguna plantilla:\n%s", rail)
	}
}

// Resumen (ADR-0075, RF-42) es tan de superusuario como /estado, y por el
// mismo motivo: reúne cifras de TODO el nodo.
func TestResumenNoSeSirveAUnaCuentaNormal(t *testing.T) {
	s, _ := servidorMultiusuario(t)
	cookie := sesionAbiertaPara(t, s, "juan")
	w := pedirDesde(t, s.Rutas(), http.MethodGet, "/resumen", "192.168.1.18:5000", cookie)
	if w.Code != http.StatusForbidden {
		t.Fatalf("/resumen para una cuenta normal -> %d; se esperaba %d", w.Code, http.StatusForbidden)
	}
}

func TestResumenSiSeSirveAlSuperusuario(t *testing.T) {
	s := servidorConAuth(t)
	w := peticionConSesion(t, s, "/resumen")
	if w.Code != http.StatusOK {
		t.Fatalf("/resumen para el superusuario -> %d; se esperaba 200", w.Code)
	}
	if !strings.Contains(w.Body.String(), "Resumen") {
		t.Error("la página de /resumen no contiene su propio título")
	}
}

// LA CSP DE ESTA WEB ES «style-src 'self'» SIN 'unsafe-inline' (servidor.go,
// cspBase). Un solo «style="..."» colado en una plantilla no rompe nada en
// las pruebas de cabeceras —esas comprueban el HEADER, no el cuerpo— y
// tampoco se ve al ojo en una revisión rápida de una plantilla larga. Barre
// TODAS las páginas que llevan el cromo nuevo, que es donde se cometió este
// error dos veces durante la propia escritura de esta capa antes de
// detectarlo a mano.
func TestNingunaPaginaDelCromoLlevaEstiloEnLinea(t *testing.T) {
	s, _ := servidorMultiusuario(t)
	cookie := superusuarioEn(t, s)

	paginas := map[string]string{
		"resumen":        "/resumen",
		"archivos":       "/",
		"estado":         "/estado",
		"seguridad":      "/seguridad",
		"administracion": "/administracion",
	}
	for nombre, ruta := range paginas {
		w := pedirDesde(t, s.Rutas(), http.MethodGet, ruta, "192.168.1.18:5000", cookie)
		if strings.Contains(w.Body.String(), `style="`) {
			t.Errorf("%s (%s) lleva un estilo en línea, y la CSP no admite 'unsafe-inline'", nombre, ruta)
		}
	}
}

// El detalle se abre y se cierra por la URL, sin una sola línea de
// JavaScript — el mismo patrón en dos pasos que ya usan /mover/{ruta} y
// /borrar/{ruta}. Una clave o dirección que no existe deja el panel
// cerrado en vez de responder con un error: no es un 404, es «no hay nada
// que seleccionar».
func TestElDetalleSeAbreYSeCierraPorLaURLSinJavaScript(t *testing.T) {
	s := servidorConAuth(t)

	t.Run("estado, clave inexistente: sin panel y sin error", func(t *testing.T) {
		w := peticionConSesion(t, s, "/estado?ind=no-existe")
		if w.Code != http.StatusOK {
			t.Fatalf("código = %d, se esperaba 200", w.Code)
		}
		if strings.Contains(w.Body.String(), `class="detalle"`) {
			t.Error("se abrió un panel de detalle para una clave que no existe")
		}
	})

	t.Run("estado, clave real: el panel se abre", func(t *testing.T) {
		cuerpo := peticionConSesion(t, s, "/estado?ind=temperatura").Body.String()
		if !strings.Contains(cuerpo, `class="detalle"`) {
			t.Error("no se abrió el panel de detalle con una clave real")
		}
		if !strings.Contains(cuerpo, `href="/estado" aria-label="Cerrar"`) {
			t.Error("el panel de detalle no ofrece cómo cerrarse")
		}
	})

	t.Run("seguridad, origen inexistente: sin panel", func(t *testing.T) {
		w := peticionConSesion(t, s, "/seguridad?origen=203.0.113.99")
		if w.Code != http.StatusOK {
			t.Fatalf("código = %d, se esperaba 200", w.Code)
		}
		if strings.Contains(w.Body.String(), `aria-labelledby="titulo-ficha" open`) {
			t.Error("se abrió un panel de detalle para un origen que no está en la tabla")
		}
	})

	t.Run("administracion, cuenta inexistente: sin panel", func(t *testing.T) {
		w := peticionConSesion(t, s, "/administracion?cuenta=no-existe")
		if w.Code != http.StatusOK {
			t.Fatalf("código = %d, se esperaba 200", w.Code)
		}
		if strings.Contains(w.Body.String(), `class="detalle"`) {
			t.Error("se abrió un panel de detalle para una cuenta que no existe")
		}
	})
}

func TestLaGraficaSinRechazosMuestraLaSerieEnCero(t *testing.T) {
	s := servidorConAuth(t)
	cuerpo := seccionBuscada(t, peticionConSesion(t, s, "/seguridad").Body.String(), "actividad")
	if !strings.Contains(cuerpo, `<polyline class="gl"`) || !strings.Contains(cuerpo, "· 0 rechazos</title>") {
		t.Error("falta la serie de rechazos con recuento cero")
	}
	if !strings.Contains(cuerpo, "Rechazos por día, eje de 0 a 1") {
		t.Error("la serie vacía debe conservar una escala entera utilizable")
	}
}

// LA REJILLA DEL MARCO NO RESERVA LA COLUMNA DEL DETALLE.
//
// Se desplegó reservándola siempre —«grid-template-columns: var(--rail)
// minmax(0,1fr) var(--det)»— y el efecto fue que en Archivos, que nunca abre
// panel, y en Estado sin indicador seleccionado, la tabla se cortaba a 308 px
// del borde derecho y dejaba una franja negra. El responsable lo reportó
// sobre captura el 2026-08-26, con una flecha de lado a lado.
//
// Aquí no hay navegador, así que esto no puede medir píxeles: lo que
// comprueba es la CAUSA, que sí es texto. «var(--det)» puede aparecer donde
// se declara el ancho del panel —dentro de una regla de «.detalle»— pero
// NUNCA dentro de un «grid-template-columns», porque una pista de ancho fijo
// ocupa el hueco haya o no haya nada dentro. Que la columna sea «auto» es lo
// que la deja medir cero cuando la plantilla no pinta ningún panel, y las
// plantillas ya solo lo pintan bajo {{if .Detalle}}
// (TestElDetalleSeAbreYSeCierraPorLaURLSinJavaScript comprueba esa mitad).
func TestLaRejillaNoReservaAnchoParaUnPanelQueNoEsta(t *testing.T) {
	hoja, ok := estaticos()["/estatico/estilo.css"]
	if !ok {
		t.Fatal("no está la hoja de estilos entre los recursos incrustados")
	}
	css := string(hoja.crudo)

	pistas := regexp.MustCompile(`grid-template-columns:([^;}]*)`)
	for _, m := range pistas.FindAllStringSubmatch(css, -1) {
		if strings.Contains(m[1], "--det") {
			t.Errorf("una rejilla reserva el ancho del detalle en sus pistas: %q\n"+
				"el ancho va en la regla de «.detalle»; la pista va «auto» para poder medir cero",
				strings.TrimSpace(m[0]))
		}
	}
	if !strings.Contains(css, "width:var(--det)") {
		t.Error("nadie declara ya el ancho del panel de detalle; con la pista en «auto» " +
			"el panel se quedaría del ancho de su texto")
	}
}

// UN MENU QUE NO SE VE NO ES UN MENU, Y ESTO CUBRE LAS DOS FORMAS DE
// DESAPARECER QUE YA SE DIERON.
//
// La primera fue de CSS: «.ordenes» llevaba «overflow-x:auto» para poder
// deslizarse en el telefono, y con eso recorto los tres desplegables que
// cuelgan de ella —«Crear cuenta», «Subir», «Nueva carpeta»—, que se colocan
// a top:100%, o sea justo debajo de una barra de 35 px de alto. El boton
// abria el <details> y no pasaba nada visible. Reportado el 2026-08-26 como
// «no sirve este boton».
//
// La segunda fue de ANCLA: menus.js cierra los menus al pulsar fuera
// buscando «details.menu[open]», y al reescribir las plantillas para
// ADR-0075 ningun <details> se quedo con esa clase. El archivo seguia
// cargandose y no seleccionaba nada, asi que la comodidad que el responsable
// pidio el 05/08/2026 dejo de existir sin que fallara nada a gritos. Es el
// mismo genero de defecto que data-clave y data-usuario, y se vigila igual:
// el ancla se LEE del propio JavaScript, para que renombrarla obligue a
// pasar por aqui en vez de dejar la prueba comprobando un nombre muerto.
//
// El barrido va sobre el CODIGO de las plantillas y no sobre unas cuantas
// paginas servidas: asi cubre tambien a mover.html —que no sale de ninguna
// URL fija— y no hay una lista de rutas que se quede corta cuando aparezca
// el siguiente modulo.
func TestTodoMenuDesplegableSigueSiendoUsable(t *testing.T) {
	js, ok := estaticos()["/estatico/menus.js"]
	if !ok {
		t.Fatal("no esta menus.js entre los recursos incrustados")
	}
	const ancla = "details.menu[open]"
	if !strings.Contains(string(js.crudo), ancla) {
		t.Fatalf("menus.js ya no busca %q; si el ancla cambio de nombre, "+
			"cambiela tambien aqui — no la borre", ancla)
	}

	hoja, ok := estaticos()["/estatico/estilo.css"]
	if !ok {
		t.Fatal("no esta la hoja de estilos entre los recursos incrustados")
	}
	reglas := regexp.MustCompile(`\.ordenes\{([^}]*)\}`)
	for _, m := range reglas.FindAllStringSubmatch(string(hoja.crudo), -1) {
		if strings.Contains(m[1], "overflow") {
			t.Errorf("«.ordenes» vuelve a recortar su contenido (%q), y los paneles "+
				"que cuelgan de ella caen fuera de la caja y no se ven", m[1])
		}
	}

	s := servidorConAuth(t)
	vistos := 0
	for _, plantilla := range s.plantillas.Templates() {
		if plantilla.Tree == nil || plantilla.Tree.Root == nil {
			continue
		}
		trozos := strings.Split(plantilla.Tree.Root.String(), "<details")
		for _, trozo := range trozos[1:] {
			bloque, _, _ := strings.Cut(trozo, "</details>")
			if !strings.Contains(bloque, "menu-panel") {
				continue // un <details> de texto plegable, no un menu
			}
			vistos++
			apertura, _, _ := strings.Cut(trozo, ">")
			if !strings.Contains(apertura, `class="menu`) {
				t.Errorf("%s: un menu abre con «<details%s>» y le falta la clase "+
					"«menu»; menus.js no lo cerrara al pulsar fuera",
					plantilla.Name(), apertura)
			}
		}
	}
	if vistos == 0 {
		t.Error("no se encontro ni un solo menu desplegable; el barrido no esta mirando nada")
	}
}

// «NAS», arriba a la izquierda, lleva a la pantalla de inicio de cada cuenta:
// la misma a la que se aterriza al entrar (2026-12-09).
func TestElNombreDelRailLlevaAlInicio(t *testing.T) {
	s, _ := servidorMultiusuario(t)
	for _, c := range []struct {
		nombre, desde string
		cookie        *http.Cookie
		quiere        string
	}{
		{"superusuario", "/estado", superusuarioEn(t, s), `<a href="/resumen"><b>NAS</b></a>`},
		{"cuenta normal", "/", sesionAbiertaPara(t, s, "juan"), `<a href="/"><b>NAS</b></a>`},
	} {
		w := pedirDesde(t, s.Rutas(), http.MethodGet, c.desde, "192.168.1.18:5000", c.cookie)
		if !strings.Contains(extraerRail(t, w.Body.String()), c.quiere) {
			t.Errorf("%s: falta %q en el rail", c.nombre, c.quiere)
		}
	}
}

// «Actividad de red» (2026-12-14): el rail lleva el nombre completo y la barra
// del teléfono el corto, porque cinco pestañas sin salto de línea no dejan
// sitio a un rótulo de dieciséis letras. La ruta sigue siendo /seguridad.
func TestActividadDeRedCompletaEnElRailYCortaEnElTelefono(t *testing.T) {
	s, _ := servidorMultiusuario(t)
	cuerpo := pedirDesde(t, s.Rutas(), http.MethodGet, "/seguridad", "192.168.1.18:5000", superusuarioEn(t, s)).Body.String()
	rail := regexp.MustCompile(`(?s)<a class="ni ni-activo" href="/seguridad" aria-current="page">\s*<svg[^>]*>.*?</svg>\s*Actividad de red`)
	tab := regexp.MustCompile(`(?s)<a class="tb tb-activo" href="/seguridad" aria-current="page">\s*<svg[^>]*>.*?</svg>\s*Actividad\s*</a>`)
	if !rail.MatchString(cuerpo) {
		t.Error("el rail no enseña «Actividad de red»")
	}
	if !tab.MatchString(cuerpo) {
		t.Error("la barra del teléfono no enseña el rótulo corto «Actividad»")
	}
	if !strings.Contains(cuerpo, "<title>NAS — Actividad de red</title>") {
		t.Error("el título de la pestaña no cambió")
	}
	if strings.Contains(cuerpo, ">Seguridad<") {
		t.Error("queda el rótulo viejo «Seguridad» a la vista")
	}
}
