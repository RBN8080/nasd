package inteligencia

import (
	"encoding/json"
	"errors"
	"io"
	"maps"
	"net/netip"
	"net/url"
	"os"
	"regexp"
	"slices"
	"strings"
	"sync"
	"time"

	"nasd/internal/atomico"
)

const MaxLoteANYRUN = 512 << 10
const maxIndicadoresANYRUN = 2048
const maxArchivoANYRUN = 2 << 20

var (
	ErrLoteANYRUN          = errors.New("el archivo no contiene indicadores STIX de IP con un informe de ANY.RUN")
	ErrCatalogoANYRUNLleno = errors.New("el catálogo de ANY.RUN alcanzó su límite")
	patronIPANYRUN         = regexp.MustCompile(`^\[\s*(ipv[46]-addr):value\s*=\s*'([0-9A-Fa-f:./]+)'\s*\]$`)
	informeANYRUN          = regexp.MustCompile(`^/reports/[a-z0-9][a-z0-9-]{0,159}/?$`)
	informeBlogANYRUN      = regexp.MustCompile(`^/cybersecurity-blog/[a-z0-9][a-z0-9-]{0,159}/?$`)
)

type indicadorANYRUN struct {
	IP       netip.Addr
	Informe  string
	Etiqueta string
	Desde    time.Time
	Hasta    time.Time
	Version  time.Time
	Revocado bool
}

type CoincidenciaANYRUN struct {
	Informe, Etiqueta string
	Desde, Hasta      time.Time
	Vencida           bool
}

type VistaANYRUN struct {
	Total         int
	Coincidencias []CoincidenciaANYRUN
}

// CatalogoANYRUN guarda solo los indicadores normalizados. Consultarlo no
// hace peticiones de red ni altera los controles de seguridad del NAS.
type CatalogoANYRUN struct {
	mu          sync.RWMutex
	ruta        string
	indicadores map[string]indicadorANYRUN
}

func AbrirCatalogoANYRUN(ruta string) (*CatalogoANYRUN, error) {
	c := &CatalogoANYRUN{ruta: ruta, indicadores: make(map[string]indicadorANYRUN)}
	f, err := os.Open(ruta)
	if errors.Is(err, os.ErrNotExist) {
		return c, nil
	}
	if err != nil {
		return nil, err
	}
	defer f.Close()
	b, err := io.ReadAll(io.LimitReader(f, maxArchivoANYRUN+1))
	if err != nil {
		return nil, err
	}
	if len(b) > maxArchivoANYRUN || json.Unmarshal(b, &c.indicadores) != nil || c.indicadores == nil || len(c.indicadores) > maxIndicadoresANYRUN {
		return nil, errors.New("catálogo local de ANY.RUN inválido")
	}
	return c, nil
}

