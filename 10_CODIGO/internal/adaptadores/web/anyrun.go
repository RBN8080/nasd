package web

import (
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/netip"
	"net/url"
	"strings"

	"nasd/internal/inteligencia"
	"nasd/internal/seguridad"
)

func (s *Servidor) importarANYRUN(w http.ResponseWriter, r *http.Request) {
	ip, err := netip.ParseAddr(r.URL.Query().Get("ip"))
	if err != nil || s.anyrun == nil || !inteligencia.Publica(ip) || !s.origenObservado(ip.Unmap()) {
		http.NotFound(w, r)
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, inteligencia.MaxLoteANYRUN+(16<<10))
	mr, err := r.MultipartReader()
	if err != nil {
		http.Error(w, "se esperaba un archivo STIX", http.StatusBadRequest)
		return
	}
	// El formulario coloca el testigo antes del archivo, igual que la subida
	// multipart de archivos del NAS. El cuerpo no se vuelca a disco temporal.
	parte, err := mr.NextPart()
	var testigo []byte
	if err == nil && parte.FormName() == "csrf" {
		testigo, err = io.ReadAll(io.LimitReader(parte, 257))
	}
	cookie, errCookie := r.Cookie(nombreCookie)
	if err != nil || errCookie != nil || !s.sesiones.CsrfValido(cookie.Value, string(testigo)) {
		marcarRechazo(r, seguridad.TestigoCSRF)
		http.Error(w, "petición no autorizada", http.StatusForbidden)
		return
	}
	parte, err = mr.NextPart()
	if err != nil || parte.FormName() != "informe" {
		http.Error(w, "falta el campo informe", http.StatusBadRequest)
		return
	}
	informe, err := io.ReadAll(io.LimitReader(parte, 225))
	if err != nil || len(informe) > 224 {
		http.Error(w, "enlace de informe inválido", http.StatusBadRequest)
		return
	}
	parte, err = mr.NextPart()
	if err != nil || parte.FormName() != "archivo" || parte.FileName() == "" {
		http.Error(w, "falta el archivo STIX", http.StatusBadRequest)
		return
	}
	cambios, err := s.anyrun.Importar(parte, strings.TrimSpace(string(informe)))
	v := s.inteligenciaDe(ip.Unmap(), s.csrfDe(r), r.URL.Query().Get("volver"))
	switch {
	case errors.Is(err, inteligencia.ErrLoteANYRUN):
		v.AvisoANYRUN = "Archivo no importado. Se requiere un STIX 2.1 de hasta 512 KiB con IP exactas y referencia a ANY.RUN."
	case errors.Is(err, inteligencia.ErrCatalogoANYRUNLleno):
		v.AvisoANYRUN = "Archivo no importado. El catálogo de ANY.RUN alcanzó su límite."
	case err != nil:
		s.reg.Warn("no se pudo guardar el catálogo de ANY.RUN", "error", err)
		v.AvisoANYRUN = "No se pudo guardar el archivo de ANY.RUN."
	case cambios == 0:
		v.AvisoANYRUN = "El archivo ya está incorporado o contiene versiones anteriores."
	default:
		v.AvisoANYRUN = fmt.Sprintf("Indicadores de ANY.RUN incorporados o actualizados · %d", cambios)
	}
	if r.Header.Get("X-NAS-Inteligencia") == "1" {
		s.pintarInteligencia(w, r, v)
		return
	}
	if err != nil {
		http.Error(w, v.AvisoANYRUN, http.StatusBadRequest)
		return
	}
	q, _ := url.ParseQuery(v.Volver)
	http.Redirect(w, r, enlaceDeSeguridad(q, map[string]string{"origen": ip.Unmap().String()}), http.StatusSeeOther)
}
