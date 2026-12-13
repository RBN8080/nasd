package inteligencia

import (
	"cmp"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/netip"
	"net/url"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"time"
)

const (
	abuseURL = "https://api.abuseipdb.com/api/v2/check"
	ianaURL  = "https://data.iana.org/rdap/"
	scanURL  = "https://urlscan.io/api/v1/search/"
)

var errRespuestaGrande = errors.New("respuesta demasiado grande")

// Taxonomía oficial de categorías de ataque de AbuseIPDB API v2 (IDs 1–23).
// https://www.abuseipdb.com/categories
var categoriasAbuseIPDB = map[int]string{
	1:  "DNS Compromise",
	2:  "DNS Poisoning",
	3:  "Fraud Orders",
	4:  "DDoS Attack",
	5:  "FTP Brute-Force",
	6:  "Ping of Death",
	7:  "Phishing",
	8:  "Fraud VoIP",
	9:  "Open Proxy",
	10: "Web Spam",
	11: "Email Spam",
	12: "Blog Spam",
	13: "VPN IP",
	14: "Port Scan",
	15: "Hacking",
	16: "SQL Injection",
	17: "Spoofing",
	18: "Brute-Force",
	19: "Bad Web Bot",
	20: "Exploited Host",
	21: "Web App Attack",
	22: "SSH",
	23: "IoT Targeted",
}

// Impide que una redirección reenvíe credenciales o indicadores a otro host.
func clienteHTTP() *http.Client {
	return &http.Client{Timeout: 5 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error {
		return http.ErrUseLastResponse
	}}
}

type errorHTTP struct {
	codigo    int
	reintento string
}

func (e errorHTTP) Error() string { return fmt.Sprintf("HTTP %d", e.codigo) }

func (e errorHTTP) hasta(ahora time.Time) time.Time {
	if segundos, err := strconv.ParseInt(e.reintento, 10, 32); err == nil && segundos > 0 {
		return ahora.Add(time.Duration(segundos) * time.Second)
	}
	if fecha, err := http.ParseTime(e.reintento); err == nil && fecha.After(ahora) {
		return fecha
	}
	return ahora.Add(time.Hour)
}

func consultarJSON(ctx context.Context, cliente *http.Client, destino string, cabeceras http.Header, resultado any) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, destino, nil)
	if err != nil {
		return err
	}
	req.Header = cabeceras.Clone()
	if req.Header == nil {
		req.Header = make(http.Header)
	}
	if req.Header.Get("Accept") == "" {
		req.Header.Set("Accept", "application/json")
	}
	res, err := cliente.Do(req)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		return errorHTTP{res.StatusCode, res.Header.Get("Retry-After")}
	}
	const tope = 1 << 20
	cuerpo, err := io.ReadAll(io.LimitReader(res.Body, tope+1))
	if err != nil {
		return err
	}
	if len(cuerpo) > tope {
		return errRespuestaGrande
	}
	return json.Unmarshal(cuerpo, resultado)
}

func decodificarJSONAcotado(ctx context.Context, cliente *http.Client, destino string, cabeceras http.Header, tope int64, resultado any) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, destino, nil)
	if err != nil {
		return err
	}
	req.Header = cabeceras.Clone()
	if req.Header == nil {
		req.Header = make(http.Header)
	}
	if req.Header.Get("Accept") == "" {
		req.Header.Set("Accept", "application/json")
	}
	res, err := cliente.Do(req)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		return errorHTTP{res.StatusCode, res.Header.Get("Retry-After")}
	}
	lr := &io.LimitedReader{R: res.Body, N: tope + 1}
	err = json.NewDecoder(lr).Decode(resultado)
	if lr.N <= 0 {
		return errRespuestaGrande
	}
	return err
}

type reporteAbuso struct {
	Categories []int `json:"categories"`
}

type respuestaAbuso struct {
	Data *struct {
		IPAddress            string         `json:"ipAddress"`
		AbuseConfidenceScore *int           `json:"abuseConfidenceScore"`
		TotalReports         *int           `json:"totalReports"`
		NumDistinctUsers     *int           `json:"numDistinctUsers"`
		UsageType            string         `json:"usageType"`
		ISP                  string         `json:"isp"`
		LastReportedAt       *time.Time     `json:"lastReportedAt"`
		Reports              []reporteAbuso `json:"reports"`
	} `json:"data"`
}

