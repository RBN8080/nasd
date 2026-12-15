package web

import (
	"net/http"
	"net/http/httptest"
	"regexp"
	"strings"
	"testing"
)

// LAS BARRAS PEGADAS DEL TELÉFONO NO DESENFOCAN LO DE DEBAJO (v1.136.0).
//
// Con backdrop-filter, Safari en el iPhone vuelve a desenfocar el contenido en
// cada fotograma del desplazamiento, y /estado seguía bajando a tirones tras
// ADR-0107, que dejó escrito este paso como el siguiente. Ni el ojo ni las
// demás pruebas lo ven: en el ordenador estas barras ya no desenfocaban, y en
// Edge el desplazamiento va fino igual.
func TestLasBarrasPegadasNoDesenfocan(t *testing.T) {
	hoja, ok := estaticos()["/estatico/estilo.css"]
	if !ok {
		t.Fatal("no está la hoja de estilos entre los recursos incrustados")
	}
	vistas := 0
	for _, sel := range []string{".f1", ".tabs", ".ordenes", ".od", ".sgg"} {
		regla := regexp.MustCompile(`(?m)^\s*` + regexp.QuoteMeta(sel) + `\{([^}]*)\}`)
		for _, m := range regla.FindAllStringSubmatch(string(hoja.crudo), -1) {
			vistas++
			if strings.Contains(m[1], "backdrop-filter") {
				t.Errorf("«%s» vuelve a llevar backdrop-filter; en el iPhone eso hace que el desplazamiento vaya a tirones", sel)
			}
		}
	}
	if vistas < 5 {
		t.Errorf("solo se encontraron %d reglas de barras; ¿cambiaron los selectores?", vistas)
	}
}

// LA PÁGINA NO SE ANCLA (v1.137.0). Safari 27 activó el anclaje de
// desplazamiento por omisión y, con las cifras en vivo, movía la página sola en
// el iPhone. Quitar esta línea no rompe nada que se vea en el ordenador: por eso
// la vigila una prueba.
func TestLaPaginaNoSeAncla(t *testing.T) {
	hoja, ok := estaticos()["/estatico/estilo.css"]
	if !ok {
		t.Fatal("no está la hoja de estilos entre los recursos incrustados")
	}
	regla := regexp.MustCompile(`(?m)^html, body, \.cuerpo\{overflow-anchor:none;\}`)
	if !regla.Match(hoja.crudo) {
		t.Error("falta «html, body, .cuerpo{overflow-anchor:none;}»: sin ella, Safari 27 mueve la página " +
			"cada vez que se refrescan las cifras")
	}
}

// sinComentarios quita los comentarios de la hoja: explican lo que se retiró y
// nombran justo las propiedades que estas pruebas prohíben.
func sinComentarios(css []byte) string {
	return regexp.MustCompile(`(?s)/\*.*?\*/`).ReplaceAllString(string(css), "")
}

// NI DESENFOQUE NI MÁSCARA EN TODA LA HOJA (v1.138.0).
//
// La cinta de Seguridad corre siempre y va pegada arriba. Con «mask-image», el
// navegador vuelve a componer la capa en cada fotograma; con «backdrop-filter»,
// vuelve a desenfocar lo de debajo. En el ordenador no se nota y en el iPhone
// el desplazamiento va a tirones: es lo que costó tres despliegues en Estado.
// La prueba de arriba miraba cinco selectores; esta no deja ninguno.
func TestLoPegadoNoDesenfocaNiEnmascara(t *testing.T) {
	hoja, ok := estaticos()["/estatico/estilo.css"]
	if !ok {
		t.Fatal("no está la hoja de estilos entre los recursos incrustados")
	}
	css := sinComentarios(hoja.crudo)
	for _, prohibida := range []string{"backdrop-filter", "mask-image"} {
		if strings.Contains(css, prohibida) {
			t.Errorf("la hoja vuelve a usar «%s»; en el iPhone eso hace que el desplazamiento vaya a tirones", prohibida)
		}
	}
}

