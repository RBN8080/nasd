# 30_CLIENTE_RESPALDO — el esqueleto

| Campo | Valor |
|---|---|
| **Qué es** | El código del cliente de respaldo de Windows hacia el nodo |
| **Contrato** | `../30_CLIENTE_RESPALDO.md` v1.32.0. **Ahí está todo el diseño**; aquí solo vive la implementación |
| **Estado** | **En producción.** Fases 0 a 4 cerradas. Desde el **2026-09-03** el respaldo lo lanza el Programador de tareas y termina solo — antes de esa fecha ninguna corrida programada había llegado a ejecutarse (§12.vicies) |
| **Lenguaje** | PowerShell (Windows) y bash (nodo) — §16.bis |

> **Este directorio no se diseña, se implementa.** El contrato se cerró tras
> cinco iteraciones con el responsable y cada decisión de §3 a §10 ya fue
> discutida y descartada su alternativa. Si algo de aquí parece que le falta una
> decisión, la decisión está en el contrato — búscala antes de inventarla.

---

## Qué hay, y qué gobierna a cada cosa

```
30_CLIENTE_RESPALDO/
│
├── 1-Interfaz/           dos capas de lectura, y NINGUNA es el único camino:
│   │                     el motor tiene que correr sin menú y sin icono desde
│   │                     la tarea programada, o nada se podría automatizar
│   ├── estado.cmd        §9    la ventana de estado
│   ├── tablero.ps1       §10.1 el menú de opciones
│   ├── vivo.ps1          §10.1 lanzar, seguir en vivo, detener y reintentar
│   ├── operacion.ps1     §10.1 corre una opción entera en su propio proceso
│   ├── panel.ps1         §10.1 el tablero con Spectre, si hay PowerShell 7 (ADR-0097)
│   └── indicador.ps1     §10.2 el icono de la barra
│
├── 2-Nucleo/
│   ├── respaldo.ps1      §4 §7 §8   EL MOTOR, freno y centinelas
│   ├── clasificar.ps1    §3         qué se respalda y cómo
│   ├── verificar.ps1     §9         los tres niveles de certeza
│   ├── recuperar.ps1     §9         lo que deja a medias una copia cortada
│   ├── semilla.ps1       §5         la lista, no los programas
│   ├── notificar.ps1     §11        la costura con el nodo
│   ├── testigo.ps1       §13.3      mismo sistema que ADR-0074, otro reloj
│   └── comun.ps1         §16.bis    atómico, registro, configuración
│
└── 3-Config/
    └── respaldo.jsonc    §3.5 §6    LA TABLA DEL CONTRATO, legible por máquina
```

**§15 criterio 12: clonar esto en otra máquina debe funcionar cambiando SOLO
`3-Config/`.** Nada específico de EQUIPO-01 vive fuera de ahí.

---

## El menú (desde el 2026-11-29)

Cada opción es un objetivo y sus pasos van dentro. Ningún submenú pasa de tres
opciones y ninguna es «simular» o «actualizar».

| Opción | Qué hace al pulsarla |
|---|---|
| `[1]` Respaldar ahora | Arregla lo que dejó a medias una copia cortada, copia al NAS y relee lo copiado. Sin preguntas: es lo mismo que hace la tarea tres veces al día |
| `[2]` Copia fría | `[1]` copiar PC, NAS y VMs al USB (espera a que se conecte; nunca borra) · `[2]` comprobarlo a fondo y, si algo está roto, reescribirlo con su original |
| `[3]` Máquinas virtuales | `[1]` guardar en el NAS (si alguna VM hay que leerla antes en la Pi, lo ofrece) · `[2]` comprobar a fondo la copia del NAS en la Pi |
| `[4]` Recuperación | `[1]` actualizar la semilla y comprobar que se lee · `[2]` anotar un ensayo de restauración (criterio 11) |
| `[5]` `[6]` | Programación y diagnóstico, como estaban |

Lo que escribe corre en su propio PowerShell (`operacion.ps1`) y se ve en vivo:
cada paso con su estado, la barra con su cifra y lo último del registro.
`[0]` vuelve al menú y la copia sigue sola; `[D]` la detiene. Detener cuenta
como un apagón anotado: la siguiente `[1]` o `[2]` arregla primero lo que quedó
a medias (`recuperar.ps1`). Si algo falla: reintentar o ver qué pasó.

Por qué así: elegir cuesta más cuantas más opciones hay (Hick 1952, Hyman
1953) y la memoria de trabajo sostiene unas cuatro cosas (Cowan 2001); una
confirmación que sale siempre se acepta sin leer (Akhawe y Felt 2013); sin
respuesta en diez segundos la persona deja de saber si esto trabaja (Nielsen
1993) y una barra con porcentaje real la tranquiliza (Myers 1985); parar
como si fuera un apagón y recuperarse al arrancar es más fiable que un camino
de salida propio (Candea y Fox, «Crash-only software», 2003). El detalle está
en la cabecera de `1-Interfaz/vivo.ps1`.