func consultarAbuso(ctx context.Context, cliente *http.Client, clave string, ip netip.Addr) (Resultado, error) {
	cabeceras := http.Header{"Key": {clave}}
	q := url.Values{"ipAddress": {ip.String()}, "maxAgeInDays": {"30"}, "verbose": {"true"}}
	var respuesta respuestaAbuso
	const topeVerbose = 6 << 20
	err := decodificarJSONAcotado(ctx, cliente, abuseURL+"?"+q.Encode(), cabeceras, topeVerbose, &respuesta)
	if errors.Is(err, errRespuestaGrande) {
		// Respaldo acotado: si una IP muy reportada supera el límite con comentarios
		// verbose, se consulta sin verbose para conservar puntuación y conteos.
		q.Del("verbose")
		respuesta = respuestaAbuso{}
		err = consultarJSON(ctx, cliente, abuseURL+"?"+q.Encode(), cabeceras, &respuesta)
	}
	if err != nil {
		return Resultado{}, err
	}
	d := respuesta.Data
	if d == nil || d.AbuseConfidenceScore == nil || d.TotalReports == nil ||
		*d.AbuseConfidenceScore < 0 || *d.AbuseConfidenceScore > 100 || *d.TotalReports < 0 {
		return Resultado{}, errors.New("respuesta de AbuseIPDB incompleta")
	}
	devuelta, err := netip.ParseAddr(d.IPAddress)
	if err != nil || devuelta.Unmap() != ip {
		return Resultado{}, errors.New("la respuesta de AbuseIPDB corresponde a otra dirección")
	}
	puntuacion := *d.AbuseConfidenceScore
	res := Resultado{
		Puntuacion: &puntuacion,
		Enlace:     "https://www.abuseipdb.com/check/" + ip.String(),
	}
	var datos []Dato
	if *d.TotalReports == 0 {
		res.Estado = SinDatos
		res.Texto = "Sin reportes en los últimos 30 días"
	} else {
		res.Estado = Disponible
		res.Texto = fmt.Sprintf("%d/100 · %d reportes", puntuacion, *d.TotalReports)
		if d.LastReportedAt != nil {
			res.UltimoReporte = *d.LastReportedAt
		}
		res.Categorias = topCategoriasAbuso(d.Reports)
		if d.NumDistinctUsers != nil && *d.NumDistinctUsers > 0 {
			unidad := "usuarios"
			if *d.NumDistinctUsers == 1 {
				unidad = "usuario"
			}
			datos = append(datos, Dato{"Reportes (30 d)", fmt.Sprintf("%d de %d %s", *d.TotalReports, *d.NumDistinctUsers, unidad)})
		} else {
			datos = append(datos, Dato{"Reportes (30 d)", strconv.Itoa(*d.TotalReports)})
		}
	}
	if uso := textoAcotado(d.UsageType); uso != "" {
		datos = append(datos, Dato{"Tipo de uso", uso})
	}
	if isp := textoAcotado(d.ISP); isp != "" {
		datos = append(datos, Dato{"ISP", isp})
	}
	res.Datos = datos
	return res, nil
}

func topCategoriasAbuso(reportes []reporteAbuso) []CategoriaAbuso {
	conteos := make(map[int]int)
	for _, rep := range reportes {
		vistas := make(map[int]struct{}, len(rep.Categories))
		for _, id := range rep.Categories {
			if _, ok := categoriasAbuseIPDB[id]; !ok {
				continue
			}
			if _, ya := vistas[id]; ya {
				continue
			}
			vistas[id] = struct{}{}
			conteos[id]++
		}
	}
	if len(conteos) == 0 {
		return nil
	}
	lista := make([]CategoriaAbuso, 0, len(conteos))
	for id, veces := range conteos {
		lista = append(lista, CategoriaAbuso{Nombre: categoriasAbuseIPDB[id], Veces: veces})
	}
	slices.SortFunc(lista, func(a, b CategoriaAbuso) int {
		if c := cmp.Compare(b.Veces, a.Veces); c != 0 {
			return c
		}
		return strings.Compare(a.Nombre, b.Nombre)
	})
	const topeCategorias = 5
	if len(lista) > topeCategorias {
		lista = lista[:topeCategorias]
	}
	return lista
}

type autoridad struct {
	prefijo netip.Prefix
	base    string
}

type directorio struct {
	autoridades []autoridad
	caduca      time.Time
}

