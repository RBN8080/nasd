package web

import (
	"net/http"
	"net/http/httptest"
	"regexp"
	"strings"
	"testing"
)

// EL CIELO DE /acceso ES DECORATIVO Y SE QUEDA QUIETO SI SE PIDE (2026-12-14).
//
// Aquí no hay navegador, así que no se miden píxeles: se comprueba la CAUSA de
// lo que se vio en Edge. Que el cielo vaya después del formulario y con
// aria-hidden (no cambia lectura, tabulación ni autofocus), que no pida ningún
// recurso (assetsPublicos no crece), que sus animaciones solo toquen transform
// y opacity (el compositor no repinta ni mueve nada: ADR-0106) y que «reducir
// movimiento» lo pare de verdad: la primera versión usaba «.cielo span», que
// perdía por especificidad ante «.cielo .c1» y dejaba las capas moviéndose.
func TestElCieloDeAccesoEsDecorativoYSeQuedaQuieto(t *testing.T) {
	s := servidorConAuth(t)
	w := httptest.NewRecorder()
	s.Rutas().ServeHTTP(w, httptest.NewRequest("GET", "/acceso", nil))
	if w.Code != http.StatusOK {
		t.Fatalf("GET /acceso -> %d; se esperaba 200", w.Code)
	}
	html := w.Body.String()

	if !strings.Contains(html, `<main class="sola con-cielo">`) {
		t.Error("la pantalla de acceso ya no lleva «con-cielo»: el cielo quedaría fuera de su caja")
	}
	inicio := strings.Index(html, `<div class="cielo" aria-hidden="true">`)
	if inicio < 0 {
		t.Fatal("la pantalla de acceso no lleva el cielo oculto a los lectores de pantalla")
	}
	if f := strings.Index(html, "</form>"); f < 0 || f > inicio {
		t.Error("el cielo va antes del formulario: cambiaría el orden de lectura")
	}
	fin := strings.Index(html[inicio:], "</div>")
	if fin < 0 {
		t.Fatal("el cielo no se cierra")
	}
	cielo := html[inicio : inicio+fin]
	if strings.Contains(cielo, "/estatico/") || strings.Contains(cielo, "<img") {
		t.Errorf("el cielo pide un recurso; tiene que dibujarlo estilo.css: %q", cielo)
	}
	if n := strings.Count(cielo, "<span "); n != 6 {
		t.Errorf("el cielo tiene %d cajas; estilo.css dibuja 3 capas y 3 fugaces", n)
	}

	hoja, ok := estaticos()["/estatico/estilo.css"]
	if !ok {
		t.Fatal("no está la hoja de estilos entre los recursos incrustados")
	}
	css := sinComentarios(hoja.crudo)
	claves := regexp.MustCompile(`@keyframes (deriva\d|titilar(?:-fuerte)?|fugaz)\{((?:[^{}]*\{[^{}]*\})*)\}`)
	propiedad := regexp.MustCompile(`([a-z-]+):`)
	vistas := 0
	for _, m := range claves.FindAllStringSubmatch(css, -1) {
		vistas++
		for _, p := range propiedad.FindAllStringSubmatch(m[2], -1) {
			if p[1] != "transform" && p[1] != "opacity" {
				t.Errorf("@keyframes %s anima «%s»; solo transform y opacity no repintan", m[1], p[1])
			}
		}
	}
	if vistas != 6 {
		t.Errorf("se esperaban 6 @keyframes del cielo y hay %d; ¿cambió la forma de escribirlos?", vistas)
	}
	for _, regla := range []string{
		"@media (prefers-reduced-motion:reduce){.cielo .c,.cielo .c::before{animation:none;}",
		"@media (max-width:879px){.cielo .m{display:none;}",
	} {
		if !strings.Contains(css, regla) {
			t.Errorf("falta la regla %q", regla)
		}
	}
}