**§15 criterio 13: ninguna credencial en este repositorio.** La conexión al nodo
va por el Administrador de credenciales de Windows; la URL del testigo también.

---

## Las tres cosas que hay que saber antes de escribir una línea

**1. La deuda de §8 se paga antes de la primera corrida, no después.** El árbol
del nodo lo pobló una persona el 2026-09-02, no el motor. `Documents` y `dev`
son **clase B, o sea espejo**: la primera corrida real compara lo que hay allí
contra `respaldo.jsonc` y **borra lo que no coincida**. El bloque
`deudaPrimeraCorrida` de la configuración lleva las siete raíces con sus cifras
exactas; el motor las comprueba y aborta si no dan.

**2. Se prueba con basura antes que en vivo.** Los criterios 2, 3, 5 y 6 de §15
—borrar en clase A, borrar en clase B, tocar un centinela, simular un cambio
masivo— **hay que romperlos a propósito**, y eso no se hace sobre archivos
vivos. Primero carpetas de prueba con archivos de mentira; después en vivo.

**3. Los `.ps1` van sin acentos, y no es descuido.** El repositorio va en LF y
sin BOM (`.gitattributes`), y **PowerShell 5.1 lee un `.ps1` sin BOM como ANSI**:
los acentos salen rotos. Es la misma razón por la que `.gitmessage` está escrito
sin acentos. Los acentos viven en los `.md`, y en los comentarios del `.jsonc`
que siempre se lee con `-Encoding UTF8` explícito.

Los `.cmd` son el caso contrario y llevan su excepción en `.gitattributes`:
`cmd.exe` con finales LF rompe en `goto` y en los bloques de varias líneas.

---

## Trampas ya pagadas — no volver a pisarlas

Salen de §12.septies, §12.quinquies y §12.vicies, y cada una costó tiempo real.

| Trampa | La lección |
|---|---|
| Una ruta UNC perdió una barra y `\\192.168.1.38\…` quedó `\192.168.1.38\…`, que Windows resuelve **relativo a `C:`**. Los 27 508 archivos se copiaron a `C:\192.168.1.38\` y **al nodo no llegó ni uno** | **Abortar si el destino no es UNC y el nodo no responde.** Y una velocidad que no cuadra con lo medido es un fallo hasta que se demuestre lo contrario: 560 MB/s sobre un enlace de 13.4 fue la primera señal |
| Sin `/XJ`, robocopy sigue las junctions de `Documents` a `Music`, `Pictures` y `Videos`, y arrastra los 60 GB del drone por la puerta de atrás | `/XJ` **no es opcional.** Por poco no se pone |
| Robocopy devolvió **código 1** y una herramienta dio la copia por fallida. El 1 significa *«se copiaron archivos correctamente»* | Es un **mapa de bits**: **0–7 correcto, ≥ 8 error** |
| Un cotejo de huellas dio «27 508 diferencias» que eran cero: PowerShell escribe MD5 en mayúsculas, `md5sum` en minúsculas | **Normalizar los dos lados antes de comparar.** Un cotejo 100 % distinto casi nunca es un desastre: casi siempre es formato |
| Un proceso `md5sum` por archivo proyectaba **49 min** en el Pi; por lotes de 500 fueron minutos | Sobre un Pi **domina el coste de arrancar procesos** cuando los archivos son pequeños |
| Se leyó en línea recta contra un sector muerto: **26 minutos para avanzar 1 MB**, sin saber que detrás había 1.85 GiB legibles | Ante un archivo que no se copia, **sondear antes de insistir** |
| La tarea llevaba `-Confirm:$false` **detrás de `-File`**. Con `-File`, PowerShell 5.1 pasa lo que va detrás **como texto literal**: llega la cadena `"$false"`, no se puede enlazar al `[switch]`, y el guion muere **antes de su primera línea**. Las tres ventanas del 2026-09-03 dispararon y **no hubo ni una copia en todo el día** | Una línea de mando **no se comprueba mirándola, se comprueba ejecutándola**. El mismo argumento funciona con el operador `&` —ahí `$false` sí se evalúa— y por eso pasaba en las pruebas, que invocaban el motor en proceso |
| `conhost --headless` **devuelve 0 pase lo que pase con el hijo**. El Programador anotó `LastTaskResult 0`, `State Ready` y `NumberOfMissedRuns 0` mientras el motor moría tres veces seguidas | **El código de salida de esa tarea no es prueba de nada.** Lo que no se puede falsear es el rastro: si el Programador dice que arrancó a una hora y `ESTADO.txt` no tiene nada de esa hora en adelante, el motor no corrió |