// TODO LO QUE SE DESPLAZA DESACTIVA EL ANCLAJE (v1.138.0).
//
// «overflow-anchor» no se hereda: la regla de la página no cubre los cuadros
// con barra propia, el rail, los menús ni el cajón, y Safari 27 ancla cada uno
// por su cuenta. Quien añada una barra nueva tiene que añadirla a la regla.
func TestTodoLoQueSeDesplazaNoSeAncla(t *testing.T) {
	hoja, ok := estaticos()["/estatico/estilo.css"]
	if !ok {
		t.Fatal("no está la hoja de estilos entre los recursos incrustados")
	}
	css := sinComentarios(hoja.crudo)
	regla := regexp.MustCompile(`([^{}]+)\{([^{}]*)\}`)
	ultimaClase := regexp.MustCompile(`[.#]?[\w-]+$`)

	sinAncla := map[string]bool{}
	for _, m := range regla.FindAllStringSubmatch(css, -1) {
		if !strings.Contains(m[2], "overflow-anchor:none") {
			continue
		}
		for _, sel := range strings.Split(m[1], ",") {
			sinAncla[strings.TrimSpace(sel)] = true
		}
	}
	vistas := 0
	for _, m := range regla.FindAllStringSubmatch(css, -1) {
		if !strings.Contains(m[2], "overflow-y:auto") && !strings.Contains(m[2], "overflow:auto") {
			continue
		}
		for _, sel := range strings.Split(m[1], ",") {
			vistas++
			quien := ultimaClase.FindString(strings.TrimSpace(sel))
			if !sinAncla[quien] {
				t.Errorf("«%s» se desplaza y «%s» no está en una regla con overflow-anchor:none", strings.TrimSpace(sel), quien)
			}
		}
	}
	if vistas < 5 {
		t.Errorf("solo se encontraron %d reglas con barra propia; ¿cambió la forma de escribirlas?", vistas)
	}
}

// LOS TRES FLUJOS EN VIVO ESPERAN A QUE LA PÁGINA PARE (v1.138.0).
//
// La pausa nació en estado.js y solo la tenía Estado: Seguridad escribía en la
// página cada uno o dos segundos sin mirar si se estaba moviendo. Vive en
// quieto.js, que carga el marco ANTES que el archivo de cada módulo.
func TestLosFlujosEnVivoEsperanAQueLaPaginaPare(t *testing.T) {
	for _, ruta := range []string{"/estatico/estado.js", "/estatico/seguridad.js", "/estatico/cuentas.js"} {
		js, ok := estaticos()[ruta]
		if !ok {
			t.Fatalf("no está %s entre los recursos incrustados", ruta)
		}
		if !strings.Contains(string(js.crudo), "nasQuieto") {
			t.Errorf("%s escribe en la página sin pasar por la pausa de quieto.js", ruta)
		}
	}
	cuerpo := panelSeguridad(t, servidorConAuth(t), "")
	comun := strings.Index(cuerpo, `src="/estatico/quieto.js"`)
	modulo := strings.Index(cuerpo, `src="/estatico/seguridad.js"`)
	if comun < 0 || modulo < 0 || comun > modulo {
		t.Error("quieto.js tiene que cargarse antes que el archivo del módulo: sin él, se escribe mientras la página se mueve")
	}
}

// LA CONSOLA BLOQUEA EL MODO OSCURO FORZADO (2026-12-14).
//
// Motores como Dark Reader o Auto Dark Mode de Chromium/Brave tienen una
// carrera de detección sobre sitios con «color-scheme: dark» y reescriben
// encima la consola oscura: pierden el canal alfa de oklch(... / .13) en
// pastillas y SVG e invierten --s3 oscuro a gris claro en la barra de
// temperatura. W3C CSS Color Adjustment Level 1 §2.1 define «only dark» para
// prohibir esa intervención, «darkreader-lock» bloquea Dark Reader en el HTML
// inicial y «fill-opacity» protege el área de las gráficas SVG.
func TestLaConsolaBloqueaModoOscuroForzado(t *testing.T) {
	s := servidorConAuth(t)
	h := s.Rutas()

	for _, caso := range []struct {
		nombre string
		pedir  func() string
	}{
		{"/acceso", func() string {
			w := httptest.NewRecorder()
			h.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/acceso", nil))
			return w.Body.String()
		}},
		{"/estado", func() string {
			return pedirDesde(t, h, http.MethodGet, "/estado", "192.168.1.18:5000", superusuarioEn(t, s)).Body.String()
		}},
	} {
		cuerpo := caso.pedir()
		for _, meta := range []string{
			`<meta name="color-scheme" content="only dark">`,
			`<meta name="darkreader-lock">`,
		} {
			if !strings.Contains(cuerpo, meta) {
				t.Errorf("%s no incluye %s", caso.nombre, meta)
			}
		}
	}

	hoja, ok := estaticos()["/estatico/estilo.css"]
	if !ok {
		t.Fatal("no está la hoja de estilos entre los recursos incrustados")
	}
	css := sinComentarios(hoja.crudo)
	if !strings.Contains(css, "color-scheme:only dark;") {
		t.Error("estilo.css debe declarar «color-scheme:only dark;» (W3C CSS Color Adjustment §2.1)")
	}
	for _, sel := range []string{".spark .sp-a", ".kpi .sp polygon", ".grl .ga"} {
		regla := regexp.MustCompile(`(?m)^\s*` + regexp.QuoteMeta(sel) + `\{([^}]*)\}`)
		m := regla.FindStringSubmatch(css)
		if m == nil {
			t.Errorf("no se encontró la regla %s en estilo.css", sel)
			continue
		}
		if !strings.Contains(m[1], "fill-opacity:") {
			t.Errorf("%s debe declarar fill-opacity explícito para no perder transparencia en SVG", sel)
		}
	}
}

