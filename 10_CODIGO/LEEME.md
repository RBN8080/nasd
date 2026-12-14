# Servicio y despliegue

`nasd` es el servicio web en Go, sin módulos externos. Requiere Go 1.25 o
posterior; la cadena preferida se declara en `go.mod`.

## Compilación

Desde esta carpeta:

```sh
go build ./cmd/nasd
```

Para Linux ARM64 desde otra plataforma:

```sh
CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go build -trimpath -ldflags="-s -w" -o nasd ./cmd/nasd
```

Los auxiliares opcionales se compilan con `zig cc`:

```sh
make compilar-miniatura
make compilar-sensor
```

Sin `nas-miniatura` no se generan miniaturas EXIF; sin `nas-sensor` no se
observan paquetes. El servicio de archivos funciona sin ambos.

## Verificación

```sh
make verificar
make carreras
```

La primera orden comprueba formato, `go vet`, pruebas y `staticcheck` para
`linux/arm64`. Las pruebas C usan ASan/UBSan cuando la cadena está disponible;
su omisión se informa. La segunda ejecuta el detector de carreras. En Windows,
el Makefile utiliza WSL para las pruebas que lo requieren.

## Configuración

El ejemplo comentado está en [despliegue/nasd.toml.ejemplo](despliegue/nasd.toml.ejemplo).
El instalador crea `/etc/nasd/nasd.toml`. Declarar `red.lan` si la red no es el
`/24` inferido de la dirección IPv4 de escucha, y mantener `red.tunel` alineado
con el aprovisionamiento. Los prefijos IPv6 locales se aprenden al arrancar.

La credencial del superusuario se entrega mediante `LoadCredential=` de
systemd. Las cuentas normales tienen almacenamiento separado. La escucha TLS
es solo IPv6 y requiere el par de certificado y clave configurado.

## Despliegue

La [primera instalación](../20_APROVISIONAMIENTO/LEEME.md) configura el nodo.
Para actualizar uno ya preparado:

```sh
make desplegar
```

Requiere el árbol Git limpio, las herramientas del Makefile y el alias SSH
`rpi` configurado para el destino. Conserva el binario anterior, compara las
huellas de los archivos enviados y reinicia el servicio. `make volver`
recupera la versión anterior.

Los comentarios pueden citar decisiones de diseño privadas; esas referencias
no forman parte de esta publicación.
