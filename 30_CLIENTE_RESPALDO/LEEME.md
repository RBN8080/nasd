# Cliente de respaldo para Windows

Cliente en PowerShell 5.1 o posterior. Copia al NAS por SMB, comprueba los
archivos y permite mantener una copia adicional en disco frío. Las rutas,
exclusiones y destinos se declaran en `3-Config/respaldo.jsonc`.

## Instalación

Desde esta carpeta, sustituir el nombre de ejemplo por el destino propio:

```powershell
.\Instalar.ps1 -Nodo nas.example.org
```

El instalador crea la configuración y registra las tareas para el usuario
actual. La credencial SMB se guarda en el Administrador de credenciales de
Windows. Revisar las raíces antes de la primera corrida: las de clase B son
espejos y pueden borrar archivos sobrantes en el destino.

La plantilla deja los centinelas vacíos. Para usar esa comprobación hay que
crear los archivos y declarar sus huellas SHA-256. Los centinelas y los límites
de cambios detectan algunas alteraciones; no garantizan protección frente a
ransomware.

## Uso

Abrir `1-Interfaz/estado.cmd` para la consola:

| Opción | Función |
|---|---|
| `[1]` Respaldar ahora | Recuperar una copia interrumpida, copiar al NAS y comprobar lo copiado |
| `[2]` Copia fría | Copiar al disco externo o verificar su contenido |
| `[3]` Máquinas virtuales | Guardar y verificar las máquinas configuradas |
| `[4]` Recuperación | Actualizar la semilla o registrar un ensayo de restauración |
| `[5]` Programación | Consultar y ajustar las tareas |
| `[6]` Diagnóstico | Revisar el estado y los resultados |

Las operaciones muestran su progreso. `[0]` vuelve al menú mientras siguen;
`[D]` las detiene. La siguiente copia procesa lo que quedó interrumpido.
El motor también funciona sin la consola desde las tareas programadas.

La copia fría depende de los destinos configurados y de que el disco esté
conectado. Una copia verificada no sustituye un ensayo de restauración.

## Estructura

| Carpeta | Contenido |
|---|---|
| `1-Interfaz` | Consola, indicador y tareas programadas |
| `2-Nucleo` | Copia, verificación, recuperación y módulo compartido |
| `3-Config` | Configuración y plantillas de recuperación |
| `4-Pruebas` | Comprobaciones estructurales, análisis y pruebas |

## Verificación

```powershell
.\4-Pruebas\Invoke-Calidad.ps1 -IncluirBateria
```

La batería usa archivos de prueba y un recurso UNC local. Consultar su ayuda
para los requisitos. PSScriptAnalyzer y Pester se ejecutan si están instalados;
las omisiones se informan. Los guiones PowerShell se mantienen sin acentos y
sin BOM por compatibilidad con Windows PowerShell 5.1.