// EL MARCO MÓVIL DESPLAZA EN .cuerpo SIN TAPAR EL PIE (2026-12-14).
//
// En iOS Safari 26/27 (WebKit #297779), «position: sticky; bottom» en .tabs
// sobre el scroll del documento raíz pelea con la barra inferior dinámica del
// navegador al llegar al final de /resumen y /estado, tapando «Salir» y la
// ficha del binario. Fijar el viewport cuando hay .marco y desplazar solo
// dentro de .cuerpo (mismo patrón que escritorio) elimina la superposición por
// construcción; quitar container-type de .app evita contain:layout sobre todo
// el árbol de la consola.
func TestElMarcoMovilDesplazaEnElCuerpoSinTaparElPie(t *testing.T) {
	hoja, ok := estaticos()["/estatico/estilo.css"]
	if !ok {
		t.Fatal("no está la hoja de estilos entre los recursos incrustados")
	}
	css := sinComentarios(hoja.crudo)

	reglaApp := regexp.MustCompile(`(?m)^\.app\{([^}]*)\}`)
	if m := reglaApp.FindStringSubmatch(css); m == nil || strings.Contains(m[1], "container") {
		t.Error(".app no debe declarar container/container-type: inyecta contain:layout sobre todo el marco")
	}
	if !strings.Contains(css, "html:has(.marco), body:has(> .app > .marco){height:100%; overflow:hidden;}") {
		t.Error("falta el bloqueo de scroll raíz para vistas con .marco (App Shell)")
	}
	reglaCuerpo := regexp.MustCompile(`(?m)^\.cuerpo\{([^}]*)\}`)
	if m := reglaCuerpo.FindStringSubmatch(css); m == nil ||
		!strings.Contains(m[1], "overflow-y:auto") ||
		!strings.Contains(m[1], "overscroll-behavior-y:contain") {
		t.Error(".cuerpo debe ser el contenedor de desplazamiento con overflow-y:auto y overscroll-behavior-y:contain desde móvil")
	}
	for _, sel := range []string{".f1", ".ordenes", ".tabs"} {
		regla := regexp.MustCompile(`(?m)^` + regexp.QuoteMeta(sel) + `\{([^}]*)\}`)
		if m := regla.FindStringSubmatch(css); m == nil || strings.Contains(m[1], "position:sticky") {
			t.Errorf("%s no debe usar position:sticky en el App Shell móvil", sel)
		}
	}
}

// ESTADO.JS Y QUIETO.JS NO MUTAN SVG FUERA DE PANTALLA Y VIGILAN .cuerpo (2026-12-14).
func TestEstadoYQuietoNoMutanSVGFueraDePantallaYVigilanCuerpo(t *testing.T) {
	estadoJS, ok := estaticos()["/estatico/estado.js"]
	if !ok {
		t.Fatal("no está estado.js")
	}
	e := string(estadoJS.crudo)
	for _, espera := range []string{"IntersectionObserver", "requestAnimationFrame", "getAttribute('width')"} {
		if !strings.Contains(e, espera) {
			t.Errorf("estado.js debe usar %s para evitar mutaciones SVG innecesarias fuera de pantalla", espera)
		}
	}

	quietoJS, ok := estaticos()["/estatico/quieto.js"]
	if !ok {
		t.Fatal("no está quieto.js")
	}
	q := string(quietoJS.crudo)
	for _, espera := range []string{"visualViewport", ".cuerpo", "programarReanudacion"} {
		if !strings.Contains(q, espera) {
			t.Errorf("quieto.js debe incluir %s para estabilizar el fin de desplazamiento", espera)
		}
	}
}
