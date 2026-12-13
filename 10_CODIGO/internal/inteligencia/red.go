package inteligencia

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"net/mail"
	"net/netip"
	"net/url"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"time"
)

const (
	ripeURL        = "https://stat.ripe.net/data/"
	shodanURL      = "https://api.shodan.io/shodan/host/"
	ip2LocationURL = "https://api.ip2location.io/"
)

func consultarRIPEstat(ctx context.Context, cliente *http.Client, ip netip.Addr) (Resultado, error) {
	ctx, cancelar := context.WithTimeout(ctx, 7*time.Second)
	defer cancelar()
	q := "?" + url.Values{"resource": {ip.String()}}.Encode()
	var red struct {
		Data *struct {
			Prefix string
			ASNs   []string
		}
	}
	if err := consultarJSON(ctx, cliente, ripeURL+"network-info/data.json"+q, nil, &red); err != nil {
		return Resultado{}, err
	}
	if red.Data == nil {
		return Resultado{}, errors.New("respuesta de RIPEstat incompleta")
	}
	r := Resultado{Estado: SinDatos, Texto: "Sin anuncio BGP observado", Enlace: "https://stat.ripe.net/" + ip.String()}
	if red.Data.Prefix != "" || len(red.Data.ASNs) > 0 {
		prefijo, err := netip.ParsePrefix(red.Data.Prefix)
		if err != nil || prefijo.Bits() == 0 || !prefijo.Contains(ip) {
			return Resultado{}, errors.New("prefijo de RIPEstat ajeno a la dirección consultada")
		}
		var asns []string
		for _, valor := range red.Data.ASNs {
			if n, err := strconv.ParseUint(valor, 10, 32); err == nil && n != 0 {
				asns = append(asns, "AS"+strconv.FormatUint(n, 10))
			}
			if len(asns) == 6 {
				break
			}
		}
		if len(asns) == 0 {
			return Resultado{}, errors.New("RIPEstat devolvió un prefijo sin un ASN válido")
		}
		prefijo = prefijo.Masked()
		r.Estado, r.Texto, r.Prefijo = Disponible, prefijo.String(), &prefijo
		r.Datos = append(r.Datos, Dato{"ASN anunciante", strings.Join(asns, ", ")})
	}
	var contacto struct {
		Data *struct {
			Correos []string `json:"abuse_contacts"`
		}
	}
	if err := consultarJSON(ctx, cliente, ripeURL+"abuse-contact-finder/data.json"+q, nil, &contacto); err != nil || contacto.Data == nil {
		r.Detalle = "Contacto de abuso no disponible en esta consulta"
		return r, nil
	}
	for _, correo := range contacto.Data.Correos {
		direccion, err := mail.ParseAddress(correo)
		if err == nil && direccion.Address == correo && len(correo) <= 254 {
			r.Datos = append(r.Datos, Dato{"Contacto de abuso", correo})
		}
		if len(r.Datos) == 3 {
			break
		}
	}
	return r, nil
}

func consultarShodan(ctx context.Context, cliente *http.Client, clave string, ip netip.Addr) (Resultado, error) {
	q := url.Values{"key": {clave}, "minify": {"true"}}
	var host struct {
		IP          netip.Addr `json:"ip_str"`
		UltimaVista string     `json:"last_update"`
		Puertos     []uint16   `json:"ports"`
		Etiquetas   []string   `json:"tags"`
	}
	if err := consultarJSON(ctx, cliente, shodanURL+ip.String()+"?"+q.Encode(), nil, &host); err != nil {
		return Resultado{}, err
	}
	if host.IP.Unmap() != ip || host.Puertos == nil {
		return Resultado{}, errors.New("respuesta de Shodan incompleta o de otra dirección")
	}
	slices.Sort(host.Puertos)
	puertos := slices.Compact(host.Puertos)
	r := Resultado{Estado: Disponible, Texto: fmt.Sprintf("%d puertos registrados", len(puertos)),
		Enlace: "https://www.shodan.io/host/" + ip.String()}
	// Algunos registros de Shodan traen la hora UTC sin sufijo Z.
	fecha, err := time.Parse(time.RFC3339Nano, host.UltimaVista)
	if err != nil {
		fecha, err = time.Parse("2006-01-02T15:04:05", host.UltimaVista)
	}
	if err == nil {
		r.Observado = &fecha
	}
	var etiquetas []string
	for _, etiqueta := range host.Etiquetas {
		if etiquetaShodan.MatchString(etiqueta) && !slices.Contains(etiquetas, etiqueta) {
			etiquetas = append(etiquetas, etiqueta)
		}
		if len(etiquetas) == 6 {
			break
		}
	}
	if len(etiquetas) != 0 {
		r.Datos = append(r.Datos, Dato{"Etiquetas de Shodan", strings.Join(etiquetas, ", ")})
	}
	if len(puertos) == 0 {
		r.Estado, r.Texto = SinDatos, "Sin puertos registrados"
		return r, nil
	}
	const maximo = 12
	var visibles []string
	for _, puerto := range puertos[:min(len(puertos), maximo)] {
		visibles = append(visibles, strconv.Itoa(int(puerto)))
	}
	if len(puertos) > maximo {
		visibles = append(visibles, fmt.Sprintf("%d más", len(puertos)-maximo))
	}
	r.Datos = append(r.Datos, Dato{"Puertos observados por Shodan", strings.Join(visibles, ", ")})
	return r, nil
}

var etiquetaShodan = regexp.MustCompile(`^[a-zA-Z0-9_-]{1,32}$`)

func consultarIP2Location(ctx context.Context, cliente *http.Client, clave string, ip netip.Addr) (Resultado, error) {
	var coincidencia struct {
		IP         netip.Addr `json:"ip"`
		Proxy      *bool      `json:"is_proxy"`
		Ciudad     string     `json:"city_name"`
		Region     string     `json:"region_name"`
		CodigoPais string     `json:"country_code"`
	}
	q := url.Values{"ip": {ip.String()}}
	cabecera := http.Header{"Authorization": {"Bearer " + clave}}
	if err := consultarJSON(ctx, cliente, ip2LocationURL+"?"+q.Encode(), cabecera, &coincidencia); err != nil {
		return Resultado{}, err
	}
	if coincidencia.IP.Unmap() != ip || coincidencia.Proxy == nil {
		return Resultado{}, errors.New("respuesta de IP2Location incompleta o de otra dirección")
	}
	r := Resultado{Estado: SinDatos, Texto: "Sin coincidencia de proxy",
		Detalle: "Cobertura según el plan de IP2Location.io"}
	if *coincidencia.Proxy {
		r.Estado, r.Texto = Disponible, "Coincidencia de proxy"
	}
	if ubi := ubicacionIP2Location(coincidencia.Ciudad, coincidencia.Region, coincidencia.CodigoPais); ubi != "" {
		r.Datos = append(r.Datos, Dato{"Ubicación", ubi})
	}
	return r, nil
}

func ubicacionIP2Location(ciudad, region, codigoPais string) string {
	limpio := func(s string) string {
		s = textoAcotado(s)
		if s == "-" {
			return ""
		}
		return s
	}
	ciudad, region, codigoPais = limpio(ciudad), limpio(region), limpio(codigoPais)
	var partes []string
	if ciudad != "" {
		partes = append(partes, ciudad)
	}
	if region != "" && region != ciudad {
		partes = append(partes, region)
	}
	lugar := strings.Join(partes, ", ")
	if codigoPais != "" {
		if lugar != "" {
			return lugar + " (" + codigoPais + ")"
		}
		return codigoPais
	}
	return lugar
}
