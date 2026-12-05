package web

import (
	"net/http"
	"net/netip"
	"net/url"
	"strings"
	"time"

	"nasd/internal/inteligencia"
	"nasd/internal/seguridad"
)

type vistaInteligencia struct {
	inteligencia.Ficha
	IP     netip.Addr
	CSRF   string
	Volver string
	Enlace string
	Aviso  string
}

func (s *Servidor) inteligenciaDe(ip netip.Addr, csrf, volver string) *vistaInteligencia {
	ficha := s.inteligencia.Ver(ip)
	if len(ficha.Fuentes) == 0 {
		return nil
	}
	volver = strings.TrimPrefix(strings.TrimPrefix(volverA(volver), "/seguridad"), "?")
	enlace := "/seguridad/inteligencia?" + url.Values{"ip": {ip.String()}, "volver": {volver}}.Encode()
	return &vistaInteligencia{Ficha: ficha, IP: ip, CSRF: csrf, Volver: volver, Enlace: enlace}
}

func (s *Servidor) verInteligencia(w http.ResponseWriter, r *http.Request) {
	ip, err := netip.ParseAddr(r.URL.Query().Get("ip"))
	if err != nil {
		http.NotFound(w, r)
		return
	}
	s.pintarInteligencia(w, r, s.inteligenciaDe(ip, s.csrfDe(r), r.URL.Query().Get("volver")))
}

func (s *Servidor) pintarInteligencia(w http.ResponseWriter, r *http.Request, v *vistaInteligencia) {
	if v == nil {
		http.NotFound(w, r)
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	if err := s.plantillas.ExecuteTemplate(w, "inteligencia-origen", v); err != nil {
		s.reg.Error("render de inteligencia del origen", "error", err)
	}
}

func (s *Servidor) consultarInteligencia(w http.ResponseWriter, r *http.Request) {
	if !s.exigirCSRF(w, r) {
		return
	}
	if err := r.ParseForm(); err != nil {
		http.Error(w, "formulario ilegible", http.StatusBadRequest)
		return
	}
	ip, err := netip.ParseAddr(r.PostForm.Get("ip"))
	if err != nil || s.inteligencia == nil || !inteligencia.Publica(ip) || !s.origenObservado(ip.Unmap()) {
		http.NotFound(w, r)
		return
	}
	enviada := s.inteligencia.Solicitar(ip, true)
	v := s.inteligenciaDe(ip, s.csrfDe(r), r.PostForm.Get("volver"))
	if r.Header.Get("X-NAS-Inteligencia") == "1" {
		if !enviada && !v.Pendiente && v.PuedeConsultar {
			v.Aviso = "Cola ocupada. Puedes volver a consultar cuando termine el trabajo en curso."
		}
		s.pintarInteligencia(w, r, v)
		return
	}
	q, _ := url.ParseQuery(v.Volver)
	http.Redirect(w, r, enlaceDeSeguridad(q, map[string]string{"origen": ip.Unmap().String()}), http.StatusSeeOther)
}

// El botón puede consultar una IP registrada por la telemetría o por un
// control exacto del panel. La comprobación de red pública precede a esta.
func (s *Servidor) origenObservado(ip netip.Addr) bool {
	ahora := time.Now()
	if ipRegistrada(ip, s.cuarentena.Vigentes(ahora), s.lista.Vigentes(ahora), s.hallazgos.Todos()) {
		return true
	}
	for _, evento := range s.seguridad.Desde(time.Time{}) {
		if evento.Origen.Unmap() == ip && evento.Red == seguridad.RedInternet {
			return true
		}
	}
	for _, conexion := range s.conexiones.Desde(time.Time{}) {
		if conexion.Origen.Unmap() == ip {
			return true
		}
	}
	historial, _ := seguridad.LeerToques(s.rutaToques, time.Time{})
	for _, toque := range historial.Toques {
		if toque.Origen.Unmap() == ip {
			return true
		}
	}
	return false
}
