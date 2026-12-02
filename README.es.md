[English](README.md) · Español

# nasd — NAS autoalojado

Servidor de archivos para Linux ARM64, con acceso por Samba (SMB) y una
interfaz web propia. Incluye cuentas con almacenamiento separado, consola de
administración y un cliente de respaldo para Windows. El servicio usa Go sin
módulos externos y dos auxiliares opcionales en C.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/diagramas/nodo-dark.svg">
  <img alt="Arquitectura del nodo: accesos, cortafuegos, servicios y almacenamiento" src="docs/diagramas/nodo-light.svg">
</picture>

## Componentes

| Ruta | Función |
|---|---|
| `10_CODIGO/cmd/nasd` | Servicio web, sesiones y almacenamiento |
| `10_CODIGO/internal/seguridad` | Clasificación del origen, límites de tasa, cuarentena y registro de rechazos |
| `10_CODIGO/internal/geoip` | Consulta local de país y sistema autónomo (ASN) |
| `10_CODIGO/internal/aviso` | Avisos con severidad y deduplicación |
| `10_CODIGO/nas-miniatura` | Extracción de miniaturas EXIF sin decodificar la imagen |
| `10_CODIGO/nas-sensor` | Observación de paquetes |
| `20_APROVISIONAMIENTO` | Instalación, configuración y verificaciones del nodo |
| `30_CLIENTE_RESPALDO` | Respaldo programado, copia a disco frío y recuperación |

## La interfaz

Explora la consola de escritorio y móvil en [**La interfaz**](docs/INTERFAZ.md),
con vistas completas, datos ficticios y la cinta de actividad en movimiento.

## Control de acceso

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/diagramas/clasificacion-dark.svg">
  <img alt="Clasificación del origen y restricciones del superusuario" src="docs/diagramas/clasificacion-light.svg">
</picture>

El servidor combina autenticación, permisos de cuenta y origen de red. El
superusuario solo puede mover, renombrar, borrar y administrar cuentas desde
los orígenes internos admitidos. Las cuentas normales operan sobre su propio
almacenamiento. Un origen desconocido no concede acceso administrativo interno.

## Acceso remoto

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/diagramas/acceso-remoto-dark.svg">
  <img alt="Acceso opcional mediante WireGuard o HTTPS, con DNS dinámico y certificados DNS-01" src="docs/diagramas/acceso-remoto-light.svg">
</picture>

WireGuard permite acceder a la web y a SMB a través del túnel. HTTPS ofrece
acceso directo a la web mediante IPv6; conserva la clasificación del origen y
sus restricciones. Ambos requieren configuración propia de red y dominio.
DNS-01 valida el certificado mediante registros DNS.

## Compilación y verificación

Requiere Go 1.25 o posterior; `go.mod` declara también la cadena de herramientas
preferida. Para compilar en otra plataforma, usar `GOOS=linux GOARCH=arm64`.

```sh
cd 10_CODIGO
go build ./cmd/nasd
make verificar
```

`make verificar` comprueba formato, análisis estático y pruebas del servicio;
el análisis con `staticcheck` se dirige a `linux/arm64`. Incluye pruebas C con
ASan/UBSan cuando está disponible la cadena de C. `make carreras` ejecuta el
detector de carreras. Las pruebas del cliente Windows se documentan en su guía.

## Instalación

El aprovisionamiento está orientado a Raspberry Pi OS o Debian con systemd y
un disco de datos externo. Se declaran la red, la dirección del nodo, la
interfaz, el disco, su modelo y la red del túnel en `/etc/nas/ajustes.conf`.
El servicio se configura en `/etc/nasd/nasd.toml`; las credenciales van aparte.

- [Instalación del nodo](20_APROVISIONAMIENTO/LEEME.md)
- [Servicio y despliegue](10_CODIGO/LEEME.md)
- [Cliente de respaldo para Windows](30_CLIENTE_RESPALDO/LEEME.md)
- [Política de seguridad](SECURITY.md)

## Mantenimiento

La documentación describe las capacidades del código publicado. Los ejemplos
y las capturas utilizan datos de demostración. Los comentarios pueden citar
decisiones de diseño privadas que no forman parte de este repositorio.

Los cambios se verifican según su alcance y actualizan solo la documentación
afectada, siguiendo los criterios de claridad de
[GitHub](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/about-readmes)
y [DORA](https://dora.dev/capabilities/documentation-quality/).

## Licencia

**Todos los derechos reservados. No se concede licencia sobre el código propio.**

Material de terceros: Inter y Roboto Mono bajo [SIL OFL 1.1](docs/OFL.txt);
cartografía de [Natural Earth](https://www.naturalearthdata.com/about/terms-of-use/)
en dominio público. La base descargable de [IPtoASN](https://iptoasn.com/)
se publica bajo PDDL 1.0.
