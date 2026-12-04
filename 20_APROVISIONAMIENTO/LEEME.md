# Aprovisionamiento del nodo

Guiones para Raspberry Pi OS o Debian con systemd. `instalar.sh` ordena los
pasos y comprueba requisitos antes de ejecutarlos. La instalación inicial
incluye formatear el disco seleccionado y aplicar el cortafuegos; ambos pasos
piden confirmación.

## Instalación local

Desde esta carpeta, editar los seis valores de
[ajustes.conf.ejemplo](ajustes.conf.ejemplo) para la instalación de destino:

```sh
sudo install -d -m 0755 /etc/nas
sudo cp ajustes.conf.ejemplo /etc/nas/ajustes.conf
sudo nano /etc/nas/ajustes.conf
sudo ./instalar.sh
```

| Parámetro | Contenido |
|---|---|
| `RED` | Prefijo de la red local |
| `NODO_IP` | Dirección IPv4 fija del nodo |
| `INTERFAZ` | Interfaz de red |
| `DISCO` | Dispositivo que se formateará |
| `DISCO_MODELO` | Modelo esperado del disco |
| `RED_TUNEL` | Prefijo privado de WireGuard |

El servicio necesita un binario en `/tmp/nasd` o Go instalado para compilarlo.
Si faltan ambos, el instalador indica cómo compilar y copiar el binario.
Las credenciales se introducen en el nodo con `07_credencial_web.sh`.

Tras corregir un paso fallido, retomar con `sudo ./instalar.sh --desde NN`,
usando el prefijo indicado por el error. No repetir el formateo de un disco
que ya contiene datos.

## Acceso remoto opcional

Los nombres se declaran en `/etc/nas/dominios.conf`, a partir de
[dominios.conf.ejemplo](dominios.conf.ejemplo). La integración DNS/ACME utiliza
[dominio.toml.ejemplo](dominio.toml.ejemplo) y credenciales separadas.

`23_dominio_njalla.sh --instalar` instala la integración sin activar el
temporizador ni emitir certificados. Hay que completar y verificar el dominio,
los permisos DNS, el certificado y los ganchos antes de activar el acceso.
Con esos requisitos preparados, `sudo ./instalar.sh --remoto` configura
WireGuard, mantenimiento de NAT y las reglas y el servicio asociados.
La configuración del router se realiza aparte. La web HTTPS utiliza IPv6.

## Componentes opcionales

| Guion | Función |
|---|---|
| `16_ipv6_estable.sh` | Dirección IPv6 estable |
| `18_geoip.sh` | Base local de país y ASN; renovación cada 15 días, con comprobación horaria |
| `19_sensor.sh` | Sensor de paquetes; requiere el auxiliar compilado |
| `20_avisos.sh` · `21_avisos_asistido.sh` | Canal de avisos y testigo de disponibilidad externo |
| `22_privilegio_minimo_respaldo.sh` | Recurso SMB separado para respaldo |
| `24_respaldo_correo.sh` | Copia y verificación de paquetes de respaldo de correo |

Consultar la cabecera de cada guion para sus requisitos y verificaciones.
El orquestador no ejecuta todos los componentes opcionales.