func (c *CatalogoANYRUN) Importar(origen io.Reader, enlace string) (int, error) {
	if enlace != "" && !esInformeANYRUN(enlace) {
		return 0, ErrLoteANYRUN
	}
	lote, err := leerLoteANYRUN(origen, enlace)
	if err != nil {
		return 0, err
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	actualizado := maps.Clone(c.indicadores)
	cambios := 0
	for id, item := range lote {
		previo, existe := actualizado[id]
		if existe && (previo.Revocado || !item.Version.After(previo.Version)) {
			continue
		}
		actualizado[id] = item
		cambios++
	}
	if cambios == 0 {
		return 0, nil
	}
	if len(actualizado) > maxIndicadoresANYRUN {
		return 0, ErrCatalogoANYRUNLleno
	}
	b, err := json.Marshal(actualizado)
	if err != nil {
		return 0, err
	}
	if len(b) > maxArchivoANYRUN {
		return 0, ErrCatalogoANYRUNLleno
	}
	if err := atomico.Escribir(c.ruta, ".anyrun-*", func(w io.Writer) error {
		_, err := w.Write(b)
		return err
	}); err != nil {
		return 0, err
	}
	c.indicadores = actualizado
	return cambios, nil
}

func (c *CatalogoANYRUN) Ver(ip netip.Addr, ahora time.Time) *VistaANYRUN {
	if c == nil || !Publica(ip) {
		return nil
	}
	ip = ip.Unmap()
	c.mu.RLock()
	defer c.mu.RUnlock()
	v := &VistaANYRUN{}
	for _, item := range c.indicadores {
		if item.Revocado {
			continue
		}
		v.Total++
		if item.IP != ip || item.Desde.After(ahora) || !esInformeANYRUN(item.Informe) {
			continue
		}
		v.Coincidencias = append(v.Coincidencias, CoincidenciaANYRUN{Informe: item.Informe, Etiqueta: item.Etiqueta,
			Desde: item.Desde, Hasta: item.Hasta, Vencida: !item.Hasta.IsZero() && !ahora.Before(item.Hasta)})
	}
	slices.SortFunc(v.Coincidencias, func(a, b CoincidenciaANYRUN) int {
		if n := b.Desde.Compare(a.Desde); n != 0 {
			return n
		}
		return strings.Compare(a.Informe, b.Informe)
	})
	v.Coincidencias = v.Coincidencias[:min(3, len(v.Coincidencias))]
	return v
}

type objetoANYRUN struct {
	ID, Type, Pattern, Name string
	PatternType             string    `json:"pattern_type"`
	ValidFrom               time.Time `json:"valid_from"`
	ValidUntil              time.Time `json:"valid_until"`
	Modified                time.Time
	SpecVersion             string `json:"spec_version"`
	Revoked                 bool
	Labels                  []string
	Referencias             []struct{ URL string } `json:"external_references"`
}

func leerLoteANYRUN(origen io.Reader, fuente string) (map[string]indicadorANYRUN, error) {
	b, err := io.ReadAll(io.LimitReader(origen, MaxLoteANYRUN+1))
	if err != nil {
		return nil, err
	}
	var lote struct {
		Type    string
		Objects []json.RawMessage
	}
	if len(b) > MaxLoteANYRUN || json.Unmarshal(b, &lote) != nil || lote.Type != "bundle" {
		return nil, ErrLoteANYRUN
	}
	resultado := make(map[string]indicadorANYRUN)
	for _, bruto := range lote.Objects {
		var objeto objetoANYRUN
		if json.Unmarshal(bruto, &objeto) != nil || objeto.Type != "indicator" || objeto.SpecVersion != "2.1" || objeto.Modified.IsZero() {
			continue
		}
		id, ok := strings.CutPrefix(strings.ToLower(objeto.ID), "indicator--")
		if !ok || !idDeInforme.MatchString(id) {
			continue
		}
		if previo, ok := resultado[id]; ok && (previo.Revocado || !objeto.Modified.After(previo.Version)) {
			continue
		}
		if item, ok := normalizarANYRUN(objeto, fuente); ok {
			resultado[id] = item
		}
	}
	if len(resultado) == 0 {
		return nil, ErrLoteANYRUN
	}
	return resultado, nil
}

func normalizarANYRUN(o objetoANYRUN, fuente string) (indicadorANYRUN, bool) {
	r := indicadorANYRUN{Version: o.Modified, Revocado: o.Revoked}
	if r.Revocado {
		return r, true
	}
	partes := patronIPANYRUN.FindStringSubmatch(o.Pattern)
	if o.PatternType != "stix" || len(partes) == 0 || o.ValidFrom.IsZero() ||
		(!o.ValidUntil.IsZero() && !o.ValidUntil.After(o.ValidFrom)) {
		return r, false
	}
	ip, err := netip.ParseAddr(partes[2])
	if err != nil {
		prefijo, err := netip.ParsePrefix(partes[2])
		if err != nil || prefijo.Bits() != prefijo.Addr().BitLen() {
			return r, false
		}
		ip = prefijo.Addr()
	}
	if !Publica(ip) || ip.Is4() != (partes[1] == "ipv4-addr") || ip.Is4In6() {
		return r, false
	}
	for _, ref := range o.Referencias {
		if esInformeANYRUN(ref.URL) {
			fuente = ref.URL
			break
		}
	}
	if !esInformeANYRUN(fuente) {
		return r, false
	}
	r.IP, r.Informe, r.Desde, r.Hasta = ip, fuente, o.ValidFrom, o.ValidUntil
	r.Etiqueta = textoAcotado(o.Name)
	if r.Etiqueta == "" {
		r.Etiqueta = textoAcotado(strings.Join(o.Labels, ", "))
	}
	return r, true
}

func esInformeANYRUN(texto string) bool {
	if texto == "" || len(texto) > 224 {
		return false
	}
	u, err := url.Parse(texto)
	if err != nil || u.Scheme != "https" || u.User != nil || u.RawQuery != "" || u.ForceQuery || u.Fragment != "" || u.EscapedPath() != u.Path {
		return false
	}
	switch u.Host {
	case "app.any.run":
		id, ok := strings.CutPrefix(strings.TrimSuffix(u.Path, "/"), "/tasks/")
		return ok && idDeInforme.MatchString(id)
	case "intelligence.any.run":
		return informeANYRUN.MatchString(u.Path)
	case "any.run":
		return informeBlogANYRUN.MatchString(u.Path)
	}
	return false
}