func (d *directorio) cargar(ctx context.Context, cliente *http.Client, familia string, ahora time.Time) error {
	if ahora.Before(d.caduca) {
		return nil
	}
	var registro struct{ Services [][][]string }
	if err := consultarJSON(ctx, cliente, ianaURL+familia+".json", nil, &registro); err != nil {
		return err
	}
	var autoridades []autoridad
	for _, servicio := range registro.Services {
		if len(servicio) != 2 {
			continue
		}
		for _, entrada := range servicio[1] {
			base, err := url.Parse(entrada)
			if err != nil || base.Scheme != "https" || base.Hostname() == "" || base.Port() != "" ||
				base.User != nil || base.RawQuery != "" || base.Fragment != "" || !strings.HasSuffix(base.Path, "/") {
				continue
			}
			for _, cidr := range servicio[0] {
				if prefijo, err := netip.ParsePrefix(cidr); err == nil {
					autoridades = append(autoridades, autoridad{prefijo.Masked(), base.String()})
				}
			}
			break // La primera URL HTTPS válida es la preferida por IANA.
		}
	}
	if len(autoridades) == 0 {
		return errors.New("directorio RDAP vacío")
	}
	d.autoridades, d.caduca = autoridades, ahora.Add(24*time.Hour)
	return nil
}

func (d *directorio) base(ip netip.Addr) string {
	var base string
	maximo := -1
	for _, a := range d.autoridades {
		if a.prefijo.Bits() > maximo && a.prefijo.Contains(ip) {
			maximo, base = a.prefijo.Bits(), a.base
		}
	}
	return base
}

func (d *directorio) consultar(ctx context.Context, cliente *http.Client, ip netip.Addr, ahora time.Time) (Resultado, error) {
	familia := "ipv6"
	if ip.Is4() {
		familia = "ipv4"
	}
	if err := d.cargar(ctx, cliente, familia, ahora); err != nil {
		return Resultado{}, err
	}
	base := d.base(ip)
	if base == "" {
		return Resultado{Estado: SinDatos, Texto: "Sin registro regional para esta dirección"}, nil
	}
	var r struct {
		StartAddress netip.Addr
		EndAddress   netip.Addr
		Name         string
		Handle       string
	}
	if err := consultarJSON(ctx, cliente, base+"ip/"+ip.String(), http.Header{"Accept": {"application/rdap+json"}}, &r); err != nil {
		return Resultado{}, err
	}
	if r.StartAddress.BitLen() != ip.BitLen() || r.EndAddress.BitLen() != ip.BitLen() ||
		r.StartAddress.Compare(ip) > 0 || r.EndAddress.Compare(ip) < 0 {
		return Resultado{}, errors.New("rango RDAP ajeno a la dirección consultada")
	}
	nombre := r.Name
	if nombre == "" {
		nombre = r.Handle
	}
	return Resultado{Estado: Disponible, Texto: r.StartAddress.String() + " – " + r.EndAddress.String(), Detalle: textoAcotado(nombre)}, nil
}

func consultarHistorial(ctx context.Context, cliente *http.Client, clave string, ip netip.Addr) (Resultado, error) {
	// Las comillas evitan que los dos puntos de IPv6 se lean como operadores.
	const topeInformes = 3
	q := url.Values{"q": {"page.ip:\"" + ip.String() + "\""}, "size": {strconv.Itoa(topeInformes)}}
	var r struct {
		Total   *int
		HasMore bool `json:"has_more"`
		Results []struct {
			Task struct {
				UUID string
				Time string
			}
			Page struct {
				IP     string
				Domain string
			}
		}
	}
	err := consultarJSON(ctx, cliente, scanURL+"?"+q.Encode(), http.Header{"Api-Key": {clave}}, &r)
	if err != nil {
		return Resultado{}, err
	}
	if r.Total == nil || *r.Total < 0 {
		return Resultado{}, errors.New("respuesta de urlscan incompleta")
	}
	if *r.Total == 0 {
		return Resultado{Estado: SinDatos, Texto: "Sin análisis archivados para esa IP"}, nil
	}
	total := strconv.Itoa(*r.Total)
	if *r.Total >= 10000 && r.HasMore {
		total += "+"
	}
	res := Resultado{Estado: Disponible, Texto: total + " análisis archivados",
		Detalle: "Coincidencias por IP del sitio analizado"}
	for _, analisis := range r.Results {
		devuelta, err := netip.ParseAddr(analisis.Page.IP)
		dominio := textoAcotado(analisis.Page.Domain)
		if err != nil || devuelta.Unmap() != ip || dominio == "" || !idDeInforme.MatchString(analisis.Task.UUID) {
			continue
		}
		fecha, _ := time.Parse(time.RFC3339Nano, analisis.Task.Time)
		res.Informes = append(res.Informes, InformeWeb{dominio, fecha,
			"https://urlscan.io/result/" + analisis.Task.UUID + "/"})
		if len(res.Informes) == topeInformes {
			break
		}
	}
	return res, nil
}

var idDeInforme = regexp.MustCompile(`(?i)^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$`)

func textoAcotado(texto string) string {
	r := []rune(strings.TrimSpace(texto))
	if len(r) > 120 {
		return string(r[:120])
	}
	return string(r)
}
