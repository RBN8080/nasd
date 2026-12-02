English · [Español](README.es.md)

# nasd — self-hosted NAS

A file server for Linux ARM64, with Samba (SMB) access and its own web
interface. It includes accounts with separate storage, an administration
console and a Windows backup client. The service uses Go without external
modules and two optional C helpers.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/diagramas/nodo-dark.svg">
  <img alt="Node architecture: access paths, firewall, services and storage" src="docs/diagramas/nodo-light.svg">
</picture>

## Components

| Path | Role |
|---|---|
| `10_CODIGO/cmd/nasd` | Web service, sessions and storage |
| `10_CODIGO/internal/seguridad` | Origin classification, rate limits, quarantine and rejection log |
| `10_CODIGO/internal/geoip` | Local country and autonomous system (ASN) lookup |
| `10_CODIGO/internal/aviso` | Alerts with severity and deduplication |
| `10_CODIGO/nas-miniatura` | EXIF thumbnail extraction without decoding the image |
| `10_CODIGO/nas-sensor` | Packet observation |
| `20_APROVISIONAMIENTO` | Node installation, configuration and verification |
| `30_CLIENTE_RESPALDO` | Scheduled backup, cold-disk copy and recovery |

## The interface

Explore the desktop and mobile console in [**The interface**](docs/INTERFACE.md),
with complete views, synthetic data and the activity ticker in motion.
The product interface is in Spanish.

## Access control

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/diagramas/clasificacion-dark.svg">
  <img alt="Origin classification and superuser restrictions" src="docs/diagramas/clasificacion-light.svg">
</picture>

The server combines authentication, account permissions and network origin.
The superuser can move, rename, delete and administer accounts only from
accepted internal origins. Regular accounts operate within their own storage.
An unknown origin does not grant internal administrative access.

## Remote access

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/diagramas/acceso-remoto-dark.svg">
  <img alt="Optional WireGuard or HTTPS access, with dynamic DNS and DNS-01 certificates" src="docs/diagramas/acceso-remoto-light.svg">
</picture>

WireGuard provides web and SMB access through the tunnel. HTTPS provides
direct web access over IPv6, retaining origin classification and its
restrictions. Both require deployment-specific network and domain
configuration. DNS-01 validates certificates through DNS records.

## Build and verification

Requires Go 1.25 or later; `go.mod` also declares the preferred toolchain.
To build on another platform, use `GOOS=linux GOARCH=arm64`.

```sh
cd 10_CODIGO
go build ./cmd/nasd
make verificar
```

`make verificar` checks formatting, static analysis and service tests;
`staticcheck` targets `linux/arm64`. It includes C tests with ASan/UBSan when
the C toolchain is available. `make carreras` runs the race detector.
Windows client tests are documented in its guide.

## Installation

Provisioning targets Raspberry Pi OS or Debian with systemd and an external
data disk. Declare the network, node address, interface, disk, disk model and
tunnel network in `/etc/nas/ajustes.conf`. The service configuration lives in
`/etc/nasd/nasd.toml`; credentials are supplied separately.

- [Node installation](20_APROVISIONAMIENTO/LEEME.md)
- [Service and deployment](10_CODIGO/LEEME.md)
- [Windows backup client](30_CLIENTE_RESPALDO/LEEME.md)
- [Security policy](SECURITY.md)

## Maintenance

The documentation describes the capabilities of the published code. Examples
and screenshots use demonstration data. Comments may cite private design
decisions that are not included in this repository.

Changes are verified according to their scope and update only the affected
documentation, following the clarity guidance from
[GitHub](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/about-readmes)
and [DORA](https://dora.dev/capabilities/documentation-quality/).

## License

**All rights reserved. No license is granted for the original code.**

Third-party material: Inter and Roboto Mono under [SIL OFL 1.1](docs/OFL.txt);
[Natural Earth](https://www.naturalearthdata.com/about/terms-of-use/) map data
in the public domain. The downloadable [IPtoASN](https://iptoasn.com/)
database is published under PDDL 1.0.
