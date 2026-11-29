#Requires -Version 5.1
<#
    .SYNOPSIS
        El menu de opciones sobre la ventana de estado.

    .DESCRIPTION
        Contrato: 30_CLIENTE_RESPALDO.md seccion 10.1.

        NINGUNA INTERFAZ ES EL UNICO CAMINO: el motor tiene que correr sin menu
        y sin icono desde la tarea programada, o nada se podria automatizar
        (seccion 10). Este archivo NO contiene logica de respaldo: llama al
        motor, igual que lo llamaria la tarea.

        SUPERFICIE DE ATAQUE: ninguna nueva. Proceso local, sesion del usuario,
        sin puerto ni servicio. Lo que pudiera ejecutar el menu ya podia
        ejecutar el respaldo.

        EL RIESGO REAL ES OTRO: que el menu permita debilitar la proteccion sin
        que se note. Por eso el reparto NO es negociable, y este archivo lo
        respeta por omision:

          DESDE EL MENU              SOLO EDITANDO respaldo.jsonc
          pausar raices              UMBRAL DEL FRENO
          verbosidad                 CENTINELAS
          lanzar acciones            POLITICA DE BORRADO
          re-registrar la tarea      CLASES
                                     VENTANAS DE CORRIDA

        La ventana los ENSENA todos para que se puedan mirar, y dice donde se
        cambian. Ver no es poder cambiar.

        "HORA DE CORRIDA" CAMBIO DE COLUMNA AL CERRAR EL PENDIENTE 26, y no es
        un detalle. Cuando habia UNA hora, cambiarla era elegir un momento del
        dia. Ahora son TRES VENTANAS SACADAS DE UNA MEDICION de 30 dias, y de
        ellas cuelgan el umbral del icono, el ambar de la tabla y lo que espera
        el testigo: juntarlas o moverlas a ojo degrada la proteccion sin que se
        note, que es justo el riesgo que la seccion 10.1 nombra al partir el
        reparto en dos. Lo que si queda en el menu es RE-REGISTRAR LA TAREA, que
        es lo que hay que hacer despues de editar el archivo. Queda anotado en el
        contrato como enmienda pendiente del visto bueno del responsable.

        LAS CINCO ACCIONES QUE PIDE LA SECCION 10.1 ESTAN TODAS: copiar al nodo,
        copiar al disco, verificar huellas, probar restauracion y ajustes. Las
        dos ultimas faltaban hasta el 2026-09-02, y su ausencia no se habia
        notado porque nada las comprobaba.

        NUNCA SE CANALIZA HACIA Write-Information, Y ESTO COSTO UN MENU ROTO.
        `Write-Information` tiene `MessageData` OBLIGATORIO y por canalizacion:
        si lo que llega es una cadena vacia -y `Out-String` devuelve exactamente
        eso cuando no hay nada que formatear-, el enlace del parametro falla y
        PowerShell SE PARA A PEDIRLO por consola. Desde fuera se ve como "elegi
        una opcion, salio un mensaje raro y no hizo nada". Se resuelve
        formateando a variable y escribiendo solo si hay texto: Show-Texto.

        Y CADA OPCION VA EN try/catch: un fallo dentro de una accion tiene que
        contarse y devolver el menu, no tumbar la ventana. Un tablero que se
        cierra ante el primer error es un tablero que no se usa el dia malo.

        EL ESTADO LO RESUELVE EL INDICADOR, NO ESTE ARCHIVO, y es a proposito:
        si el tablero calculara el suyo, la barra y la ventana podrian contar
        historias distintas del mismo momento y no habria forma de saber cual
        creer. Se invoca con -UnaSolaLectura, SIN CARGARLO CON PUNTO: indicador
        .ps1 tiene bloque param(), y cargar con punto un guion con param()
        reinicia esas variables en quien lo carga. Asi se convirtio una
        simulacion en una copia real el 2026-09-02 (seccion 12.undecies).

        EL DIBUJO VIVE EN estilo.ps1. Aqui solo se decide QUE se ensena.

    .PARAMETER RutaConfiguracion
        Configuracion a usar. Por omision la de 3-Config.

    .PARAMETER Opcion
        Ejecuta esa opcion del menu y sale, sin pintar la ventana. Lo usa el
        tablero de PowerShell 7 para correr cada opcion en 5.1 (ADR-0097).

    .PARAMETER Interactivo
        Solo junto con -Opcion: activa cabecera, confirmaciones de seguridad,
        reintentos y pausa de vuelta al tablero como en una sesion interactiva.

    .EXAMPLE
        .\tablero.ps1
#>
[CmdletBinding()]
[OutputType([void])]
param(
    [ValidateNotNullOrEmpty()]
    [string] $RutaConfiguracion,

    [ValidatePattern('^[0-9A-Za-z]+$')]
    [string] $Opcion,

    [switch] $Interactivo
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$nucleo = Join-Path (Split-Path $PSScriptRoot -Parent) '2-Nucleo'
. "$nucleo\comun.ps1"
. "$nucleo\clasificar.ps1"
. "$nucleo\testigo.ps1"
. "$PSScriptRoot\estilo.ps1"
# LAS OPERACIONES CORREN APARTE Y SE SIGUEN EN VIVO (2026-11-29): vivo.ps1
# las lanza, las ensena y las detiene; operacion.ps1 es quien llama al motor.
. "$PSScriptRoot\vivo.ps1"

function New-ContextoDeTablero {
    <#
        .SYNOPSIS
            Encapsula el estado de sesion e interfaz del tablero en un objeto unico.
        .DESCRIPTION
            Sustituye multiples variables $script: dispersas por un contexto
            explicito inicializado en un solo punto.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute(
        'PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Construye un objeto de estado en memoria; no modifica disco ni sistema.')]
    [CmdletBinding()]
    [OutputType([psobject])]
    param(
        [psobject] $Capacidades = (Initialize-Consola),
        [bool] $PanelRico = $false
    )
    return [pscustomobject]@{
        NombreTarea              = 'NasRespaldo-Diario'
        NombreIndicador          = 'NasRespaldo-Indicador'
        NombreDiscoFrio          = 'NasRespaldo-DiscoFrio'
        Capacidades              = $Capacidades
        Paleta                   = (Get-Paleta -Capacidades $Capacidades)
        Regla                    = (Get-ReglaDeAviso -Unicode $Capacidades.Unicode)
        PanelRico                = $PanelRico
        CanceladaEnVista         = $false
        PermitirReintentoEnVista = $false
        EtiquetaReintentoEnVista = 'actualizar'
        AvisoMenu                = ''
    }
}

function Reset-EstadoDeVista {
    <#
        .SYNOPSIS
            Restablece las banderas transitorias al abrir una subvista.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute(
        'PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Restablece banderas de un objeto de estado en memoria; no modifica disco ni sistema. Mismo caso que New-ContextoDeTablero.')]
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][psobject] $Contexto
    )
    $Contexto.CanceladaEnVista         = $false
    $Contexto.PermitirReintentoEnVista = $false
    $Contexto.EtiquetaReintentoEnVista = 'actualizar'
}

# EL PANEL CON SPECTRE ES OPCIONAL (ADR-0097): PowerShell 7.4 y el modulo
# PwshSpectreConsole. Sin ellos se pinta la ventana de siempre.
. "$PSScriptRoot\panel.ps1"
$script:Ctx         = New-ContextoDeTablero -Capacidades (Initialize-Consola) -PanelRico (Initialize-PanelRico)
$script:Capacidades = $script:Ctx.Capacidades
$script:Paleta      = $script:Ctx.Paleta
$script:Regla       = $script:Ctx.Regla
$script:PanelRico   = $script:Ctx.PanelRico

function Show-Texto {
    <#
        .SYNOPSIS
            Escribe un objeto ya formateado, y NADA si no hay nada que escribir.
        .DESCRIPTION
            El sustituto de canalizar hacia Write-Information. Ver la cabecera:
            MessageData es obligatorio y una cadena vacia rompe el enlace del
            parametro, dejando el menu pidiendo un valor por consola.
        .PARAMETER Objeto
            Lo que se quiere ensenar. Puede ser $null.
        .PARAMETER Vacio
            Que decir cuando no hay nada. Vacio para no decir nada.
        .PARAMETER Lista
            Formatear como lista en vez de como tabla.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][AllowNull()] $Objeto,
        [string] $Vacio = '',
        [switch] $Lista
    )

    $texto = ''
    if ($null -ne $Objeto) {
        $texto = if ($Lista) {
            $Objeto | Format-List | Out-String -Width 200
        }
        else {
            $Objeto | Format-Table -AutoSize | Out-String -Width 200
        }
    }
    if ([string]::IsNullOrWhiteSpace($texto)) {
        if ($Vacio) { Write-Information ('   ' + $Vacio) -InformationAction Continue }
        return
    }
    Write-Information $texto.TrimEnd() -InformationAction Continue
}

function Write-Linea {
    <#
        .SYNOPSIS
            Una linea suelta fuera del marco. Nunca vacia.
        .PARAMETER Texto
            Lo que se escribe.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param([Parameter(Mandatory)][AllowEmptyString()][string] $Texto)
    # UN ESPACIO, NO UNA CADENA VACIA. La maqueta separa bloques con lineas en
    # blanco, pero MessageData de Write-Information es obligatorio y ademas
    # acepta pipeline: pasarle '' falla el enlace y PowerShell se para a pedirlo
    # por consola, que en una tarea programada es un cuelgue silencioso.
    if ([string]::IsNullOrEmpty($Texto)) { $Texto = ' ' }
    Write-Information $Texto -InformationAction Continue
}

function Get-EstadoDelIndicador {
    <#
        .SYNOPSIS
            Pregunta al indicador en que estado esta. Nunca lanza.
        .DESCRIPTION
            Se llama al guion, no se carga con punto. Si algo falla se devuelve
            SinDatos: una ventana que no abre porque el estado no se pudo leer
            es peor que una ventana que dice que no lo sabe.
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param()

    try {
        $v = & "$PSScriptRoot\indicador.ps1" -UnaSolaLectura
        if ($v) { return $v }
    }
    catch {
        Write-Verbose "El indicador no pudo resolver el estado: $($_.Exception.Message)"
    }
    return [pscustomobject]@{ Estado = 'SinDatos'; Detalle = 'No se pudo leer el estado'; Fuente = 'error' }
}

function Format-Espacio {
    <#
        .SYNOPSIS
            Bytes libres en la frase corta del tablero. Vacio si no se sabe.
        .DESCRIPTION
            NO SABER NO ES CERO. Un destino que no responde no tiene "0 GB
            libres": no tiene dato, y pintar un cero ahi es una alarma inventada
            en una pantalla cuyo unico trabajo es no mentir.
        .PARAMETER Bytes
            Lo que devolvio Get-EspacioLibre, que puede ser $null.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()][System.Nullable[long]] $Bytes
    )
    if ($null -eq $Bytes) { return '' }
    if ($Bytes -ge 1TB) { return '{0:N1} TB libres' -f ($Bytes / 1TB) }
    return '{0:N0} GB libres' -f ($Bytes / 1GB)
}

function Write-LineaDeSumario {
    <#
        .SYNOPSIS
            Una linea de resumen: rotulo a la izquierda y partes separadas.
        .PARAMETER Etiqueta
            El rotulo del bloque.
        .PARAMETER Partes
            Los trozos, que se unen con un separador.
        .PARAMETER Paleta
            Los colores.
        .PARAMETER Color
            Color del contenido. Por defecto, el del valor.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][string] $Etiqueta,
        [Parameter(Mandatory)][AllowEmptyCollection()][string[]] $Partes,
        [Parameter(Mandatory)][hashtable] $Paleta,
        [AllowEmptyString()][string] $Color = '',

        # LA REGLA LATERAL DEL COMPONENTE `aviso` DEL PANEL. Alli un aviso no se
        # marca tinendole la letra: se marca con una caja de borde izquierdo
        # -.aviso{border-left:2px solid}- y .mal, .bien y .ojo solo cambian ese
        # borde. Aqui es un bloque medio, y la lleva la unica linea que es un
        # aviso de verdad, no todas: una marca que esta siempre no marca nada.
        [switch] $Avisar,

        [ValidateRange(0, 500)][int] $Ancho = 0,
        [ValidateRange(8, 30)][int] $AnchoEtiqueta = 14
    )
    $utiles = @($Partes | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($utiles.Count -eq 0) { return }
    if ([string]::IsNullOrEmpty($Color)) { $Color = $Paleta.Valor }
    if ($Ancho -le 0) { $Ancho = $script:AnchoTablero }
    $Marca = ''
    $anchoMarca = 0
    if ($Avisar) {
        $Marca = '{0}{1}{2}' -f $Color, $script:Regla, $Paleta.Fin
        $anchoMarca = $script:Regla.Length
    }

    # SE PARTE EN VARIAS LINEAS, NO SE RECORTA. Incluso una sola parte larga se
    # envuelve por palabras para no perder avisos criticos en ventanas estrechas.
    $sitio = [Math]::Max(20, $Ancho - $AnchoEtiqueta)
    $separador = '  |  '
    $lineas = New-Object System.Collections.Generic.List[string]
    $actual = ''
    foreach ($parte in $utiles) {
        if ($parte.Length -gt $sitio) {
            if ($actual) { $lineas.Add($actual); $actual = '' }
            foreach ($trozo in @(Split-TextoPorLinea -Texto $parte -Ancho $sitio)) {
                $lineas.Add($trozo)
            }
            continue
        }
        $candidata = if ($actual) { $actual + $separador + $parte } else { $parte }
        if ($candidata.Length -le $sitio -or -not $actual) { $actual = $candidata; continue }
        $lineas.Add($actual)
        $actual = $parte
    }
    if ($actual) { $lineas.Add($actual) }

    $primera = $true
    foreach ($linea in $lineas) {
        $rotulo = if ($primera) { $Etiqueta } else { '' }
        Write-Linea ('  {0}{1}{2}{3}{4}' -f `
                $Marca, `
            (Format-Celda -Texto $rotulo -Ancho ($AnchoEtiqueta - $anchoMarca) -Paleta $Paleta -Color $Paleta.Etiqueta), `
                $Color, (Limit-Texto -Texto $linea -Maximo $sitio), $Paleta.Fin)
        $primera = $false
    }
}

function Format-EtiquetaDeRaiz {
    <#
        .SYNOPSIS
            El nombre corto de una raiz para la columna de la tabla.
        .DESCRIPTION
            SEIS RAICES EMPIEZAN IGUAL, Y RECORTADAS POR LA DERECHA SE VOLVIAN
            LA MISMA FILA. Con la columna a 28 caracteres, cinco raices salian
            como "C:\Users\usuario\Documents\..." y la tabla dejaba de distinguir
            lo unico que tenia que distinguir. Medido pintandola el 2026-09-02.

            El prefijo del perfil se sustituye por ~, que es como se escribe una
            ruta de casa en cualquier sitio, y lo que sobrevive es el tramo que
            de verdad diferencia una raiz de otra.
        .PARAMETER Raiz
            La ruta tal cual la guardo el motor.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string] $Raiz
    )

    $perfil = [Environment]::GetFolderPath('UserProfile')
    if ($perfil -and $Raiz.StartsWith($perfil, [System.StringComparison]::OrdinalIgnoreCase)) {
        return '~' + $Raiz.Substring($perfil.Length)
    }
    return $Raiz
}

function Write-CuerpoDeTabla {
    <#
        .SYNOPSIS
            Las filas de la tabla por raiz, pintadas con la paleta de siempre.
        .DESCRIPTION
            Que dice cada celda y de que tono lo decide Get-FilasDeTabla; aqui
            solo se traduce el tono a color.
        .PARAMETER Filas
            Lo que devolvio Read-EstadoPorRaiz.
        .PARAMETER Paleta
            Los colores.
        .PARAMETER HorasParaAmbar
            Ver Get-FilasDeTabla.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][psobject[]] $Filas,
        [Parameter(Mandatory)][hashtable] $Paleta,
        [ValidateRange(1, 720)][double] $HorasParaAmbar = 12,
        [AllowEmptyCollection()][psobject[]] $RaicesActuales = @(),
        [AllowEmptyCollection()][psobject[]] $Centinelas = @(),
        [AllowNull()][psobject] $Geometria = $null
    )

    $geo = if ($Geometria) { $Geometria } else { Get-GeometriaDeConsola }
    $modelo = @(Get-FilasDeTabla -Filas $Filas -HorasParaAmbar $HorasParaAmbar `
            -RaicesActuales $RaicesActuales -Centinelas $Centinelas)
    if ($modelo.Count -eq 0) {
        Write-Linea ('  {0}Sin registro de volumenes todavia. Ejecute [1] Respaldo al nodo SMB.{1}' -f `
                $Paleta.Tenue, $Paleta.Fin)
        return
    }

    foreach ($m in $modelo) {
        Write-Linea ('  {0}{1}{2}{3}{4}' -f `
            (Format-Celda -Texto $m.Etiqueta -Ancho $geo.ColRaiz -Paleta $Paleta -Color $Paleta.Valor), `
            (Format-Celda -Texto $m.Clase -Ancho $geo.ColPol -Paleta $Paleta -Color $Paleta.Tenue), `
            (Format-Celda -Texto ('{0} arch. ' -f $m.Movidos) -Ancho $geo.ColDelta -Paleta $Paleta -Derecha `
                    -Color $Paleta.Tenue), `
            (Format-Celda -Texto $m.Nodo.Texto -Ancho $geo.ColNodo -Paleta $Paleta -Color $Paleta[$m.Nodo.Tono]), `
            (Format-Celda -Texto $m.Disco.Texto -Ancho $geo.ColDisco -Paleta $Paleta -Color $Paleta[$m.Disco.Tono]))
    }
}

function Get-FilasDeTabla {
    <#
        .SYNOPSIS
            La tabla por raiz YA DECIDIDA: el texto y el tono de cada celda.
        .DESCRIPTION
            LAS DOS VENTANAS BEBEN DE AQUI (ADR-0097), la de siempre y la de
            Spectre, asi que cada regla de color vive en un solo sitio. El tono
            es un nombre -Verde, Ambar, Rojo, Gris- que cada ventana traduce a
            su paleta.

            CRUCE EN VIVO CON EL DISCO: si se pasa -RaicesActuales (lo que
            Get-RaicesDeRespaldo ve AHORA en los contenedores locales), la tabla
            deja de ser solo una foto historica de RAICES.tsv:
              - Una carpeta NN_* nueva sale de inmediato como NUEVA (ambar).
              - Una raiz que estaba en RAICES.tsv pero desaparecio del disco
                (renombrada o borrada) sale como AUSENTE (rojo) en vez de seguir
                pintando AL DIA en verde.
        .PARAMETER Filas
            Lo que devolvio Read-EstadoPorRaiz.
        .PARAMETER HorasParaAmbar
            A partir de cuantas horas una copia buena deja de pintarse verde.
        .PARAMETER RaicesActuales
            Opcional: raices actuales resueltas del disco en vivo.
        .PARAMETER Centinelas
            Opcional: centinelas declarados, para detectar raices sin cobertura.
    #>
    [CmdletBinding()]
    [OutputType([psobject[]])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][psobject[]] $Filas,
        [ValidateRange(1, 720)][double] $HorasParaAmbar = 12,
        [AllowEmptyCollection()][psobject[]] $RaicesActuales = @(),
        [AllowEmptyCollection()][psobject[]] $Centinelas = @()
    )

    $resultado = New-Object System.Collections.Generic.List[psobject]

    $porDestino = @{}
    $nombrePorClave = @{}
    foreach ($f in $Filas) {
        if ($null -eq $f) { continue }
        if (-not $porDestino.ContainsKey($f.Destino)) { $porDestino[$f.Destino] = @{} }
        $clave = ('' + $f.Raiz).TrimEnd('\').ToLowerInvariant()
        $porDestino[$f.Destino][$clave] = $f
        if (-not $nombrePorClave.ContainsKey($clave)) { $nombrePorClave[$clave] = ('' + $f.Raiz).TrimEnd('\') }
    }

    $actualesPorClave = @{}
    foreach ($ra in @($RaicesActuales)) {
        if ($null -eq $ra -or -not ($ra.PSObject.Properties.Name -contains 'Ruta') -or -not $ra.Ruta) { continue }
        $clave = ('' + $ra.Ruta).TrimEnd('\').ToLowerInvariant()
        $actualesPorClave[$clave] = $ra
        $nombrePorClave[$clave] = ('' + $ra.Ruta).TrimEnd('\')
    }

    $hayVivo = ($actualesPorClave.Count -gt 0)
    if ($porDestino.Count -eq 0 -and -not $hayVivo) { return $resultado.ToArray() }

    $centPorRaiz = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($ce in @($Centinelas)) {
        if ($null -eq $ce -or -not ($ce.PSObject.Properties.Name -contains 'ruta') -or -not $ce.ruta) { continue }
        $padre = Split-Path -Path ('' + $ce.ruta) -Parent
        if ($padre) { [void]$centPorRaiz.Add($padre.TrimEnd('\')) }
    }

    # El orden lo mandan las raices activas y del nodo; las exclusivas del disco
    # (como _HISTORICO y homeUsers) se anaden detras sin perderse.
    $orden = New-Object System.Collections.Generic.List[string]
    $primerBloque = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($k in $actualesPorClave.Keys) { [void]$primerBloque.Add($k) }
    if ($porDestino.ContainsKey('nodo')) {
        foreach ($k in $porDestino['nodo'].Keys) { [void]$primerBloque.Add($k) }
    }
    foreach ($k in ($primerBloque | Sort-Object { $nombrePorClave[$_] })) {
        [void]$orden.Add($k)
    }
    if ($porDestino.ContainsKey('disco')) {
        foreach ($k in ($porDestino['disco'].Keys | Sort-Object { $nombrePorClave[$_] })) {
            if (-not $orden.Contains($k)) { [void]$orden.Add($k) }
        }
    }

    foreach ($clave in $orden) {
        $raiz    = $nombrePorClave[$clave]
        $enNodo  = $null; $enDisco = $null; $actual = $null
        if ($porDestino.ContainsKey('nodo')  -and $porDestino['nodo'].ContainsKey($clave))  { $enNodo  = $porDestino['nodo'][$clave] }
        if ($porDestino.ContainsKey('disco') -and $porDestino['disco'].ContainsKey($clave)) { $enDisco = $porDestino['disco'][$clave] }
        if ($actualesPorClave.ContainsKey($clave)) { $actual = $actualesPorClave[$clave] }

        $esLocal = ($raiz -match '^[A-Za-z]:')
        $estadoVivo = 'Activa'
        if ($hayVivo -and $null -ne $actual -and $null -eq $enNodo) { $estadoVivo = 'Nueva' }
        elseif ($hayVivo -and $esLocal -and $null -ne $enNodo -and $null -eq $actual) { $estadoVivo = 'Ausente' }
        elseif ($hayVivo -and $esLocal -and $null -eq $actual -and $null -eq $enNodo -and $null -ne $enDisco) { $estadoVivo = 'SoloDisco' }
        elseif (-not $esLocal) { $estadoVivo = 'SoloNodo' }

        # LA COLUMNA CL refleja la clase vigente del nodo (o del disco real si
        # es nueva), y muestra "B/A" cuando nodo y disco discrepan.
        $claseNodo = $null
        if ($actual) { $claseNodo = '' + $actual.Clase }
        elseif ($enNodo) { $claseNodo = '' + $enNodo.Clase }

        $claseCelda = '?'
        if ($claseNodo) {
            $claseCelda = $claseNodo
            if ($enDisco -and ('' + $enDisco.Clase) -ne $claseNodo) {
                $claseCelda = '{0}/{1}' -f $claseNodo, $enDisco.Clase
            }
        }
        elseif ($enDisco) { $claseCelda = '-' }

        # COPIADO pertenece al ultimo pase del NODO (o al disco solo en raices
        # nacidas en el nodo). Ya no se mezcla max(nodo, disco) entre fechas
        # separadas por semanas.
        $movidos = 0
        if ($enNodo) { $movidos = [int]$enNodo.Pendientes }
        elseif ($enDisco -and -not $actual) { $movidos = [int]$enDisco.Pendientes }

        $celdas = @()
        $columna = 0
        foreach ($lado in @($enNodo, $enDisco)) {
            $columna++
            if ($columna -eq 1 -and $estadoVivo -eq 'Nueva') {
                $celdas += [pscustomobject]@{ Texto = 'NUEVA'; Tono = 'Ambar' }
                continue
            }
            if ($columna -eq 1 -and $estadoVivo -eq 'Ausente') {
                $celdas += [pscustomobject]@{ Texto = 'AUSENTE'; Tono = 'Rojo' }
                continue
            }
            if ($columna -eq 1 -and $estadoVivo -eq 'SoloDisco') {
                $celdas += [pscustomobject]@{ Texto = 'solo en disco'; Tono = 'Gris' }
                continue
            }
            if ($null -eq $lado) {
                $texto = '--'
                if ($columna -eq 1 -and -not $esLocal) { $texto = 'es el origen' }
                $celdas += [pscustomobject]@{ Texto = $texto; Tono = 'Gris' }
                continue
            }
            if ($lado.Estado -ne 'AlDia') {
                $celdas += [pscustomobject]@{ Texto = 'FALLO'; Tono = 'Rojo' }
                continue
            }
            $edad = Format-Antiguedad -Momento $lado.Momento
            [datetime] $cuando = [datetime]::MinValue
            $reciente = $false
            if ([datetime]::TryParse(('' + $lado.Momento), [ref] $cuando)) {
                $reciente = (((Get-Date) - $cuando).TotalHours -le $HorasParaAmbar)
            }
            if ($reciente) {
                $celdas += [pscustomobject]@{ Texto = 'AL DIA'; Tono = 'Verde' }
            }
            else {
                $celdas += [pscustomobject]@{ Texto = $edad; Tono = 'Ambar' }
            }
        }

        $sinCentinela = ($hayVivo -and $null -ne $actual -and $centPorRaiz.Count -gt 0 -and -not $centPorRaiz.Contains($raiz))
        $resultado.Add([pscustomobject]@{
            Etiqueta     = (Format-EtiquetaDeRaiz -Raiz $raiz)
            Ruta         = $raiz
            Clase        = $claseCelda
            Movidos      = $movidos
            Nodo         = $celdas[0]
            Disco        = $celdas[1]
            EstadoVivo   = $estadoVivo
            SinCentinela = $sinCentinela
        })
    }
    return $resultado.ToArray()
}

function Get-EstadoDeTarea {
    <#
        .SYNOPSIS
            Las dos tareas programadas, en trozos para una linea de resumen.
        .DESCRIPTION
            Que las tareas existan es la diferencia entre un respaldo y un guion
            que alguien tiene que acordarse de ejecutar, asi que el tablero lo
            dice en la cara aunque la maqueta no lo dibujara: la maqueta es
            anterior a que las tareas existieran.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param()

    $partes = New-Object System.Collections.Generic.List[string]
    foreach ($par in @(
            @{ Eti = 'motor'; Tarea = $script:Ctx.NombreTarea; Opcional = $false },
            @{ Eti = 'icono'; Tarea = $script:Ctx.NombreIndicador; Opcional = $false },
            @{ Eti = 'disco frio'; Tarea = $script:Ctx.NombreDiscoFrio; Opcional = $true })) {
        $t = Get-ScheduledTask -TaskName $par.Tarea -ErrorAction SilentlyContinue
        if (-not $t) {
            if (-not $par.Opcional) { $partes.Add(('{0} NO EXISTE' -f $par.Eti)) }
            continue
        }
        if ($t.State -eq 'Disabled') { $partes.Add(('{0} DESHABILITADO' -f $par.Eti)); continue }

        $hora = ''
        if ($par.Eti -eq 'motor') {
            # SE CUENTAN LAS VENTANAS, NO SE ENSENA LA PRIMERA HORA. Esta linea
            # decia "motor 04:00" tomando el primer disparador, y con tres
            # ventanas eso se lee como "corre una vez al dia a las 04:00", que es
            # falso en la unica pantalla que no puede mentir. Ademas el numero de
            # disparadores es justo lo que hay que vigilar: uno que desaparece es
            # un tercio del respaldo que deja de correr.
            #
            # Indexado y no `Select-Object -First 1`: -First corta la tuberia
            # lanzando StopUpstreamCommandsException, y esa excepcion de control
            # queda suelta en el flujo de errores.
            $cuantos = @($t.Triggers).Count
            $hora = ' {0} ventanas' -f $cuantos
            if ($cuantos -eq 1) {
                $d = @($t.Triggers)[0]
                [datetime] $h = [datetime]::MinValue
                if ($d -and $d.StartBoundary -and [datetime]::TryParse($d.StartBoundary, [ref] $h)) {
                    $hora = ' {0:HH:mm}' -f $h
                }
            }
        }
        $partes.Add(('{0}{1} {2}' -f $par.Eti, $hora, $t.State))
    }
    return $partes.ToArray()
}

function Get-ResumenPendiente {
    <#
        .SYNOPSIS
            Lo que le falta al sistema, en frases accionables. Vacio si no falta.
        .DESCRIPTION
            LA LINEA SOLO APARECE SI HAY ALGO. Una linea "PENDIENTE: nada" que
            esta siempre puesta se vuelve invisible en una semana, y entonces
            tampoco se ve el dia que dice algo.
        .PARAMETER Estado
            Lo que devolvio Read-EstadoRespaldo.
        .PARAMETER Disco
            La ficha del disco frio, o $null si no esta conectado.
        .PARAMETER Filas
            Lo que devolvio Read-EstadoPorRaiz.
        .PARAMETER Laboratorio
            Lo que devolvio Get-ResumenDelLaboratorio, o $null.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)][hashtable] $Estado,
        [AllowNull()][psobject] $Disco,
        [Parameter(Mandatory)][AllowEmptyCollection()][psobject[]] $Filas,
        [AllowNull()][psobject] $Laboratorio,
        [AllowEmptyCollection()][psobject[]] $HuerfanosActuales = @(),
        [AllowEmptyCollection()][psobject[]] $ModeloTabla = @(),
        [AllowNull()][psobject] $CentinelasVivo = $null,
        [AllowNull()][psobject] $LecturaEnCurso = $null
    )

    $partes = New-Object System.Collections.Generic.List[string]

    if ($CentinelasVivo) {
        if (@($CentinelasVivo.Fallos).Count -gt 0) {
            $partes.Add(('{0} centinela(s) con fallo: no se copiara hasta revisar' -f @($CentinelasVivo.Fallos).Count))
        }
        if (@($CentinelasVivo.Renombrados).Count -gt 0) {
            $partes.Add(('{0} raiz renombrada: corre [1] para migrarla en el nodo' -f @($CentinelasVivo.Renombrados).Count))
        }
        if (@($CentinelasVivo.Desactivados).Count -gt 0) {
            $partes.Add(('{0} raiz sin prefijo NN_ (desactivada por renombre)' -f @($CentinelasVivo.Desactivados).Count))
        }
    }

    $nuevas = @($ModeloTabla | Where-Object { $_.EstadoVivo -eq 'Nueva' }).Count
    if ($nuevas -gt 0) {
        $partes.Add(('{0} raiz(es) nueva(s) sin copiar todavia ([1])' -f $nuevas))
    }
    $ausentes = @($ModeloTabla | Where-Object { $_.EstadoVivo -eq 'Ausente' }).Count
    if ($ausentes -gt 0) {
        $partes.Add(('{0} raiz(es) ausente(s) en disco (renombrada o borrada)' -f $ausentes))
    }
    $sinCent = @($ModeloTabla | Where-Object { $_.SinCentinela }).Count
    if ($sinCent -gt 0) {
        $partes.Add(('{0} raiz(es) activa(s) sin centinela' -f $sinCent))
    }

    $huerfanos = 0
    if ($PSBoundParameters.ContainsKey('HuerfanosActuales')) {
        $huerfanos = @($HuerfanosActuales | Where-Object { -not (($_.PSObject.Properties.Name -contains 'Conocido') -and $_.Conocido) }).Count
    }
    elseif ($Estado.ContainsKey('huerfanos')) {
        [void][int]::TryParse(('' + $Estado['huerfanos']), [ref] $huerfanos)
    }
    if ($huerfanos -gt 0) {
        $partes.Add(('{0} carpetas sin clasificar ([6])' -f $huerfanos))
    }

    if (-not $Disco) { $partes.Add('conecta el disco frio') }

    $conFallo = @($Filas | Where-Object { $_.Estado -ne 'AlDia' })
    if ($conFallo.Count -gt 0) {
        $partes.Add(('{0} raices con fallo' -f $conFallo.Count))
    }

    # EL TESTIGO ES LA UNICA PIEZA QUE AVISA CUANDO NADIE MIRA LA PANTALLA.
    # Sin el, todo este tablero solo sirve si alguien se acuerda de abrirlo, y
    # un respaldo que lleva tres semanas parado se ve igual que uno sano hasta
    # que alguien lo abre. Por eso sale como pendiente y no como nota al pie.
    if ($LecturaEnCurso) {
        $partes.Add('lectura del laboratorio en la Pi en curso ([3] -> [2])')
    }
    elseif ($Laboratorio -and $Laboratorio.NoAlDia -gt 0) {
        $partes.Add(('laboratorio: {0} de {1} carpetas sin guardar en el nodo ([3])' -f $Laboratorio.NoAlDia, $Laboratorio.Vms))
    }

    if (-not (Get-UrlDelTestigo)) { $partes.Add('el testigo externo no esta configurado') }

    return $partes.ToArray()
}

function Resolve-EstadoDeProteccion {
    <#
        .SYNOPSIS
            Evalua el bloque PROTECCION con semantica estricta (nunca miente).
        .DESCRIPTION
            Verde SOLO si la comprobacion en vivo de centinelas corrio, 100%
            estan integros, 0 renombres pendientes, 0 desactivados y 0 volumenes
            activos sin cobertura. Ambar si falta cobertura o dato; Rojo si falla
            algun centinela. Funcion pura.
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param(
        [AllowEmptyCollection()][psobject[]] $CentinelasConfig = @(),
        [AllowNull()][psobject] $CentinelasVivo = $null,
        [AllowNull()][hashtable] $Estado = @{},
        [AllowEmptyCollection()][psobject[]] $ModeloTabla = @()
    )

    $partes = New-Object System.Collections.Generic.List[string]
    $cambio = if ($Estado -and $Estado.ContainsKey('cambio') -and -not [string]::IsNullOrWhiteSpace('' + $Estado['cambio'])) {
        '' + $Estado['cambio']
    }
    else { '' }

    if (@($CentinelasConfig).Count -eq 0) {
        [void]$partes.Add('centinelas no configurados (0)')
        if ($cambio) { [void]$partes.Add(('delta ultima ejecucion: {0} %' -f $cambio)) }
        return [pscustomobject]@{ Tono = 'Ambar'; Regla = $true; Partes = $partes.ToArray(); Motivo = 'sin centinelas antirransomware configurados' }
    }

    $sinCent = @($ModeloTabla | Where-Object { ($_.PSObject.Properties.Name -contains 'SinCentinela') -and $_.SinCentinela }).Count

    if (-not $CentinelasVivo) {
        [void]$partes.Add(('centinelas {0} declarados (sin verificar en vivo)' -f @($CentinelasConfig).Count))
        if ($cambio) { [void]$partes.Add(('delta ultima ejecucion: {0} %' -f $cambio)) }
        return [pscustomobject]@{ Tono = 'Ambar'; Regla = $false; Partes = $partes.ToArray(); Motivo = 'centinelas sin verificar en vivo' }
    }

    $fallos = @($CentinelasVivo.Fallos).Count
    $ren = @($CentinelasVivo.Renombrados).Count
    $des = @($CentinelasVivo.Desactivados).Count
    $rev = [int]$CentinelasVivo.Revisados
    $ok = $rev - $fallos

    if ($fallos -gt 0) {
        [void]$partes.Add(('centinelas {0}/{1} ({2} con fallo)' -f $ok, $rev, $fallos))
        if ($cambio) { [void]$partes.Add(('delta ultima ejecucion: {0} %' -f $cambio)) }
        return [pscustomobject]@{ Tono = 'Rojo'; Regla = $true; Partes = $partes.ToArray(); Motivo = ('{0} centinela(s) alterado(s) o ausente(s)' -f $fallos) }
    }

    if ($ren -gt 0 -or $des -gt 0 -or $sinCent -gt 0) {
        [void]$partes.Add(('centinelas {0}/{1}' -f $ok, $rev))
        if ($ren -gt 0) { [void]$partes.Add(('{0} renombre(s) por migrar' -f $ren)) }
        if ($des -gt 0) { [void]$partes.Add(('{0} volumen(es) desactivado(s)' -f $des)) }
        if ($sinCent -gt 0) { [void]$partes.Add(('{0} volumen(es) sin centinela' -f $sinCent)) }
        if ($cambio) { [void]$partes.Add(('delta: {0} %' -f $cambio)) }
        return [pscustomobject]@{ Tono = 'Ambar'; Regla = $false; Partes = $partes.ToArray(); Motivo = 'cobertura de centinelas incompleta o renombre pendiente' }
    }

    [void]$partes.Add(('centinelas {0}/{1} integros' -f $ok, $rev))
    if ($cambio) { [void]$partes.Add(('delta ultima ejecucion: {0} %' -f $cambio)) }
    return [pscustomobject]@{ Tono = 'Verde'; Regla = $false; Partes = $partes.ToArray(); Motivo = '' }
}

function Resolve-EstadoDeIntegridad {
    <#
        .SYNOPSIS
            Evalua el bloque INTEGRIDAD (SHA-256, auditoria, semilla y ensayo DR).
        .DESCRIPTION
            Basado en NIST SP 800-34 Rev. 1 y Krogh (The DAM Book):
              Rojo   si falla SHA-256, muestreo completo o semilla DR.
              Ambar  si cualquier control falta, esta vencido (> DiasMuestreoMax)
                     o nunca se registro un ensayo real de recuperacion (DR).
              Verde  SOLO cuando los cuatro controles estan OK y vigentes.
            Funcion pura.
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][hashtable] $Estado,
        [datetime] $Ahora = (Get-Date),
        [ValidateRange(1, 365)][int] $DiasMuestreoMax = 14
    )

    $huellasEst = '' + $Estado['huellas_estado']
    $huellasMom = '' + $Estado['huellas_momento']
    $huellasDet = '' + $Estado['huellas_detalle']
    $muestreoEst = '' + $Estado['muestreo_estado']
    $muestreoMom = '' + $Estado['muestreo_momento']
    $estructuraEst = '' + $Estado['estructura_estado']
    $estructuraDet = '' + $Estado['estructura_detalle']
    $semillaEst = '' + $Estado['semilla_estado']
    $semillaMom = '' + $Estado['semilla_momento']
    # El ensayo lo anota [4] -> [2] como cualquier comprobacion
    # (restauracion_momento); restauracion_probada es la clave que se leia
    # antes y que nada llego a escribir: se acepta por si alguien la puso a mano.
    $restMom = '' + $Estado['restauracion_momento']
    if (-not $restMom) { $restMom = '' + $Estado['restauracion_probada'] }

    $partes = New-Object System.Collections.Generic.List[string]
    $hTxt = 'SHA-256: ' + (Format-Antiguedad -Momento $huellasMom)
    if ($huellasDet) { $hTxt += ' (' + $huellasDet + ')' }
    [void]$partes.Add($hTxt)

    if ($estructuraEst -eq 'Falla' -and $estructuraDet) {
        [void]$partes.Add('estructura: ' + $estructuraDet)
    }

    [datetime] $dtMuestreo = [datetime]::MinValue
    $muestreoValido = [datetime]::TryParse($muestreoMom, [ref]$dtMuestreo)
    $muestreoVencido = (-not $muestreoValido) -or (($Ahora - $dtMuestreo).TotalDays -gt $DiasMuestreoMax)
    $mTxt = 'auditoria completa: ' + (Format-Antiguedad -Momento $muestreoMom)
    if ($muestreoEst -eq 'Falla') { $mTxt += ' (CON DIFERENCIAS)' }
    elseif ($muestreoValido -and $muestreoVencido) { $mTxt += ' (vencida)' }
    [void]$partes.Add($mTxt)

    [void]$partes.Add('semilla DR: ' + (Format-Antiguedad -Momento $semillaMom))
    # UN ENSAYO QUE SALIO MAL NO CUENTA COMO HECHO: se anota (es lo mas util que
    # puede dar un ensayo) pero el ambar se queda hasta que uno salga bien.
    $restHecho = (-not [string]::IsNullOrWhiteSpace($restMom)) -and ($restMom -ne 'nunca')
    $restFallo = $restHecho -and (('' + $Estado['restauracion_estado']) -eq 'Falla')
    $restValido = $restHecho -and -not $restFallo
    $rTxt = if ($restValido) { 'ensayo DR: ' + (Format-Antiguedad -Momento $restMom) }
    elseif ($restFallo) { 'ensayo DR: ' + (Format-Antiguedad -Momento $restMom) + ' (NO SALIO BIEN)' }
    else { 'ensayo DR: pendiente' }
    [void]$partes.Add($rTxt)

    if ($huellasEst -eq 'Falla' -or $muestreoEst -eq 'Falla' -or $semillaEst -eq 'Falla') {
        $motF = if ($huellasEst -eq 'Falla' -or $muestreoEst -eq 'Falla') { 'discrepancia de integridad SHA-256 detectada' } else { 'semilla de recuperacion incompleta o ausente' }
        return [pscustomobject]@{ Tono = 'Rojo'; Regla = $true; Partes = $partes.ToArray(); Motivo = $motF }
    }

    $pendientes = New-Object System.Collections.Generic.List[string]
    if ($huellasEst -ne 'OK') { [void]$pendientes.Add('SHA-256 sin confirmar') }
    if ($estructuraEst -eq 'Falla') { [void]$pendientes.Add('diferencias de estructura') }
    if ($muestreoEst -ne 'OK' -or $muestreoVencido) { [void]$pendientes.Add('auditoria completa vencida o pendiente') }
    if ($semillaEst -ne 'OK') { [void]$pendientes.Add('semilla sin verificar') }
    if (-not $restValido) { [void]$pendientes.Add('ensayo DR pendiente') }

    if ($pendientes.Count -gt 0) {
        return [pscustomobject]@{ Tono = 'Ambar'; Regla = $false; Partes = $partes.ToArray(); Motivo = ($pendientes -join '; ') }
    }

    return [pscustomobject]@{ Tono = 'Verde'; Regla = $false; Partes = $partes.ToArray(); Motivo = '' }
}

function Resolve-EstadoDeServicio {
    <#
        .SYNOPSIS
            Evalua el bloque SERVICIO (tareas programadas e integridad del motor).
        .DESCRIPTION
            Verde si el programador y el indicador estan activos con las
            ventanas esperadas y el motor esta integro; Ambar ante desajuste no
            critico; Rojo si falta la tarea del motor o alguna pieza del motor.
            Acepta datos precalculados para pruebas unitarias deterministas.
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param(
        [int] $VentanasEsperadas = 0,
        [AllowNull()][string[]] $TareasTexto = $null,
        [AllowNull()][psobject] $MotorIntacto = $null
    )

    $tareas = if ($null -ne $TareasTexto) { @($TareasTexto) } else { @(Get-EstadoDeTarea) }
    $partes = New-Object System.Collections.Generic.List[string]
    foreach ($t in $tareas) {
        if (-not [string]::IsNullOrWhiteSpace($t)) { [void]$partes.Add($t) }
    }

    $motorMal = ($tareas -join ' ') -match 'motor (NO EXISTE|DESHABILITADO)'
    $iconoMal = ($tareas -join ' ') -match 'icono (NO EXISTE|DESHABILITADO)'
    $piezasRotas = $false
    if ($MotorIntacto) {
        if (@($MotorIntacto.PiezasFallan).Count -gt 0) {
            $piezasRotas = $true
            [void]$partes.Add(('motor: {0} pieza(s) faltante(s)' -f @($MotorIntacto.PiezasFallan).Count))
        }
        else {
            [void]$partes.Add(('motor integro ({0} piezas)' -f $MotorIntacto.PiezasTotal))
        }
    }

    $desajusteVentanas = $false
    if ($VentanasEsperadas -gt 0) {
        $lineaMotor = @($tareas | Where-Object { $_ -like 'motor*' } | Select-Object -First 1)
        if ($lineaMotor.Count -gt 0 -and $lineaMotor[0] -match '(\d+)\s+ventanas') {
            if ([int]$Matches[1] -ne $VentanasEsperadas) {
                $desajusteVentanas = $true
                [void]$partes.Add(('esperadas {0} ventanas' -f $VentanasEsperadas))
            }
        }
    }

    if ($motorMal -or $piezasRotas) {
        return [pscustomobject]@{ Tono = 'Rojo'; Regla = $true; Partes = $partes.ToArray(); Motivo = 'servicio automatico o integridad del motor comprometida' }
    }
    if ($iconoMal -or $desajusteVentanas -or $tareas.Count -eq 0) {
        return [pscustomobject]@{ Tono = 'Ambar'; Regla = $false; Partes = $partes.ToArray(); Motivo = 'servicio programado degradado o indicador inactivo' }
    }
    return [pscustomobject]@{ Tono = 'Verde'; Regla = $false; Partes = $partes.ToArray(); Motivo = '' }
}

function Get-AlertaPriorizada {
    <#
        .SYNOPSIS
            Racionaliza las incidencias activas por severidad (ANSI/ISA-18.2).
        .DESCRIPTION
            Separa fallos criticos de advertencias operativas, ordena de mayor
            a menor severidad y evita mezclar ruido rutinario con fallos reales.
            Devuelve objetos { Nivel, Mensaje, Opcion }.
    #>
    [CmdletBinding()]
    [OutputType([psobject[]])]
    param(
        [Parameter(Mandatory)][hashtable] $Estado,
        [AllowNull()][psobject] $Disco,
        [Parameter(Mandatory)][AllowEmptyCollection()][psobject[]] $Filas,
        [AllowNull()][psobject] $Laboratorio,
        [AllowEmptyCollection()][psobject[]] $HuerfanosActuales = @(),
        [AllowEmptyCollection()][psobject[]] $ModeloTabla = @(),
        [AllowNull()][psobject] $CentinelasVivo = $null,
        [AllowNull()][psobject] $LecturaEnCurso = $null,
        [AllowNull()][psobject] $Servicio = $null,
        [AllowNull()][psobject] $Integridad = $null
    )

    $criticas = New-Object System.Collections.Generic.List[psobject]
    $advertencias = New-Object System.Collections.Generic.List[psobject]

    if ($CentinelasVivo -and @($CentinelasVivo.Fallos).Count -gt 0) {
        [void]$criticas.Add([pscustomobject]@{
            Nivel = 'Critico'; Opcion = '6'
            Mensaje = ('{0} centinela(s) con fallo: respaldo detenido' -f @($CentinelasVivo.Fallos).Count)
        })
    }
    if ($Integridad -and $Integridad.Tono -eq 'Rojo') {
        [void]$criticas.Add([pscustomobject]@{
            Nivel = 'Critico'; Opcion = '1'
            Mensaje = $Integridad.Motivo
        })
    }
    if ($Servicio -and $Servicio.Tono -eq 'Rojo') {
        [void]$criticas.Add([pscustomobject]@{
            Nivel = 'Critico'; Opcion = '5'
            Mensaje = $Servicio.Motivo
        })
    }
    $ausentes = @($ModeloTabla | Where-Object { $_.EstadoVivo -eq 'Ausente' }).Count
    if ($ausentes -gt 0) {
        [void]$criticas.Add([pscustomobject]@{
            Nivel = 'Critico'; Opcion = '6'
            Mensaje = ('{0} volumen(es) ausente(s) en disco local' -f $ausentes)
        })
    }
    $conFalloNodo = @($Filas | Where-Object { $_.Estado -ne 'AlDia' -and $_.Destino -ne 'disco' }).Count
    if ($conFalloNodo -gt 0) {
        [void]$criticas.Add([pscustomobject]@{
            Nivel = 'Critico'; Opcion = '1'
            Mensaje = ('{0} volumen(es) con fallo en nodo SMB' -f $conFalloNodo)
        })
    }
    $conFalloDisco = @($Filas | Where-Object { $_.Estado -ne 'AlDia' -and $_.Destino -eq 'disco' }).Count
    if ($conFalloDisco -gt 0) {
        [void]$criticas.Add([pscustomobject]@{
            Nivel = 'Critico'; Opcion = '2'
            Mensaje = ('{0} volumen(es) con fallo en disco frio' -f $conFalloDisco)
        })
    }

    if ($CentinelasVivo -and @($CentinelasVivo.Renombrados).Count -gt 0) {
        [void]$advertencias.Add([pscustomobject]@{
            Nivel = 'Advertencia'; Opcion = '1'
            Mensaje = ('{0} volumen(es) renombrado(s): ejecutar respaldo para migrar' -f @($CentinelasVivo.Renombrados).Count)
        })
    }
    # UNA COPIA CORTADA PUEDE HABER DEJADO UN ARCHIVO A MEDIAS QUE /XO NO VA A
    # VOLVER A TOCAR (recuperar.ps1). Se dice aqui porque la proxima corrida
    # programada no lo arregla sola: lo arregla [1] o [2], que es donde una
    # persona lo pide (seccion 9: reparar pisa archivos).
    foreach ($par in @(@{ Tipo = 'nodo'; Opcion = '1'; Que = 'Copia al NAS' }, @{ Tipo = 'disco'; Opcion = '2'; Que = 'Copia fria' })) {
        $corte = Read-CorteDeCorrida -Tipo $par.Tipo -Estado $Estado
        if ($corte) {
            [void]$advertencias.Add([pscustomobject]@{
                Nivel = 'Advertencia'; Opcion = $par.Opcion
                Mensaje = ('{0} cortada el {1:dd/MM HH:mm}: falta arreglar lo que quedo a medias' -f $par.Que, $corte.Desde)
            })
        }
    }
    $nuevas = @($ModeloTabla | Where-Object { $_.EstadoVivo -eq 'Nueva' }).Count
    if ($nuevas -gt 0) {
        [void]$advertencias.Add([pscustomobject]@{
            Nivel = 'Advertencia'; Opcion = '1'
            Mensaje = ('{0} volumen(es) nuevo(s) pendiente(s) de primera copia' -f $nuevas)
        })
    }
    $sinCent = @($ModeloTabla | Where-Object { $_.SinCentinela }).Count
    if ($sinCent -gt 0) {
        [void]$advertencias.Add([pscustomobject]@{
            Nivel = 'Advertencia'; Opcion = '6'
            Mensaje = ('{0} volumen(es) activo(s) sin centinela' -f $sinCent)
        })
    }
    if ($LecturaEnCurso) {
        [void]$advertencias.Add([pscustomobject]@{
            Nivel = 'Advertencia'; Opcion = '3'
            Mensaje = 'Lectura de manifiestos en la Pi en curso'
        })
    }
    elseif ($Laboratorio -and $Laboratorio.NoAlDia -gt 0) {
        [void]$advertencias.Add([pscustomobject]@{
            Nivel = 'Advertencia'; Opcion = '3'
            Mensaje = ('Laboratorio VM: {0}/{1} carpetas desactualizadas en nodo' -f $Laboratorio.NoAlDia, $Laboratorio.Vms)
        })
    }

    $huerfanos = 0
    if ($PSBoundParameters.ContainsKey('HuerfanosActuales')) {
        $huerfanos = @($HuerfanosActuales | Where-Object { -not (($_.PSObject.Properties.Name -contains 'Conocido') -and $_.Conocido) }).Count
    }
    elseif ($Estado.ContainsKey('huerfanos')) {
        [void][int]::TryParse(('' + $Estado['huerfanos']), [ref]$huerfanos)
    }
    if ($huerfanos -gt 0) {
        [void]$advertencias.Add([pscustomobject]@{
            Nivel = 'Advertencia'; Opcion = '6'
            Mensaje = ('{0} carpeta(s) sin clasificar en contenedores' -f $huerfanos)
        })
    }

    # Disco frio fuera de linea solo es advertencia si nunca se copio o excede 14 dias.
    if (-not $Disco) {
        [datetime] $dtDisco = [datetime]::MinValue
        $discoReciente = [datetime]::TryParse(('' + $Estado['disco_momento']), [ref]$dtDisco) -and (((Get-Date) - $dtDisco).TotalDays -le 14)
        if (-not $discoReciente) {
            [void]$advertencias.Add([pscustomobject]@{
                Nivel = 'Advertencia'; Opcion = '2'
                Mensaje = 'Copia fria fuera de linea vencida o sin ejecutar (conectar NAS-COLD-01)'
            })
        }
    }

    if (-not (Get-UrlDelTestigo)) {
        [void]$advertencias.Add([pscustomobject]@{
            Nivel = 'Advertencia'; Opcion = '5'
            Mensaje = 'Testigo externo (Healthchecks) sin configurar'
        })
    }

    return (@($criticas.ToArray()) + @($advertencias.ToArray()))
}

function Resolve-VeredictoDeConsola {
    <#
        .SYNOPSIS
            Concilia el estado del indicador con las comprobaciones en vivo.
        .DESCRIPTION
            Impide que el encabezado muestre NOMINAL (verde) cuando un control
            en vivo (centinelas, integridad SHA-256 o servicio) reporta fallo
            o degradacion real. Funcion pura.
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param(
        [Parameter(Mandatory)][string] $EstadoIndicador,
        [AllowEmptyString()][string] $DetalleIndicador = '',
        [AllowNull()][psobject] $Proteccion = $null,
        [AllowNull()][psobject] $Integridad = $null,
        [AllowNull()][psobject] $Servicio = $null
    )

    if ($EstadoIndicador -eq 'Copiando') {
        return [pscustomobject]@{ Estado = 'Copiando'; Detalle = $DetalleIndicador }
    }
    if ($Proteccion -and $Proteccion.Tono -eq 'Rojo') {
        return [pscustomobject]@{ Estado = 'Falla'; Detalle = ('Proteccion comprometida: ' + $Proteccion.Motivo) }
    }
    if ($Integridad -and $Integridad.Tono -eq 'Rojo') {
        return [pscustomobject]@{ Estado = 'Falla'; Detalle = ('Integridad comprometida: ' + $Integridad.Motivo) }
    }
    if ($Servicio -and $Servicio.Tono -eq 'Rojo') {
        return [pscustomobject]@{ Estado = 'Falla'; Detalle = ('Servicio comprometido: ' + $Servicio.Motivo) }
    }
    if ($EstadoIndicador -eq 'Falla') {
        return [pscustomobject]@{ Estado = 'Falla'; Detalle = $DetalleIndicador }
    }
    if ($EstadoIndicador -eq 'Protegido') {
        if ($Proteccion -and $Proteccion.Tono -eq 'Ambar') {
            return [pscustomobject]@{ Estado = 'Atencion'; Detalle = ('Proteccion: ' + $Proteccion.Motivo) }
        }
        if ($Servicio -and $Servicio.Tono -eq 'Ambar') {
            return [pscustomobject]@{ Estado = 'Atencion'; Detalle = ('Servicio: ' + $Servicio.Motivo) }
        }
    }
    return [pscustomobject]@{ Estado = $EstadoIndicador; Detalle = $DetalleIndicador }
}

function Show-Ventana {
    <#
        .SYNOPSIS
            Pinta la ventana de estado y el menu adaptados al ancho real de la terminal.
        .DESCRIPTION
            Calcula geometria responsiva (Compacto / Estandar / Amplio) en cada
            redibujo, muestra telemetria viva de PROGRESO.json y usa semantica
            estricta de colores en PROTECCION, INTEGRIDAD, SERVICIO y ALERTAS.
        .PARAMETER Configuracion
            El objeto de configuracion completo.
        .PARAMETER Datos
            Opcional: resultado ya resuelto de Get-DatosDeVentana.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion,
        [AllowNull()][psobject] $Datos = $null
    )

    $d       = if ($Datos) { $Datos } else { Get-DatosDeVentana -Configuracion $Configuracion }
    $geo     = Get-GeometriaDeConsola
    $script:AnchoTablero = $geo.Ancho
    $p       = $script:Paleta
    $u       = $script:Capacidades.Unicode
    $colorEs = Get-ColorDeEstado -Estado $d.Estado -Paleta $p
    $simbolo = Get-Simbolo -Estado $d.Estado -Unicode $u
    $etEstado = Get-EtiquetaDeEstado -Estado $d.Estado
    $ancho   = $geo.Ancho

    # --- Cabecera: identificacion, reloj vivo y estado real a la derecha -----
    $horaAct = if ($d.PSObject.Properties.Name -contains 'Actualizado' -and $d.Actualizado) { $d.Actualizado } else { (Get-Date).ToString('HH:mm:ss') }
    $izq = 'CONSOLA DE RESPALDO | {0}  ({1})' -f $d.Equipo, $horaAct
    $sepSimbolo = if ($u) { '' } else { ' ' }
    $der = '{0}{1}{2}' -f $simbolo, $sepSimbolo, $etEstado
    $hueco = $ancho - $izq.Length - $der.Length
    if ($hueco -lt 1) {
        $izq = 'RESPALDO | {0}' -f $d.Equipo
        $hueco = [Math]::Max(1, $ancho - $izq.Length - $der.Length)
    }
    Write-Linea ('  {0}{1}{2}{3}{4}{5}{6}' -f `
            ($p.Fuerte + $p.Titulo), $izq, $p.Fin, (' ' * $hueco), $colorEs, $der, $p.Fin)
    Write-Linea (Get-Regla -Paleta $p -Unicode $u -Ancho $ancho)
    foreach ($trozo in @(Split-TextoPorLinea -Texto $d.Detalle -Ancho $ancho)) {
        Write-Linea ('  {0}{1}{2}' -f $p.Tenue, $trozo, $p.Fin)
    }
    Write-Linea ' '

    # --- Destinos: nodo SMB, disco frio y laboratorio VM ---------------------
    $destinos = @($d.Nodo, $d.Disco)
    if ($d.PSObject.Properties.Name -contains 'Laboratorio' -and $d.Laboratorio) { $destinos += $d.Laboratorio }
    foreach ($destino in $destinos) {
        Write-Linea ('  {0} {1} {2} {3}' -f `
            (Format-Celda -Texto $destino.Nombre -Ancho ($geo.DestNombre - 1) -Paleta $p -Color $p.Etiqueta), `
            (Format-Celda -Texto $destino.Situacion -Ancho ($geo.DestSituacion - 1) -Paleta $p -Color $p[$destino.TonoSituacion]), `
            (Format-Celda -Texto $destino.Libres -Ancho ($geo.DestCapacidad - 1) -Paleta $p -Color $p.Tenue), `
            (Format-Celda -Texto ('ult. sync: {0}' -f $destino.UltimaCopia) `
                    -Ancho $geo.DestCopia -Paleta $p -Color $p[$destino.TonoCopia]))
    }

    # --- Barra viva si existe operacion activa en PROGRESO.json --------------
    if ($d.PSObject.Properties.Name -contains 'ProgresoActivo' -and $d.ProgresoActivo -and $d.ProgresoActivo.Activo) {
        $prog = $d.ProgresoActivo
        $barra = Format-BarraDeProgreso -Porcentaje $prog.Porcentaje -Ancho 16 -Unicode $u
        $resProg = Format-ProgresoDeOperacion -Progreso $prog
        $txtVivo = Limit-Texto -Texto $resProg -Maximo ([Math]::Max(20, $ancho - 30))
        Write-Linea ('  {0}EN CURSO   {1}{2}{3}  {4}{5}{3}' -f ($p.Fuerte + $p.Verde), $p.Verde, $barra, $p.Fin, $p.Valor, $txtVivo)
    }
    Write-Linea ' '

    # --- Tabla de volumenes / raices -----------------------------------------
    Write-Linea ('  {0}{1}{2}{3}{4}' -f `
        (Format-Celda -Texto 'VOLUMEN' -Ancho $geo.ColRaiz -Paleta $p -Color $p.Etiqueta), `
        (Format-Celda -Texto 'POL' -Ancho $geo.ColPol -Paleta $p -Color $p.Etiqueta), `
        (Format-Celda -Texto 'DELTA ' -Ancho $geo.ColDelta -Paleta $p -Color $p.Etiqueta -Derecha), `
        (Format-Celda -Texto 'NODO SMB' -Ancho $geo.ColNodo -Paleta $p -Color $p.Etiqueta), `
        (Format-Celda -Texto 'DISCO FRIO' -Ancho $geo.ColDisco -Paleta $p -Color $p.Etiqueta))
    Write-Linea (Get-Regla -Paleta $p -Unicode $u -Ancho $ancho)
    Write-CuerpoDeTabla -Filas $d.Filas -Paleta $p -HorasParaAmbar $d.HorasVerde `
        -RaicesActuales $d.RaicesActuales -Centinelas $d.Centinelas -Geometria $geo
    Write-Linea ' '

    # --- Panel de control con color semantico estricto -----------------------
    Write-LineaDeSumario -Etiqueta 'PROTECCION' -Paleta $p -Partes $d.Proteccion.Partes `
        -Color $p[$d.Proteccion.Tono] -Avisar:([bool]$d.Proteccion.Regla) -Ancho $ancho -AnchoEtiqueta $geo.ColEtiquetaSumario
    Write-LineaDeSumario -Etiqueta 'INTEGRIDAD' -Paleta $p -Partes $d.Integridad.Partes `
        -Color $p[$d.Integridad.Tono] -Avisar:([bool]$d.Integridad.Regla) -Ancho $ancho -AnchoEtiqueta $geo.ColEtiquetaSumario
    Write-LineaDeSumario -Etiqueta 'SERVICIO' -Paleta $p -Partes $d.Servicio.Partes `
        -Color $p[$d.Servicio.Tono] -Avisar:([bool]$d.Servicio.Regla) -Ancho $ancho -AnchoEtiqueta $geo.ColEtiquetaSumario

    if (@($d.Alertas).Count -gt 0) {
        $vis = @($d.Alertas | Select-Object -First 3)
        $hayCrit = @($vis | Where-Object { $_.Nivel -eq 'Critico' }).Count -gt 0
        $colorAl = if ($hayCrit) { $p.Rojo } else { $p.Ambar }
        $txtAl = New-Object System.Collections.Generic.List[string]
        foreach ($al in $vis) {
            $pref = if ($al.Opcion) { '[{0}] ' -f $al.Opcion } else { '' }
            [void]$txtAl.Add($pref + $al.Mensaje)
        }
        $extra = @($d.Alertas).Count - $vis.Count
        if ($extra -gt 0) { [void]$txtAl.Add(('+{0} mas en [6] Diagnostico' -f $extra)) }
        Write-LineaDeSumario -Etiqueta 'ALERTAS' -Paleta $p -Partes $txtAl.ToArray() `
            -Color $colorAl -Avisar -Ancho $ancho -AnchoEtiqueta $geo.ColEtiquetaSumario
    }

    # --- Menu consolidado [1]-[6] --------------------------------------------
    $menu = Get-MenuDelTablero
    Write-Linea ' '
    Write-Linea (Get-Regla -Paleta $p -Unicode $u -Ancho $ancho)
    if ($geo.ColumnasMenu -eq 1) {
        Write-Linea ('  {0}OPERACIONES Y SISTEMA{1}' -f ($p.Fuerte + $p.Titulo), $p.Fin)
        foreach ($item in $menu.Items) {
            Write-Linea ('  {0}' -f (Format-Celda -Texto ('[{0}] {1}' -f $item.Tecla, $item.Etiqueta) -Ancho $ancho -Paleta $p -Color $p.Valor))
        }
    }
    else {
        $c1 = $geo.AnchoColMenu
        $c2 = [Math]::Max(24, $ancho - $c1)
        Write-Linea ('  {0}{1}{2}{3}' -f ($p.Fuerte + $p.Titulo), `
                $menu.Columnas[0].PadRight($c1), $menu.Columnas[1], $p.Fin)
        foreach ($fila in $menu.Filas) {
            Write-Linea ('  {0}{1}' -f `
                (Format-Celda -Texto $fila[0] -Ancho $c1 -Paleta $p -Color $p.Valor), `
                (Format-Celda -Texto $fila[1] -Ancho $c2 -Paleta $p -Color $p.Valor))
        }
    }
    foreach ($lNota in @(Split-TextoPorLinea -Texto $menu.Nota -Ancho $ancho)) {
        Write-Linea ('  {0}{1}{2}' -f $p.Tenue, $lNota, $p.Fin)
    }
    Write-Linea ' '
}

function Get-DatosDeVentana {
    <#
        .SYNOPSIS
            Todo lo que ensena la ventana de estado, ya decidido. No pinta nada.
        .DESCRIPTION
            LAS DOS VENTANAS BEBEN DE AQUI (ADR-0097): la de siempre y la de
            Spectre (panel.ps1). Cada regla -de que color va la ultima copia,
            que cuenta como pendiente- vive en un solo sitio, y las dos formas
            de pintar solo traducen TONOS a su paleta.

            NO ESCANEA NADA. La tabla sale de RAICES.tsv, que escribio el motor
            cuando de verdad midio. Un tablero que tarda minutos en abrirse no
            se abre nunca.
        .PARAMETER Configuracion
            El objeto de configuracion completo.
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion
    )

    $carpetaEstado = Get-CarpetaDeEstado -Configuracion $Configuracion
    $v      = Get-EstadoDelIndicador
    $estado = Read-EstadoRespaldo -Carpeta $carpetaEstado
    $filas  = @(Read-EstadoPorRaiz -Carpeta $carpetaEstado)

    # CRUCE EN VIVO CON EL DISCO LOCAL (<15 ms: 1 nivel en 5 contenedores).
    # Nunca toca el nodo; asi una raiz NN_* nueva o renombrada se ve al instante.
    $raicesActuales = @()
    $huerfanosActuales = @()
    $scanOk = $false
    try {
        $raicesActuales = @(Get-RaicesDeRespaldo -Configuracion $Configuracion)
        $huerfanosActuales = @(Get-HuerfanosDeRespaldo -Configuracion $Configuracion)
        $scanOk = $true
    }
    catch {
        Write-Verbose "No se pudo consultar el disco local para el tablero: $($_.Exception.Message)"
    }

    $centinelasConfig = @($Configuracion.centinelas)
    $centVivo = $null
    try {
        $centVivo = Test-Centinela -Centinelas $centinelasConfig -Contenedores @($Configuracion.contenedores)
    }
    catch {
        Write-Verbose "No se pudieron comprobar centinelas en vivo: $($_.Exception.Message)"
    }

    $unc = '' + $Configuracion.destinos.nodo.unc
    # Test-Path directo y no Test-DestinoNodo: pintar la ventana no debe escribir
    # lineas de ERROR en el registro ni esperar reintentos de medio minuto.
    $nodoVivo = [bool](Test-Path -LiteralPath $unc -ErrorAction SilentlyContinue)
    $libresNodo = $null
    if ($nodoVivo) { $libresNodo = Get-EspacioLibre -Ruta $unc }

    # "ULT. COPIA" SALE DE `copia_momento`, NO DE `momento`. Son cosas distintas
    # y confundirlas produjo la peor mentira del tablero: el 04/09 esta linea
    # decia "ult. copia hoy 20:47" de una corrida que aborto en el freno sin
    # copiar un solo archivo. `momento` es cuando corrio; `copia_momento` es
    # cuando copio bien, y el motor solo lo escribe si la corrida termino en
    # Protegido.
    #
    # SIN LA CLAVE, "nunca" -- y en ambar. Un ESTADO.txt anterior al 08/09 no la
    # tiene, y eso NO se rellena con `momento` para que la linea no vuelva a
    # afirmar una copia que nadie puede sostener. Que diga "nunca" y se corrija
    # sola en la primera corrida buena es preferible a que mienta hoy.
    $ultimaCopia = 'nunca'
    $tonoCopia   = 'Ambar'
    if ($estado.ContainsKey('copia_momento')) {
        $ultimaCopia = Format-Antiguedad -Momento ('' + $estado['copia_momento'])
        if ($ultimaCopia -ne 'nunca') { $tonoCopia = 'Valor' }
    }

    # El disco se conecta A PETICION (seccion 6.3): no hay calendario y es
    # deliberado. Que no este no es una falla, asi que no se pinta en rojo.
    $disco = Get-DiscoFrio -Configuracion $Configuracion 2>$null
    $libresDisco = $null
    if ($disco) { $libresDisco = Get-EspacioLibre -Ruta $disco.Raiz }
    $tonoDisco = 'Valor'
    if (('' + $estado['disco_estado']) -eq 'Atencion') { $tonoDisco = 'Ambar' }
    elseif (('' + $estado['disco_estado']) -eq 'Falla') { $tonoDisco = 'Rojo' }

    $horasVerde = 12
    $ventanasEsp = 0
    try {
        $cadInfo = Get-CadenciaDeCorrida -Configuracion $Configuracion
        $horasVerde = $cadInfo.HuecoNominalMaximoHoras
        $ventanasEsp = [int]$cadInfo.CorridasPorDia
    }
    catch { Write-Verbose "Cadencia ilegible; el corte del verde se queda en $horasVerde h: $($_.Exception.Message)" }

    $lecturaLab = Read-LecturaDelLaboratorio -Carpeta $carpetaEstado
    $progresoActivo = Read-ProgresoDeOperacion -Carpeta $carpetaEstado
    $laboratorio = Get-DestinoDelLaboratorio -Estado $estado `
        -Marca (Get-MarcaDeCorrida -Carpeta $carpetaEstado -Archivo 'LABORATORIO.lock') `
        -Progreso (Read-ProgresoDelLaboratorio -Carpeta $carpetaEstado) `
        -LecturaEnCurso $lecturaLab

    $modeloTabla = @(Get-FilasDeTabla -Filas $filas -HorasParaAmbar $horasVerde `
            -RaicesActuales $raicesActuales -Centinelas $centinelasConfig)

    $proteccion = Resolve-EstadoDeProteccion -CentinelasConfig $centinelasConfig -CentinelasVivo $centVivo `
        -Estado $estado -ModeloTabla $modeloTabla
    $integridad = Resolve-EstadoDeIntegridad -Estado $estado
    $motorSalud = $null
    try { $motorSalud = Test-MotorIntacto -Tareas @() } catch { $motorSalud = $null }
    $servicio = Resolve-EstadoDeServicio -VentanasEsperadas $ventanasEsp -MotorIntacto $motorSalud

    $resumenLab = Get-ResumenDelLaboratorio -Configuracion $Configuracion -Estado $estado
    $argsPendiente = @{
        Estado         = $estado
        Disco          = $disco
        Filas          = $filas
        Laboratorio    = $resumenLab
        ModeloTabla    = $modeloTabla
        CentinelasVivo = $centVivo
        LecturaEnCurso = $lecturaLab
    }
    if ($scanOk) { $argsPendiente['HuerfanosActuales'] = $huerfanosActuales }
    $pendienteLegado = @(Get-ResumenPendiente @argsPendiente)
    $alertas = @(Get-AlertaPriorizada @argsPendiente -Servicio $servicio -Integridad $integridad)

    $veredicto = Resolve-VeredictoDeConsola -EstadoIndicador ('' + $v.Estado) -DetalleIndicador ('' + $v.Detalle) `
        -Proteccion $proteccion -Integridad $integridad -Servicio $servicio

    return [pscustomobject]@{
        Equipo         = '' + $Configuracion.destinos.nodo.prefijoEquipo
        Estado         = '' + $veredicto.Estado
        Detalle        = '' + $veredicto.Detalle
        Actualizado    = (Get-Date).ToString('HH:mm:ss')
        ProgresoActivo = $progresoActivo
        LecturaActiva  = ($null -ne $lecturaLab)
        Nodo           = [pscustomobject]@{
            Nombre        = 'NODO SMB'
            Situacion     = $(if ($nodoVivo) { 'En linea' } else { 'FUERA DE LINEA' })
            TonoSituacion = $(if ($nodoVivo) { 'Verde' } else { 'Rojo' })
            Libres        = (Format-Espacio -Bytes $libresNodo)
            UltimaCopia   = $ultimaCopia
            TonoCopia     = $tonoCopia
        }
        Disco          = [pscustomobject]@{
            Nombre        = 'DISCO FRIO'
            Situacion     = $(if ($disco) { 'Montado' } else { 'Desconectado' })
            TonoSituacion = $(if ($disco) { 'Verde' } else { 'Gris' })
            Libres        = (Format-Espacio -Bytes $libresDisco)
            UltimaCopia   = (Format-Antiguedad -Momento ('' + $estado['disco_momento']))
            TonoCopia     = $tonoDisco
        }
        Laboratorio    = $laboratorio
        Filas          = $filas
        RaicesActuales = $raicesActuales
        Centinelas     = $centinelasConfig
        HorasVerde     = $horasVerde
        Proteccion     = $proteccion
        Integridad     = $integridad
        Servicio       = $servicio
        Alertas        = $alertas
        # Claves heredadas conservadas para compatibilidad de pruebas/consumidores.
        Seguridad      = $proteccion.Partes
        Comprobado     = $integridad.Partes
        TonoComprobado = $integridad.Tono
        Automatismo    = $servicio.Partes
        Pendiente      = $pendienteLegado
    }
}

function Get-DestinoDelLaboratorio {
    <#
        .SYNOPSIS
            La fila LAB VMWARE de la ventana, ya decidida. Funcion pura.
        .DESCRIPTION
            Seccion 5.2: el laboratorio se guarda en el nodo a peticion y fuera
            del motor. Hasta el 2026-10-09 la ventana no lo nombraba en ningun
            sitio -solo raices de C:- aunque es el mayor volumen que viaja.

            QUE SE ENSENA, de peor a mejor:
              marca viva                         guardando    verde
              marca muerta, o Copiando sin marca CORTADO      rojo
              el ultimo guardado fallo           FALLO        rojo
              copiado, falta el cotejo en la Pi  sin cotejar  ambar
              copiado y cotejado                 cotejado     verde
              nunca se anoto                     a peticion   gris

            CORTADO ES ROJO porque el laboratorio es un espejo: un guardado
            interrumpido deja a medias la copia del nodo de la VM que iba
            subiendo.

            "ULT. COPIA" SALE DE laboratorio_copia Y NO DE laboratorio_momento:
            la segunda se escribe al empezar, y pintarla seria anunciar una
            copia que todavia no termino -el error del 04/09-.
        .PARAMETER Estado
            Lo que devuelve Read-EstadoRespaldo.
        .PARAMETER Marca
            Lo que devuelve Get-MarcaDeCorrida -Archivo LABORATORIO.lock.
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][hashtable] $Estado,
        [Parameter(Mandatory)][psobject] $Marca,
        [AllowNull()][psobject] $Progreso = $null,
        [AllowNull()][psobject] $LecturaEnCurso = $null
    )

    $ultimo = '' + $Estado['laboratorio_estado']
    $metodo = '' + $Estado['laboratorio_metodo']
    $situacion = 'a peticion'
    $tono = 'Gris'
    $libres = '' + $Estado['laboratorio_tamano']
    if ($Marca.Existe -and -not $Marca.Vieja) {
        $situacion = 'guardando'; $tono = 'Verde'
        if ($Progreso -and $Progreso.Reciente) {
            $libres = '{0}% {1}MB/s {2}' -f $Progreso.Porcentaje, $Progreso.MbPorSegundo, $Progreso.Vm
        }
        elseif ($metodo -eq 'foto-vss') { $libres = 'foto, {0} min' -f $Marca.Minutos }
        else { $libres = 'lleva {0} min' -f $Marca.Minutos }
    }
    elseif ($LecturaEnCurso) {
        $situacion = 'leyendo Pi'; $tono = 'Ambar'
        $libres = '{0}m ({1} arch.)' -f $LecturaEnCurso.Minutos, $LecturaEnCurso.TotalArchivos
    }
    elseif ($Marca.Existe -or $ultimo -eq 'Copiando') { $situacion = 'CORTADO'; $tono = 'Rojo' }
    elseif ($ultimo -eq 'Falla') { $situacion = 'FALLO'; $tono = 'Rojo' }
    elseif ($ultimo -eq 'Atencion') { $situacion = 'sin cotejar'; $tono = 'Ambar' }
    elseif ($ultimo -eq 'Protegido') { $situacion = 'cotejado'; $tono = 'Verde' }

    $ultimaCopia = Format-Antiguedad -Momento ('' + $Estado['laboratorio_copia'])
    return [pscustomobject]@{
        Nombre        = 'LAB VMWARE'
        Situacion     = $situacion
        TonoSituacion = $tono
        Libres        = $libres
        UltimaCopia   = $ultimaCopia
        TonoCopia     = $(if ($ultimaCopia -eq 'nunca') { 'Ambar' } else { 'Valor' })
    }
}

function Get-MenuDelTablero {
    <#
        .SYNOPSIS
            Menu consolidado en 6 opciones numeradas ([1]-[6]), en dos columnas
            equilibradas y lista secuencial para modo compacto.
        .DESCRIPTION
            CADA OPCION ES UN OBJETIVO (2026-11-29, vivo.ps1 cuenta el porque y
            las fuentes). [1] respalda ya: revisa, copia y comprueba sin mas
            preguntas. [2] y [3] tienen como mucho dos opciones: hacerlo y
            comprobarlo a fondo. Simular, actualizar o re-detectar dejaron de
            ser opciones: son pasos que la operacion hace sola.
            Los parametros de proteccion siguen declarados en respaldo.jsonc.
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param()

    $items = @(
        [pscustomobject]@{ Tecla = '1'; Etiqueta = 'Respaldar ahora (nodo SMB)';      Grupo = 'OPERACIONES' }
        [pscustomobject]@{ Tecla = '2'; Etiqueta = 'Copia fria (NAS-COLD-01)';        Grupo = 'OPERACIONES' }
        [pscustomobject]@{ Tecla = '3'; Etiqueta = 'Maquinas virtuales (VMware_LAB)'; Grupo = 'OPERACIONES' }
        [pscustomobject]@{ Tecla = '4'; Etiqueta = 'Recuperacion (_SEMILLA)';         Grupo = 'SISTEMA' }
        [pscustomobject]@{ Tecla = '5'; Etiqueta = 'Programacion y servicio';         Grupo = 'SISTEMA' }
        [pscustomobject]@{ Tecla = '6'; Etiqueta = 'Diagnostico e inventario';        Grupo = 'SISTEMA' }
    )
    return [pscustomobject]@{
        Columnas = @('OPERACIONES', 'MANTENIMIENTO Y SISTEMA')
        Filas    = @(
            , @('[1] Respaldar ahora (nodo SMB)',      '[4] Recuperacion (_SEMILLA)')
            , @('[2] Copia fria (NAS-COLD-01)',        '[5] Programacion y servicio')
            , @('[3] Maquinas virtuales (VMware_LAB)', '[6] Diagnostico e inventario')
        )
        Items    = $items
        Nota     = '[Enter] Refrescar  [0] Salir  |  Config: 3-Config/respaldo.jsonc'
    }
}

# ---------------------------------------------------------------------------
#  LA FORMA COMUN DE LAS OPCIONES  -  pendiente 27
#
#  El responsable lo abrio mirando la pantalla el 2026-09-02: "las opciones
#  deben de hacer algo concreto con inicio y fin y no existir de adorno, eso se
#  ve vibecodeado". Tenia razon y habia evidencia: la opcion [2] hacia
#  Select-Object sobre una propiedad llamada Freno cuando se llama Frenos, asi
#  que imprimia "Freno :" con nada detras. Eso NO sale vacio: SALE PEOR -- se
#  lee como "no hubo freno", una afirmacion tranquilizadora que nadie habia
#  comprobado, en la unica pantalla que no puede mentir.
#
#  LA FORMA, y no se estrena vocabulario. Cada opcion se comporta como un
#  mini-aviso del nodo, con las tres piezas que internal/aviso ya declara
#  obligatorias -- titulo, hechos, recomendacion:
#
#    ANUNCIO    una linea al empezar. Dice SI ESCRIBE O NO, DONDE y cuanto tarda.
#    HECHOS     lo del medio. Nunca un objeto crudo; como mucho una tabla.
#    VEREDICTO  una linea al terminar, que empieza por una de cuatro palabras
#               que YA existen en este proyecto -- OK, ATENCION, FALLO,
#               SIN DATOS -- y LLEVA SIEMPRE LA CIFRA QUE LA SOSTIENE.
#    ACCION     solo si no es OK. Que hacer ahora.
#
#  SIN CIFRA NO HAY VEREDICTO. Y SIN DATOS es la pieza que faltaba: "no pude
#  mirar" tiene que ser distinguible de "mire y esta bien", o una comprobacion
#  que no pudo hacerse acaba pareciendose a un verde.
# ---------------------------------------------------------------------------

function Write-Anuncio {
    <#
        .SYNOPSIS
            La linea de apertura de una opcion: que va a hacer y con que riesgo.
        .PARAMETER Que
            La accion, en tres o cuatro palabras.
        .PARAMETER Detalle
            Si escribe o no, donde, y cuanto puede tardar.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string] $Que,
        [ValidateNotNull()][string] $Detalle = ''
    )
    $p = $script:Paleta
    Write-Linea ('   {0}> {1}{2}' -f ($p.Fuerte + $p.Titulo), $Que, $p.Fin)
    if ($Detalle) { Write-Linea ('     {0}{1}{2}' -f $p.Tenue, $Detalle, $p.Fin) }
}

function Write-Veredicto {
    <#
        .SYNOPSIS
            La linea de cierre de una opcion. Afirma algo, con su cifra.
        .DESCRIPTION
            CUATRO PALABRAS Y NO MAS, y son las que este proyecto ya usa: OK,
            ATENCION y FALLO son el vocabulario de severidad de la seccion 11, y
            SIN DATOS es el quinto estado del indicador de la seccion 10.2.
            Estrenar una quinta seria tener dos escalas para lo mismo.
        .PARAMETER Nivel
            OK, ATENCION, FALLO o SIN DATOS.
        .PARAMETER Frase
            Que se afirma. Con su numero.
        .PARAMETER Accion
            Que hacer ahora. De hecho obligatorio en todo lo que no sea OK: el
            charter dice que toda alerta tiene que ser accionable.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('OK', 'ATENCION', 'FALLO', 'SIN DATOS')]
        [string] $Nivel,

        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string] $Frase,
        [ValidateNotNull()][string] $Accion = ''
    )
    $p = $script:Paleta
    $color = switch ($Nivel) {
        'OK'       { $p.Verde }
        'ATENCION' { $p.Ambar }
        'FALLO'    { $p.Rojo }
        default    { $p.Gris }
    }

    # SE PARTE POR PALABRAS, CON SANGRIA COLGANTE, Y ESTO NO ES ESTETICA.
    #
    # La primera version se salia del ancho de la consola y la terminal la
    # cortaba a mitad de una cifra: "...Copiaria" / " 67 y borraria 3.". Un
    # veredicto partido en el peor sitio se lee mal justo el dia malo, y ademas
    # el corte lo hace la ventana, asi que cambia de tamano con ella.
    #
    # Se descubrio MIRANDO EL BUFFER de una consola real -- no leyendo el
    # codigo, donde la frase parece caber-. Es el mismo metodo con el que la
    # ventana destapo dos defectos el 2026-09-02.
    $ancho = 96
    try {
        $w = $Host.UI.RawUI.BufferSize.Width
        # Menos el margen y la columna del nivel; y con suelo, porque una
        # consola estrecha no puede dejar el texto en dos caracteres.
        if ($w -gt 40) { $ancho = [Math]::Max(40, $w - 16) }
    }
    catch { Write-Verbose 'Sin consola medible: se usa el ancho por omision.' }

    $lineas = Format-TextoAjustado -Texto $Frase -Ancho $ancho
    Write-Linea ('   {0}{1,-9}{2} {3}' -f $color, $Nivel, $p.Fin, $lineas[0])
    foreach ($resto in $lineas | Select-Object -Skip 1) {
        Write-Linea ('                {0}' -f $resto)
    }

    if ($Accion) {
        foreach ($l in (Format-TextoAjustado -Texto $Accion -Ancho $ancho)) {
            Write-Linea ('             {0}{1}{2}' -f $p.Tenue, $l, $p.Fin)
        }
    }
}

function Format-TextoAjustado {
    <#
        .SYNOPSIS
            Parte un texto por palabras a un ancho dado. Nunca corta una palabra.
        .DESCRIPTION
            Existe porque las cifras son lo que sostiene un veredicto, y una
            cifra partida por la mitad deja de ser una cifra. Cortar por palabras
            garantiza que "0.26 %" o "26927" lleguen enteros a la misma linea.
        .PARAMETER Texto
            Lo que hay que partir.
        .PARAMETER Ancho
            Caracteres por linea.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string] $Texto,
        [ValidateRange(20, 500)][int] $Ancho = 96
    )

    # LA COMA NO ES UN ADORNO: SIN ELLA ESTA FUNCION MIENTE SOBRE SU TIPO.
    # PowerShell DESENVUELVE un arreglo de un solo elemento al salir de una
    # funcion, asi que un texto que cabia en una linea volvia como cadena suelta
    # -- y el llamador, que hace $lineas[0] esperando la primera LINEA, se
    # quedaba con la primera LETRA. El veredicto salia literalmente "ATENCION E".
    #
    # Se vio pulsando la opcion [3] en una consola de verdad el 2026-09-03. Las
    # pruebas no lo cazaban porque todas sus frases eran largas y se partian en
    # dos o mas lineas: el arreglo sobrevivia por accidente. Afectaba a las once
    # opciones, no solo a esa.
    if ([string]::IsNullOrWhiteSpace($Texto)) { return , @('') }

    $salida = New-Object System.Collections.Generic.List[string]
    $actual = ''
    foreach ($palabra in ($Texto -split '\s+')) {
        if ($actual -eq '') { $actual = $palabra; continue }
        if (($actual.Length + 1 + $palabra.Length) -le $Ancho) {
            $actual = '{0} {1}' -f $actual, $palabra
        }
        else {
            $salida.Add($actual)
            $actual = $palabra
        }
    }
    if ($actual -ne '') { $salida.Add($actual) }
    return , $salida.ToArray()
}

function Show-VeredictoDelCotejo {
    <#
        .SYNOPSIS
            Lo que el cotejo tiene que contestar: si lo guardado en el nodo
            dice lo mismo que el original, y con cuantos archivos leidos.
        .DESCRIPTION
            SE COTEJA CONTRA EL ORIGINAL DE ESTE EQUIPO. Eso era exactamente lo
            que la pantalla no decia: la opcion se llamaba "verificar el nodo",
            volcaba una lista cruda, y quien la miraba no sabia contra que se
            verificaba ni si el resultado era bueno.

            DOS PREGUNTAS DISTINTAS, Y NO SE MEZCLAN:

              coincidencia   la ESTRUCTURA -- que archivos faltan alli o sobran
              huella         el CONTENIDO  -- unos cuantos se leen enteros y se
                             comparan byte a byte

            UNA HUELLA DISTINTA ES MAS GRAVE QUE UN ARCHIVO QUE FALTA, y por eso
            una manda FALLO y la otra ATENCION. Un archivo que falta se copia en
            la siguiente corrida y el sistema se cura solo. Un contenido que no
            coincide significa que lo guardado NO ES lo que se creia tener, y
            ninguna corrida futura lo va a notar: robocopy compara fecha y
            tamano, no contenido. Es el mismo agujero que abrio la opcion [9]
            tras el apagon del 2026-09-02.
        .PARAMETER Resultado
            Lo que devuelve verificar.ps1.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][AllowNull()] $Resultado
    )

    if ($null -eq $Resultado) {
        Write-Veredicto -Nivel 'SIN DATOS' -Frase 'El cotejo no devolvio nada.' `
            -Accion 'Revisa el registro del dia en LOCALAPPDATA\NasRespaldo\registro.'
        return
    }

    # "No pude mirar" NO es "mire y esta bien". Es la distincion que sostiene
    # todo el vocabulario de la seccion 11, y con el nodo apagado es la unica
    # respuesta honesta.
    if (-not $Resultado.NodoVivo) {
        Write-Veredicto -Nivel 'SIN DATOS' -Frase 'El nodo no respondio: no se cotejo nada.' `
            -Accion 'Comprueba que el NAS esta encendido y en la red, y vuelve a intentarlo.'
        return
    }

    $coinc = @($Resultado.Coincidencias | Where-Object { $null -ne $_ })
    $huel = @($Resultado.Huellas | Where-Object { $null -ne $_ })

    if ($coinc.Count -eq 0 -and $huel.Count -eq 0) {
        Write-Veredicto -Nivel 'SIN DATOS' -Frase 'No se llego a cotejar ninguna raiz.' `
            -Accion 'Comprueba que las raices declaradas existen y vuelve a intentarlo.'
        return
    }

    # UNA FILA POR RAIZ con las dos preguntas al lado. Select-Object -First 1 y
    # no [0]: bajo StrictMode indexar un arreglo vacio lanza, y una raiz sin
    # huellas es un caso normal cuando la muestra es cero.
    #
    # SIN ESTRUCTURA, SOLO HUELLAS: es el cotejo que [1] hace justo despues de
    # copiar (verificar.ps1 -SoloHuellas), donde repetir robocopy /L sobre las
    # ocho raices no diria nada nuevo. Las filas salen entonces de las huellas.
    if ($coinc.Count -gt 0) {
        $filas = @(foreach ($c in $coinc) {
                $h = $huel | Where-Object { $_.Raiz -eq $c.Raiz } | Select-Object -First 1
                [pscustomobject]@{
                    Raiz      = (Split-Path $c.Raiz -Leaf)
                    Clase     = $c.Clase
                    Faltan    = $c.Faltan
                    Sobran    = $c.Sobran
                    Leidos    = $(if ($h) { $h.Comprobados } else { 0 })
                    Distintos = $(if ($h) { @($h.Diferencias).Count } else { 0 })
                }
            })
    }
    else {
        $filas = @(foreach ($h in $huel) {
                [pscustomobject]@{
                    Raiz      = (Split-Path $h.Raiz -Leaf)
                    Clase     = ''
                    Faltan    = 0
                    Sobran    = 0
                    Leidos    = $h.Comprobados
                    Distintos = @($h.Diferencias).Count
                }
            })
    }

    Write-Linea ''
    Show-Texto -Objeto $filas
    Write-Linea ''

    $leidos = ($filas | Measure-Object -Property Leidos -Sum).Sum
    $distintos = ($filas | Measure-Object -Property Distintos -Sum).Sum
    $faltan = ($filas | Measure-Object -Property Faltan -Sum).Sum
    $sobran = ($filas | Measure-Object -Property Sobran -Sum).Sum

    if ($distintos -gt 0) {
        Write-Veredicto -Nivel 'FALLO' -Frase (
            '{0} de los {1} archivos leidos NO coinciden con su original. Lo guardado en el nodo no es lo que se creia tener.' -f $distintos, $leidos) `
            -Accion 'Vuelve a pulsar [1]: copia y comprueba otra vez. Si repite, el problema no es la copia sino el origen o el disco del nodo.'
        return
    }

    if ($faltan -gt 0 -or $sobran -gt 0) {
        Write-Veredicto -Nivel 'ATENCION' -Frase (
            'El contenido coincide en los {0} archivos leidos, pero la estructura no: faltan {1} en el nodo y sobran {2}.' -f $leidos, $faltan, $sobran) `
            -Accion 'Es lo esperable si hubo cambios desde la ultima corrida. [1] los pone al dia.'
        return
    }

    # LEER CERO NO ES COMPROBAR (Test-CotejoLimpio): sin un solo archivo leido,
    # "0 diferencias" es cierto por definicion y no dice nada.
    if ($leidos -eq 0) {
        Write-Veredicto -Nivel 'SIN DATOS' -Frase 'No se llego a releer ningun archivo: no se puede decir si lo guardado coincide.' `
            -Accion 'Comprueba que el NAS responde y vuelve a pulsar [1].'
        return
    }

    # LA CIFRA QUE SOSTIENE EL VERDE ES "leidos enteros", no "raices miradas":
    # comparar fechas no demuestra nada sobre el contenido, y es justo lo que
    # esta opcion existe para comprobar.
    Write-Veredicto -Nivel 'OK' -Frase (
        'Lo guardado en el nodo coincide con el original. {0} raices cotejadas y {1} archivos leidos enteros y comparados, 0 diferencias.' -f
        $coinc.Count, $leidos)
}

function Show-VeredictoDelAutomatismo {
    <#
        .SYNOPSIS
            Lo que [5] tiene que contestar: si el automatismo esta vivo
            y si algo le ha metido mano al motor.
        .DESCRIPTION
            DOS DEFECTOS QUE ESTA FUNCION CORRIGE, y los dos se vieron pulsando
            la opcion:

            (1) Se volcaba NextRunTime en crudo. ESE NUMERO NO ES UNA PROMESA:
                el Programador re-sortea el retraso en cada consulta, asi que
                leerlo diez veces da diez horas distintas. Ensenarlo es publicar
                como compromiso un numero que cambia solo -- el mismo error que
                ya se corrigio en la linea de resumen del tablero.

            (2) Se volcaba LastTaskResult sin traducir. "267009" no le dice nada
                a nadie; significa "esta corriendo ahora".

            Y ANADE LA COMPROBACION QUE PIDIO EL RESPONSABLE el 2026-09-02, por
            el antivirus: que las piezas del motor sigan estando. Ver
            Test-MotorIntacto.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param()

    $filas = New-Object System.Collections.Generic.List[psobject]
    foreach ($par in @(
            @{ Eti = 'motor'; Tarea = $script:Ctx.NombreTarea },
            @{ Eti = 'icono'; Tarea = $script:Ctx.NombreIndicador },
            @{ Eti = 'disco'; Tarea = $script:Ctx.NombreDiscoFrio })) {
        $t = Get-ScheduledTask -TaskName $par.Tarea -ErrorAction SilentlyContinue
        if (-not $t) {
            $filas.Add([pscustomobject]@{ Pieza = $par.Eti; Estado = 'NO EXISTE'; Ventanas = ''; Ultima = ''; Resultado = '' })
            continue
        }
        $info = $t | Get-ScheduledTaskInfo -ErrorAction SilentlyContinue
        $ultima = ''
        $codigo = ''
        if ($info) {
            # 11/30/1999 es el "nunca" del Programador de tareas.
            if ($info.LastRunTime -and $info.LastRunTime.Year -gt 2000) {
                $ultima = '{0:dd/MM HH:mm}' -f $info.LastRunTime
            }
            else { $ultima = 'nunca' }
            $codigo = switch ($info.LastTaskResult) {
                0       { 'correcta' }
                267009  { 'corriendo ahora' }
                267011  { 'nunca ha corrido' }
                default { ('codigo {0}' -f $info.LastTaskResult) }
            }
        }
        $ventanas = switch ($par.Eti) {
            'motor' { '' + @($t.Triggers).Count }
            'disco' { 'auto' }
            default { '-' }
        }
        $filas.Add([pscustomobject]@{
                Pieza     = $par.Eti
                Estado    = '' + $t.State
                Ventanas  = $ventanas
                Ultima    = $ultima
                Resultado = $codigo
            })
    }

    $p = $script:Paleta
    Write-Linea ''
    Show-Texto -Objeto $filas.ToArray()
    # NO SE ENSENA LA PROXIMA HORA, Y SE DICE POR QUE. Ver la cabecera.
    Write-Linea ('   {0}La hora exacta de la proxima corrida no se puede saber: Windows la sortea{1}' -f $p.Tenue, $p.Fin)
    Write-Linea ('   {0}dentro de la ventana y solo la fija al disparar.{1}' -f $p.Tenue, $p.Fin)
    Write-Linea ''

    $motor = Test-MotorIntacto
    foreach ($f in @($motor.PiezasFallan)) { Write-Warning ('PIEZA DEL MOTOR: {0}' -f $f) }
    foreach ($f in @($motor.TareasFallan)) { Write-Warning ('TAREA: {0}' -f $f) }

    if ($motor.Intacto) {
        Write-Veredicto -Nivel 'OK' -Frase (
            'El automatismo esta vivo: {0} tareas en pie y las {1} piezas del motor intactas.' -f
                $motor.TareasTotal, $motor.PiezasTotal)
        return
    }

    $rotas = @($motor.PiezasFallan).Count + @($motor.TareasFallan).Count
    Write-Veredicto -Nivel 'FALLO' -Frase (
        '{0} de {1} comprobaciones fallan: el respaldo automatico NO esta garantizado.' -f
            $rotas, ($motor.PiezasTotal + $motor.TareasTotal)) `
        -Accion 'Si falta un archivo, revisa la cuarentena del antivirus. Si falta una tarea, re-registrala desde [5] -> [1] -> [6].'
}

function Show-RevisionDelDisco {
    <#
        .SYNOPSIS
            Ensena lo que la revision a fondo encontro en el disco frio.
        .DESCRIPTION
            NO REPARA AQUI. Ensena, y si hay algo roto la pantalla de [2] -> [2]
            ofrece reescribirlo con su original justo debajo: pisa archivos, y
            eso lo decide una persona (seccion 9). Nunca borra nada.

            UN INDICIO NO ES UN ARCHIVO ROTO. Get-ArchivosEnVuelo selecciona por
            fecha y tamano; la huella (Test-HuellaEnVuelo) dice si el contenido
            es otro. Si coincide, solo le falto la fecha y no hay nada que hacer.
        .PARAMETER Revision
            Lo que devuelve Test-DiscoFrioEnVuelo, o $null si no se pudo mirar.
        .PARAMETER Rotos
            Lo que la huella dio por distinto. Sin el, todo indicio cuenta.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][AllowNull()][psobject] $Revision,
        [AllowNull()][psobject[]] $Rotos = $null
    )

    if (-not $Revision) {
        Write-Veredicto -Nivel 'SIN DATOS' -Frase 'El disco frio no esta conectado: no se reviso nada.' `
            -Accion 'Conectalo y vuelve a [2] -> [2].'
        return
    }

    $revisadas = @($Revision.Revisadas).Count
    $saltadas = @($Revision.Saltadas)
    $indicios = @($Revision.EnVuelo)
    # @() FUERA DEL if: una lista vacia que sale de un if llega como $null, y
    # bajo StrictMode su .Count lanza.
    $malos = @(if ($null -ne $Rotos) { $Rotos } else { $indicios })

    Write-Linea ('   Raices revisadas: {0}' -f $revisadas)
    foreach ($s in $saltadas) {
        Write-Warning ('NO REVISADO ({0}): {1}' -f $s.Lado, $s.Motivo)
    }

    if ($malos.Count -eq 0 -and $saltadas.Count -eq 0) {
        $extra = ''
        if ($indicios.Count -gt 0) { $extra = ' ({0} solo tenian la fecha cambiada: el contenido es el mismo)' -f $indicios.Count }
        Write-Veredicto -Nivel 'OK' -Frase ('{0} raices revisadas en el disco frio: 0 archivos rotos{1}.' -f $revisadas, $extra)
        return
    }
    if ($malos.Count -eq 0) {
        Write-Veredicto -Nivel 'ATENCION' -Frase ('{0} raices revisadas sin archivos rotos, pero {1} no se pudieron mirar.' -f $revisadas, $saltadas.Count) `
            -Accion 'No equivale a "limpio": mira los avisos de arriba (por ejemplo si el NAS no respondio) y repite [2] -> [2].'
        return
    }

    Write-Linea ''
    Show-Texto -Objeto ($malos | Select-Object -First 25 Relativa, Motivo)
    Write-Linea ''
    Write-Veredicto -Nivel 'FALLO' -Frase ('{0} archivo(s) rotos en el disco frio ({1} raices revisadas).' -f $malos.Count, $revisadas) `
        -Accion 'Se reescriben con su original desde aqui mismo (opcion de abajo). Nunca se borra nada.'
}

function Show-EstadoDeSemilla {
    <#
        .SYNOPSIS
            Lo que se sabe de la semilla y del ensayo de restauracion.
        .DESCRIPTION
            LO QUE ESTO ES Y LO QUE NO ES. La comprobacion (Test-SemillaEnNodo)
            dice que la semilla ESTA y SE LEE. El criterio 11 -restaurar de
            verdad en una maquina limpia, cronometrado- lo hace una persona y se
            anota en [4] -> [2]. Una semilla que nadie ha restaurado nunca es
            una promesa, no un respaldo: por eso sin ensayo sale en ambar.
        .PARAMETER Comprobacion
            Lo que devuelve Test-SemillaEnNodo.
        .PARAMETER Estado
            ESTADO.txt ya leido, para la fecha del ultimo ensayo.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][AllowNull()][psobject] $Comprobacion,
        [Parameter(Mandatory)][AllowEmptyCollection()][hashtable] $Estado
    )

    if (-not $Comprobacion) {
        Write-Veredicto -Nivel 'SIN DATOS' -Frase 'No se llego a comprobar la semilla.' -Accion 'Repite [4] -> [1].'
        return
    }
    Write-Linea ('   Semilla en: {0}' -f $Comprobacion.Raiz)
    if (-not $Comprobacion.Existe) {
        Write-Veredicto -Nivel 'FALLO' -Frase 'La semilla no esta en el NAS (_SEMILLA no encontrada).' `
            -Accion '[4] -> [1] la vuelve a crear.'
        return
    }
    Write-Linea ''
    Show-Texto -Objeto (@($Comprobacion.Archivos) | Select-Object Nombre, Bytes, Fecha) -Vacio 'La carpeta de la semilla esta VACIA.'
    Write-Linea ''
    if (-not $Comprobacion.Correcto) {
        Write-Veredicto -Nivel 'FALLO' -Frase ('La semilla esta incompleta ({0} archivo(s), falta o esta vacio RESTAURAR.ps1).' -f @($Comprobacion.Archivos).Count) `
            -Accion '[4] -> [1] la regenera.'
        return
    }

    $ensayo = '' + $Estado['restauracion_momento']
    if (-not $ensayo) { $ensayo = '' + $Estado['restauracion_probada'] }
    if ($ensayo -and ('' + $Estado['restauracion_estado']) -ne 'Falla') {
        Write-Veredicto -Nivel 'OK' -Frase ('Semilla legible en el NAS: {0} archivos, RESTAURAR.ps1 con {1} lineas. Ultimo ensayo de restauracion: {2}.' -f
            @($Comprobacion.Archivos).Count, $Comprobacion.LineasGuion, (Format-Antiguedad -Momento $ensayo))
        return
    }
    Write-Veredicto -Nivel 'ATENCION' -Frase ('Semilla legible en el NAS ({0} archivos, RESTAURAR.ps1 con {1} lineas), pero falta un ensayo de restauracion que haya salido bien.' -f
        @($Comprobacion.Archivos).Count, $Comprobacion.LineasGuion) `
        -Accion 'Pruebala en una VM limpia y anotalo en [4] -> [2] (criterio 11).'
}

function Show-HorarioActual {
    <#
        .SYNOPSIS
            Pinta el horario vigente y las tres cifras que cuelgan de el.
        .DESCRIPTION
            LAS TRES CIFRAS DE ABAJO NO SON ADORNO, Y VAN JUNTAS A PROPOSITO: son
            exactamente lo que se mueve solo cuando se mueve una ventana.

              hueco maximo   se CALCULA de las ventanas; nadie lo elige
              umbral         cuando el icono pasa a ambar; tiene que ser MAYOR
                             que el hueco o avisaria de algo que no ha pasado
              Healthchecks   period y grace del testigo externo

            La tercera es la unica que este programa NO puede cambiar: vive en la
            web de Healthchecks. Por eso se ensena siempre, con los numeros ya
            calculados: mover una ventana y no tocarla alli deja al vigilante
            externo juzgando con un horario que ya no existe, y eso no falla --
            se queda callado, o grita sin motivo.
        .PARAMETER Cadencia
            Lo que devuelve Get-CadenciaDeCorrida.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][psobject] $Cadencia
    )

    $p = $script:Paleta
    Write-Linea ''
    Write-Linea ('   {0}HORARIO ACTUAL{1}        {2} corridas al dia, a minuto sorteado' -f `
        ($p.Fuerte + $p.Titulo), $p.Fin, $Cadencia.CorridasPorDia)
    foreach ($v in $Cadencia.Ventanas) {
        Write-Linea ('     {0}   {1} - {2}    {3} h' -f `
                $v.Indice, $v.Inicio, $v.Fin, ([math]::Round($v.LargoMinutos / 60, 2)))
    }
    Write-Linea ''
    Write-Linea ('     Peor hueco entre corridas   {0,5} h   (se calcula, no se elige)' -f $Cadencia.HuecoNominalMaximoHoras)
    Write-Linea ('     Avisa sin corrida buena     {0,5} h   (cuando el icono pasa a ambar)' -f $Cadencia.HorasParaAvisar)
    Write-Linea ('     {0}En Healthchecks: period {1} h, grace {2} h{3}' -f `
            $p.Tenue, $Cadencia.HuecoNominalMaximoHoras, `
        ([math]::Round($Cadencia.HorasParaAvisar - $Cadencia.HuecoNominalMaximoHoras, 2)), $p.Fin)
}

function Set-HorarioConVistaPrevia {
    <#
        .SYNOPSIS
            Ensena que pasaria con el horario nuevo, lo confirma, lo escribe y
            vuelve a registrar la tarea.
        .DESCRIPTION
            SE ENSENA ANTES DE ESCRIBIR, Y LA VISTA PREVIA ES REAL: se obtiene
            llamando a Set-HorarioDeRespaldo con -WhatIf, que valida entero -- si
            las ventanas se solapan o el umbral queda corto, lanza ahi mismo -- y
            no escribe ni un byte. No es una simulacion aparte que pudiera
            separarse del original: es el mismo codigo con la escritura apagada.

            Y DESPUES DE ESCRIBIR SE VUELVE A REGISTRAR LA TAREA, siempre. Sin
            eso, el archivo diria una cosa y el Programador de Windows seguiria
            disparando a las horas viejas: el tablero ensenaria un horario que no
            es el que corre. Es el peor resultado posible de esta pantalla, asi
            que no se ofrece como paso aparte ni se pregunta.
        .PARAMETER Ventanas
            Las ventanas nuevas.
        .PARAMETER HorasParaAvisar
            Umbral nuevo. CERO conserva el actual.
        .PARAMETER RutaConfiguracion
            El .jsonc, si no es el de por omision.
    #>
    # ConfirmImpact Low Y NO High, y la razon no es cosmetica: la confirmacion
    # que ve una persona ya la hace la vista previa de mas abajo, con el horario
    # nuevo pintado delante. Un segundo aviso nativo encima seria ruido, y el
    # ruido es lo que ensena a decir "si" sin leer. Lo que ShouldProcess aporta
    # aqui es que -WhatIf recorra el flujo entero sin escribir.
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Low')]
    [OutputType([psobject])]
    param(
        [Parameter(Mandatory)][psobject[]] $Ventanas,
        [ValidateRange(0, 720)][int] $HorasParaAvisar = 0,
        [AllowEmptyString()][string] $RutaConfiguracion = ''
    )

    $p = $script:Paleta
    $parametros = @{ Ventanas = $Ventanas }
    if ($HorasParaAvisar -gt 0) { $parametros['HorasParaAvisar'] = $HorasParaAvisar }
    if ($RutaConfiguracion) { $parametros['Ruta'] = $RutaConfiguracion }

    $ensayo = $null
    try {
        $ensayo = Set-HorarioDeRespaldo @parametros -SoloCalcular -Confirm:$false
    }
    catch {
        Write-Veredicto -Nivel 'FALLO' -Frase ('Ese horario no se puede aplicar. {0}' -f $_.Exception.Message) `
            -Accion 'No se escribio nada y el horario sigue como estaba.'
        return $null
    }

    Write-Linea ''
    Write-Linea ('   {0}QUEDARIA ASI{1}' -f ($p.Fuerte + $p.Titulo), $p.Fin)
    Show-HorarioActual -Cadencia $ensayo.Cadencia
    Write-Linea ''

    $respuesta = Read-Host '   Aplicar este horario? (s/N)'
    if (('' + $respuesta) -notmatch '^[sS]') {
        Write-Veredicto -Nivel 'SIN DATOS' -Frase 'Cancelado. El horario sigue exactamente como estaba.'
        return $null
    }

    if (-not $PSCmdlet.ShouldProcess('el horario de respaldo', ('Aplicar: {0}' -f $ensayo.Cadencia.Resumen))) {
        return $null
    }

    $hecho = $null
    try {
        $hecho = Set-HorarioDeRespaldo @parametros -Confirm:$false
    }
    catch {
        Write-Veredicto -Nivel 'FALLO' -Frase ('No se pudo guardar el horario. {0}' -f $_.Exception.Message) `
            -Accion 'El archivo anterior se restauro solo. Comprueba 3-Config/respaldo.jsonc.'
        return $null
    }

    # LA RUTA VIAJA, y no viajaba. Registrar-Tarea lee la cadencia POR SU CUENTA
    # para sacar un disparador por ventana: sin pasarle la misma ruta, leeria la
    # configuracion por omision y registraria las ventanas de OTRO archivo --
    # justo el que se acaba de no cambiar. El tablero diria un horario y el
    # Programador dispararia otro.
    # `6>$null` Y NO -InformationAction: Registrar-Tarea fija Continue en su
    # propia llamada, asi que la preferencia del llamador no la puede callar. Su
    # linea de confirmacion es correcta cuando se ejecuta suelto y aqui sobra --
    # rompe la forma de la pantalla y repite lo que el veredicto de abajo ya dice
    # con su cifra. Solo se silencia ESTA llamada; el resto del tablero escribe
    # por el mismo flujo y no se toca.
    $registro = @{ Pieza = 'Motor'; Accion = 'Registrar' }
    if ($RutaConfiguracion) { $registro['RutaConfiguracion'] = $RutaConfiguracion }
    & "$PSScriptRoot\Registrar-Tarea.ps1" @registro -Confirm:$false 6> $null | Out-Null
    $tarea = Get-ScheduledTask -TaskName $script:Ctx.NombreTarea -ErrorAction SilentlyContinue
    $disparadores = 0
    if ($tarea) { $disparadores = @($tarea.Triggers).Count }

    $c = $hecho.Cadencia
    if ($disparadores -ne $c.CorridasPorDia) {
        Write-Veredicto -Nivel 'ATENCION' -Frase (
            'El horario se guardo ({0}), pero la tarea quedo con {1} disparadores y deberian ser {2}.' -f `
                $c.Resumen, $disparadores, $c.CorridasPorDia) `
            -Accion 'Vuelve a entrar a ajustes y pulsa [6] para re-registrar la tarea.'
        return $hecho
    }

    Write-Veredicto -Nivel 'OK' -Frase (
        'Horario aplicado: {0} corridas al dia, {1}. Peor hueco {2} h y aviso a las {3} h. La tarea quedo con {4} disparadores, uno por ventana.' -f `
            $c.CorridasPorDia, $c.Resumen, $c.HuecoNominalMaximoHoras, $c.HorasParaAvisar, $disparadores) `
        -Accion ('En Healthchecks pon period {0} h y grace {1} h, o el testigo externo seguira juzgando con el horario viejo.' -f `
            $c.HuecoNominalMaximoHoras, [math]::Round($c.HorasParaAvisar - $c.HuecoNominalMaximoHoras, 2))
    return $hecho
}

function Read-VentanaElegida {
    <#
        .SYNOPSIS
            Pregunta cual de las ventanas, y devuelve su indice base cero o -1.
        .PARAMETER Cadencia
            La cadencia vigente.
        .PARAMETER Para
            Que se va a hacer con ella, para poder decirlo en la pregunta.
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)][psobject] $Cadencia,
        [Parameter(Mandatory)][string] $Para
    )

    $total = @($Cadencia.Ventanas).Count
    $cual = Read-Host ('   Cual ventana quieres {0}? (1-{1}, o Enter para dejarlo)' -f $Para, $total)
    if ([string]::IsNullOrWhiteSpace($cual)) { return -1 }
    [int] $n = 0
    if (-not [int]::TryParse(('' + $cual).Trim(), [ref]$n) -or $n -lt 1 -or $n -gt $total) {
        Write-Veredicto -Nivel 'SIN DATOS' -Frase ('"{0}" no es una de las {1} ventanas. No se cambia nada.' -f $cual, $total)
        return -1
    }
    return ($n - 1)
}

function ConvertTo-ListaDeVentana {
    <#
        .SYNOPSIS
            Pasa la cadencia vigente a la forma sencilla que espera
            Set-HorarioDeRespaldo, para poder modificarla y devolverla.
        .PARAMETER Cadencia
            La cadencia vigente.
    #>
    [CmdletBinding()]
    [OutputType([psobject[]])]
    param(
        [Parameter(Mandatory)][psobject] $Cadencia
    )
    return , @($Cadencia.Ventanas | ForEach-Object {
            [pscustomobject]@{ inicio = $_.Inicio; duracionHoras = [math]::Round($_.LargoMinutos / 60, 2) }
        })
}

function Show-Reparto {
    <#
        .SYNOPSIS
            La pantalla de ajustes: el horario se cambia AQUI, y las cuatro
            protecciones siguen pidiendo abrir el archivo.
        .DESCRIPTION
            Se llama Reparto y no Ajustes porque el analizador rechaza sustantivos
            en plural (charter 6.1: advertencia = error), y porque "reparto" es el
            nombre que usa el contrato para el corte de la seccion 10.1.

            EL HORARIO VUELVE AL MENU, POR DECISION DEL RESPONSABLE (2026-09-03):
            "me gustaria que las corridas pudieran ser movibles en el tablero y no
            en el archivo, con opciones sencillas". Eso resuelve la enmienda que
            estaba pendiente de su visto bueno desde el 02/09, y la resuelve al
            reves de como la habia dejado el agente.

            Y EL CORTE DE 10.1 NO SE ROMPE, PORQUE EL CORTE NUNCA FUE "TODO O
            NADA". Lo que 10.1 protege es lo que decide CUANTO se puede destruir
            antes de que el sistema se plante -- centinelas,
            clases y exclusiones --, y eso sigue exigiendo abrir el archivo a
            mano. Un horario decide CUANDO se copia: moverlo mal hace que se copie
            con menos frecuencia, y de eso avisan el icono y el testigo. Aflojar
            una clase o un centinela, en cambio, no lo nota nadie.

            LO QUE SI HACIA FALTA ERA QUE NO SE PUDIERA MOVER A OJO, y de eso se
            encargan las tres guardas de Set-HorarioDeRespaldo mas la vista previa
            de esta pantalla. Ninguna cifra derivada se teclea: el hueco se
            calcula y el umbral se compara contra el.
        .PARAMETER Configuracion
            El objeto de configuracion completo.
        .PARAMETER RutaConfiguracion
            El .jsonc, si no es el de por omision.
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion,
        [AllowEmptyString()][string] $RutaConfiguracion = ''
    )

    $p = $script:Paleta
    $vigente = $Configuracion
    $seguirAqui = $true

    while ($seguirAqui) {
        Clear-PantallaInteractiva
        Write-CabeceraDeVista -Titulo '[5] > [1] AJUSTES DEL HORARIO'
        $cadencia = $null
        try { $cadencia = Get-CadenciaDeCorrida -Configuracion $vigente }
        catch {
            Write-Veredicto -Nivel 'FALLO' -Frase ('No se puede leer el horario: {0}' -f $_.Exception.Message) `
                -Accion 'Hay que arreglar 3-Config/respaldo.jsonc a mano antes de poder ajustarlo desde aqui.'
            [void](Wait-CierreDeVista)
            return $vigente
        }

        Write-Anuncio -Que 'Ajustes del horario' `
            -Detalle 'Cambia CUANDO corre el respaldo. Escribe en 3-Config/respaldo.jsonc y vuelve a registrar la tarea.'
        Show-HorarioActual -Cadencia $cadencia

        $siguiente = Get-ProximaVentanaDeCorrida -Cadencia $cadencia -NombreTarea $script:Ctx.NombreTarea
        $proxima = $siguiente.Descripcion
        if (-not $siguiente.Existe) { $proxima = 'LA TAREA NO EXISTE: no corre solo' }
        elseif (-not $siguiente.Habilitada) { $proxima = 'TAREA DESHABILITADA' }
        Write-Linea ''
        Write-Linea ('     {0}Proxima corrida: {1}{2}' -f $p.Valor, $proxima, $p.Fin)
        Write-Linea '     El minuto lo sortea Windows dentro de la ventana; no se sabe hasta que dispara.'

        # LAS PROTECCIONES QUE QUEDAN SE ENSENAN Y NO SE TOCAN. Ver la cabecera.
        Write-Linea ''
        Write-Linea ('   {0}SOLO EDITANDO EL ARCHIVO{1}   (seccion 10.1, y sigue asi a proposito)' -f $p.Fuerte, $p.Fin)
        Write-Linea ('     Centinelas            {0,5} declarados' -f @($Configuracion.centinelas).Count)
        Write-Linea ('     Clases                {0,5} contenedores, {1} raices' -f `
            @($Configuracion.contenedores).Count, @($Configuracion.raicesDeclaradas).Count)
        Write-Linea '     Politica de borrado         clase A nunca borra, clase B espeja'
        Write-Linea '     Cada uno lleva encima, en el archivo, un comentario que dice que pasa si se cambia.'

        Write-Linea ''
        Write-Linea ('   {0}[1]{1} Mover una ventana          {0}[4]{1} Anadir una corrida' -f ($p.Fuerte + $p.Valor), $p.Fin)
        Write-Linea ('   {0}[2]{1} Cambiar su duracion        {0}[5]{1} Quitar una corrida' -f ($p.Fuerte + $p.Valor), $p.Fin)
        Write-Linea ('   {0}[3]{1} Cambiar umbral de aviso    {0}[6]{1} Re-registrar la tarea' -f ($p.Fuerte + $p.Valor), $p.Fin)
        Write-Linea ('   {0}[0]{1} Volver a la vista anterior' -f ($p.Fuerte + $p.Valor), $p.Fin)
        Write-Linea ''

        $eleccion = ('' + (Read-Host '   ajuste')).Trim().ToUpperInvariant()
        $resultado = $null

        switch ($eleccion) {
            '1' {
                $i = Read-VentanaElegida -Cadencia $cadencia -Para 'mover'
                if ($i -lt 0) { break }
                $hora = Read-Host '   Nueva hora de inicio, en formato HH:mm (por ejemplo 05:30)'
                if (('' + $hora).Trim() -notmatch '^([01][0-9]|2[0-3]):([0-5][0-9])$') {
                    Write-Veredicto -Nivel 'SIN DATOS' -Frase ('"{0}" no es una hora valida. Se espera HH:mm, de 00:00 a 23:59.' -f $hora)
                    break
                }
                $lista = ConvertTo-ListaDeVentana -Cadencia $cadencia
                $lista[$i].inicio = ('' + $hora).Trim()
                $resultado = Set-HorarioConVistaPrevia -Ventanas $lista -RutaConfiguracion $RutaConfiguracion
            }
            '2' {
                $i = Read-VentanaElegida -Cadencia $cadencia -Para 'alargar o acortar'
                if ($i -lt 0) { break }
                $horas = Read-Host '   Cuantas horas debe durar? (de 0.5 a 12)'
                [double] $h = 0
                if (-not [double]::TryParse(('' + $horas).Trim(), [ref]$h) -or $h -le 0 -or $h -gt 12) {
                    Write-Veredicto -Nivel 'SIN DATOS' -Frase ('"{0}" no sirve como duracion. Tiene que estar entre 0.5 y 12 horas.' -f $horas)
                    break
                }
                $lista = ConvertTo-ListaDeVentana -Cadencia $cadencia
                $lista[$i].duracionHoras = $h
                $resultado = Set-HorarioConVistaPrevia -Ventanas $lista -RutaConfiguracion $RutaConfiguracion
            }
            '3' {
                Write-Linea ('     Tiene que ser MAYOR que el hueco maximo, que hoy son {0} h.' -f $cadencia.HuecoNominalMaximoHoras)
                $u = Read-Host '   A cuantas horas sin corrida buena debe avisar?'
                [int] $n = 0
                if (-not [int]::TryParse(('' + $u).Trim(), [ref]$n) -or $n -lt 1 -or $n -gt 720) {
                    Write-Veredicto -Nivel 'SIN DATOS' -Frase ('"{0}" no sirve como umbral.' -f $u)
                    break
                }
                $lista = ConvertTo-ListaDeVentana -Cadencia $cadencia
                $resultado = Set-HorarioConVistaPrevia -Ventanas $lista -HorasParaAvisar $n -RutaConfiguracion $RutaConfiguracion
            }
            '4' {
                $hora = Read-Host '   A que hora empieza la corrida nueva? HH:mm'
                if (('' + $hora).Trim() -notmatch '^([01][0-9]|2[0-3]):([0-5][0-9])$') {
                    Write-Veredicto -Nivel 'SIN DATOS' -Frase ('"{0}" no es una hora valida. Se espera HH:mm.' -f $hora)
                    break
                }
                $horas = Read-Host '   Cuantas horas dura? (Enter para 3)'
                [double] $h = 3
                if (-not [string]::IsNullOrWhiteSpace($horas)) {
                    if (-not [double]::TryParse(('' + $horas).Trim(), [ref]$h) -or $h -le 0 -or $h -gt 12) {
                        Write-Veredicto -Nivel 'SIN DATOS' -Frase ('"{0}" no sirve como duracion.' -f $horas)
                        break
                    }
                }
                $lista = @(ConvertTo-ListaDeVentana -Cadencia $cadencia)
                $lista += [pscustomobject]@{ inicio = ('' + $hora).Trim(); duracionHoras = $h }
                $resultado = Set-HorarioConVistaPrevia -Ventanas $lista -RutaConfiguracion $RutaConfiguracion
            }
            '5' {
                if (@($cadencia.Ventanas).Count -le 1) {
                    Write-Veredicto -Nivel 'ATENCION' -Frase 'Queda una sola corrida al dia: quitarla dejaria el respaldo sin horario.' `
                        -Accion 'Si de verdad quieres que no corra solo, deshabilita la tarea en vez de vaciar el horario.'
                    break
                }
                $i = Read-VentanaElegida -Cadencia $cadencia -Para 'quitar'
                if ($i -lt 0) { break }
                # Se quita POR POSICION y no por comparacion de objetos: dos
                # ventanas pueden tener la misma hora escrita de dos formas, y
                # -ne sobre psobject compara referencias.
                $todas = @(ConvertTo-ListaDeVentana -Cadencia $cadencia)
                $lista = @($todas | Select-Object -Index (0..($todas.Count - 1) | Where-Object { $_ -ne $i }))
                $resultado = Set-HorarioConVistaPrevia -Ventanas $lista -RutaConfiguracion $RutaConfiguracion
            }
            '6' {
                Write-Anuncio -Que 'Re-registrar las tareas programadas' `
                    -Detalle 'Vuelve a sortear las horas del dia y asegura la tarea del disco frio si esta habilitada.'
                $reg = @{ Pieza = 'Motor'; Accion = 'Registrar' }
                if ($RutaConfiguracion) { $reg['RutaConfiguracion'] = $RutaConfiguracion }
                & "$PSScriptRoot\Registrar-Tarea.ps1" @reg -Confirm:$false 6> $null | Out-Null
                try {
                    $autoReg = Get-AutomatismoDeDiscoFrio -Configuracion $vigente
                    if ($autoReg.Habilitado) {
                        $regDisco = @{ Pieza = 'DiscoFrio'; Accion = 'Registrar' }
                        if ($RutaConfiguracion) { $regDisco['RutaConfiguracion'] = $RutaConfiguracion }
                        & "$PSScriptRoot\Registrar-Tarea.ps1" @regDisco -Confirm:$false 6> $null | Out-Null
                    }
                }
                catch { Write-Verbose "No se pudo re-registrar DiscoFrio: $($_.Exception.Message)" }
                $t = Get-ScheduledTask -TaskName $script:Ctx.NombreTarea -ErrorAction SilentlyContinue
                $cuantos = 0
                if ($t) { $cuantos = @($t.Triggers).Count }
                if ($cuantos -eq $cadencia.CorridasPorDia) {
                    Write-Veredicto -Nivel 'OK' -Frase ('Tarea re-registrada con {0} disparadores, uno por ventana.' -f $cuantos)
                }
                else {
                    Write-Veredicto -Nivel 'FALLO' -Frase ('La tarea quedo con {0} disparadores y deberian ser {1}.' -f $cuantos, $cadencia.CorridasPorDia) `
                        -Accion 'Mira el Programador de tareas de Windows: algo impidio registrarla entera.'
                }
            }
            '0' { $seguirAqui = $false }
            ''  { $seguirAqui = $false }
            default { Write-Veredicto -Nivel 'SIN DATOS' -Frase ('"{0}" no es una de las opciones de esta pantalla.' -f $eleccion) }
        }

        # SI SE ESCRIBIO, SE RELEE. El objeto que trajo el tablero se quedo con el
        # horario viejo, y seguir pintandolo diria una cosa mientras el archivo
        # dice otra -- que es justo lo que esta pantalla existe para evitar.
        if ($resultado -and $resultado.Escrito) {
            $recarga = @{}
            if ($RutaConfiguracion) { $recarga['Ruta'] = $RutaConfiguracion }
            try { $vigente = Get-ConfiguracionRespaldo @recarga }
            catch { Write-Verbose "No se pudo releer la configuracion: $($_.Exception.Message)" }
        }

        if ($seguirAqui) {
            [void](Wait-CierreDeVista -EtiquetaVolver 'continuar en ajustes')
        }
    }

    return $vigente
}

function Show-Laboratorio {
    <#
        .SYNOPSIS
            [L]: el laboratorio de D: VM por VM, y que hacer con lo que no esta al dia.
        .DESCRIPTION
            Las filas ya vienen decididas (Get-FilasDelLaboratorio, comun.ps1):
            aqui solo se pinta. Seccion 5.2, ADR-0104.
        .PARAMETER Vista
            Lo que devuelve laboratorio.ps1 -Accion Ver.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][AllowNull()][psobject] $Vista
    )

    $p = $script:Paleta
    if (-not $Vista) {
        Write-Veredicto -Nivel 'SIN DATOS' -Frase 'La configuracion no declara el laboratorio.' `
            -Accion 'Anade el bloque laboratorio a 3-Config/respaldo.jsonc.'
        return
    }
    $filas = @($Vista.Filas)
    if ($filas.Count -eq 0) {
        Write-Veredicto -Nivel 'SIN DATOS' -Frase 'No hay nada en el laboratorio de D:.' -Accion 'Comprueba que D: esta montado.'
        return
    }

    Write-Linea ('   {0}{1} {2} {3} {4} {5} {6} {7}{8}' -f $p.Tenue, 'VM'.PadRight(22), 'EN D:'.PadLeft(9), 'EN EL NODO'.PadLeft(11),
        'GUARDADA'.PadRight(12), 'DESDE ENTONCES'.PadRight(20), 'ULT. ENVIO'.PadLeft(10), 'LECTURA PI', $p.Fin)
    foreach ($f in $filas) {
        $color = switch ('' + $f.Tono) { 'Verde' { $p.Verde } 'Rojo' { $p.Rojo } default { $p.Ambar } }
        Write-Linea ('   {0} {1} {2} {3} {4} {5} {6}' -f
            (Format-Celda -Texto $f.Vm -Ancho 22 -Paleta $p -Color $p.Valor),
            (Format-Celda -Texto $f.EnD -Ancho 9 -Paleta $p -Derecha),
            (Format-Celda -Texto $f.EnNodo -Ancho 11 -Paleta $p -Derecha),
            (Format-Celda -Texto $f.Guardada -Ancho 12 -Paleta $p),
            (Format-Celda -Texto $f.Desde -Ancho 20 -Paleta $p -Color $color),
            (Format-Celda -Texto $f.Enviado -Ancho 10 -Paleta $p -Derecha),
            (Format-Celda -Texto $f.Lectura -Ancho 12 -Paleta $p))
    }
    foreach ($f in @($filas | Where-Object { $_.Detalle })) {
        Write-Linea ('   {0}{1}: {2}{3}' -f $p.Tenue, $f.Vm, $f.Detalle, $p.Fin)
    }
    if (-not $Vista.NodoLeido) { Write-Warning 'El nodo no respondio: la columna EN EL NODO sale con ?.' }
    if ($Vista.LecturaEnCurso) {
        Write-Linea ('   Hay una lectura en la Pi lanzada {0}: [2] la ensena en vivo.' -f $Vista.LecturaEnCurso)
    }

    $noAlDia = @($filas | Where-Object { $_.Desde -notlike 'al dia*' })
    $abiertas = @($Vista.Abiertas)
    if ($noAlDia.Count -eq 0) {
        Write-Veredicto -Nivel 'OK' -Frase ('Las {0} carpetas del laboratorio estan al dia en el nodo.' -f $filas.Count)
        return
    }
    $accion = 'Apaga las VMs y pulsa [1] (Guardar en el NAS): solo viaja lo que cambio.'
    if ($Vista.Manifiestos -eq 0) {
        $accion = 'Antes del primer guardado la Pi tiene que leer el NAS y anotar que tiene (horas; puedes usar las VMs): [1] lo ofrece.'
    }
    elseif (@($noAlDia | Where-Object { $_.Desde -like 'pendiente*' }).Count -gt 0) {
        $accion = 'Las pendientes hay que leerlas antes en la Pi: el NAS ya no es lo que se anoto. [1] lo ofrece.'
    }
    if ($abiertas.Count -gt 0) { $accion += (' Ahora mismo hay abiertas: {0}.' -f ($abiertas -join ', ')) }
    Write-Veredicto -Nivel 'ATENCION' -Frase ('{0} de {1} carpetas del laboratorio no estan al dia en el nodo.' -f $noAlDia.Count, $filas.Count) -Accion $accion
}

function Show-GuardadoDelLaboratorio {
    <#
        .SYNOPSIS
            Lo que hizo el guardado del laboratorio, o su vista previa: cuanto viajo por VM y el veredicto.
        .PARAMETER Resultado
            Lo que devuelve laboratorio.ps1 -Accion Guardar o -Accion Previa.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][AllowNull()][psobject] $Resultado
    )

    $p = $script:Paleta
    if (-not $Resultado) { Write-Veredicto -Nivel 'SIN DATOS' -Frase 'El guardado no devolvio nada.'; return }
    if ($Resultado.Abortada) {
        Write-Veredicto -Nivel 'ATENCION' -Frase ('No se escribio nada. {0}' -f $Resultado.Motivo)
        return
    }

    $verbo = if ($Resultado.Simulada) { 'enviaria' } else { 'enviado' }
    foreach ($v in @($Resultado.PorVm | Where-Object { $_.Enviado -gt 0 -or $_.Estado -ne 'AlDia' })) {
        $color = switch ('' + $v.Estado) { 'AlDia' { $p.Verde } 'Falla' { $p.Rojo } default { $p.Ambar } }
        $texto = if ($v.Estado -eq 'AlDia') { '{0} {1}' -f $verbo, (Format-BytesDelLaboratorio -Bytes $v.Enviado) } else { $v.Detalle }
        Write-Linea ('   {0} {1}' -f (Format-Celda -Texto $v.Vm -Ancho 22 -Paleta $p -Color $p.Valor), (Format-Celda -Texto $texto -Ancho 70 -Paleta $p -Color $color))
    }
    $total = Format-BytesDelLaboratorio -Bytes $Resultado.Enviado
    if ($Resultado.Simulada) {
        $nivel = if ($Resultado.Estado -eq 'Protegido') { 'OK' } else { 'ATENCION' }
        Write-Veredicto -Nivel $nivel -Frase ('Vista previa: se enviarian {0} en total. No se escribio nada.' -f $total) `
            -Accion $(if ($nivel -eq 'OK') { '' } else { 'Lo que sale en ambar o rojo no se podria guardar asi: mira su linea.' })
        return
    }
    if ($Resultado.Estado -eq 'Protegido') {
        Write-Veredicto -Nivel 'OK' -Frase ('Laboratorio guardado: {0} enviados y confirmados; lo demas ya estaba.' -f $total)
    }
    else {
        Write-Veredicto -Nivel 'FALLO' -Frase ('Guardado incompleto ({0} enviados). Lo que esta en rojo o ambar no quedo en destino.' -f $total) `
            -Accion 'Si hay VMs pendientes de leer en la Pi, [3] -> [1] lo ofrece antes de volver a guardar. El detalle, en el registro de hoy.'
    }
}

function Show-LecturaDelLaboratorio {
    <#
        .SYNOPSIS
            Lo que hizo la lectura en la Pi: la lanzo, sigue, o la recogio.
        .PARAMETER Resultado
            Lo que devuelve laboratorio.ps1 -Accion Leer.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][AllowNull()][psobject] $Resultado
    )

    if (-not $Resultado) { Write-Veredicto -Nivel 'SIN DATOS' -Frase 'La lectura no devolvio nada.'; return }
    switch ('' + $Resultado.Estado) {
        'Lanzada'  { Write-Veredicto -Nivel 'OK' -Frase $Resultado.Detalle }
        'EnCurso'  { Write-Veredicto -Nivel 'ATENCION' -Frase ('Todavia en curso: {0}.' -f $Resultado.Detalle) -Accion 'Se sigue en vivo en [3] -> [2] y se recoge sola al terminar. Mientras, el guardado al NAS espera.' }
        'Recogida' {
            $malos = @($Resultado.Archivos | Where-Object { -not $_.Correcto }).Count
            if ($malos -eq 0) { Write-Veredicto -Nivel 'OK' -Frase ('Lectura recogida: {0}. El guardado diferencial ya sabe que tiene el nodo.' -f $Resultado.Detalle) }
            else { Write-Veredicto -Nivel 'ATENCION' -Frase ('Lectura recogida con errores: {0}.' -f $Resultado.Detalle) -Accion 'El detalle esta en el registro de hoy. Esas VMs siguen pendientes: [3] -> [2] vuelve a lanzar la lectura.' }
        }
        default    { Write-Veredicto -Nivel 'SIN DATOS' -Frase ('' + $Resultado.Detalle) }
    }
}

function Show-Huerfano {
    <#
        .SYNOPSIS
            [H]: lista las carpetas sin numerar dentro de los contenedores.
        .DESCRIPTION
            Permite inspeccionar en vivo que carpetas quedan fuera del respaldo
            sin abrir los registros en LOCALAPPDATA. Separa carpetas nuevas de
            las ya listadas en huerfanosConocidos.
        .PARAMETER Configuracion
            El objeto de configuracion completo.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion
    )

    $todos = @(Get-HuerfanosDeRespaldo -Configuracion $Configuracion)
    $nuevos = @($todos | Where-Object { -not (($_.PSObject.Properties.Name -contains 'Conocido') -and $_.Conocido) })
    $conocidos = @($todos | Where-Object { ($_.PSObject.Properties.Name -contains 'Conocido') -and $_.Conocido })

    if ($todos.Count -eq 0) {
        Write-Veredicto -Nivel 'OK' -Frase '0 carpetas sin clasificar dentro de los contenedores declarados.'
        return
    }

    $tabla = @(foreach ($h in $todos) {
        [pscustomobject]@{
            Carpeta = (Format-EtiquetaDeRaiz -Raiz $h.Ruta)
            Estado  = $(if (($h.PSObject.Properties.Name -contains 'Conocido') -and $h.Conocido) { 'conocida' } else { 'sin clasificar' })
        }
    })
    Write-Linea ''
    Show-Texto -Objeto $tabla
    Write-Linea ''

    if ($nuevos.Count -eq 0) {
        Write-Veredicto -Nivel 'OK' -Frase ('0 carpetas nuevas sin clasificar ({0} conocidas de programas en respaldo.jsonc).' -f $conocidos.Count)
    }
    else {
        Write-Veredicto -Nivel 'ATENCION' -Frase ('{0} carpeta(s) sin numerar no se copian ({1} conocida(s)).' -f $nuevos.Count, $conocidos.Count) `
            -Accion 'Para respaldar una carpeta, renombrala con prefijo NN_ (por ejemplo 04_PROYECTO). Si es de un programa y no quieres verla en PENDIENTE, anade su nombre a huerfanosConocidos en 3-Config/respaldo.jsonc.'
    }
}

# ---------------------------------------------------------------------------
#  NAVEGACION DE PANTALLAS DISCRETAS (TUI LIMPIA)
# ---------------------------------------------------------------------------
# Estado de navegacion centralizado en $script:Ctx (New-ContextoDeTablero).

function Test-ConsolaInteractiva {
    <#
        .SYNOPSIS
            True solo cuando hay consola interactiva real (sin redireccion).
        .DESCRIPTION
            Impide llamadas a Clear-Host o pausas bloqueantes cuando el guion
            corre dentro de pruebas automatizadas o con salida redirigida.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param()

    try {
        return (-not [Console]::IsOutputRedirected -and -not [Console]::IsInputRedirected)
    }
    catch {
        return $false
    }
}

function Clear-PantallaInteractiva {
    <#
        .SYNOPSIS
            Limpia la pantalla solo en sesion interactiva real.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param()

    if (-not (Test-ConsolaInteractiva)) { return }
    try { Clear-Host }
    catch { Write-Verbose "Clear-Host omitido: $($_.Exception.Message)" }
}

function Get-MetaDeOpcion {
    <#
        .SYNOPSIS
            Metadatos de navegacion de cada opcion del menu (titulo y vista propia).
        .DESCRIPTION
            Solo las seis del menu. Las operaciones sueltas que se podian pedir
            con -Opcion (NODOCOPIAR, LABGUARDAR, H, L, T...) se retiraron el
            2026-11-29: cada opcion es ahora un objetivo con sus pasos dentro
            (vivo.ps1), y las seis gobiernan su propia pantalla.
        .PARAMETER Opcion
            Digito [1]-[6]. Devuelve $null si no existe.
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string] $Opcion
    )

    $tabla = @{
        '1' = '[1] RESPALDO AL NODO SMB'
        '2' = '[2] COPIA FRIA FUERA DE LINEA'
        '3' = '[3] MAQUINAS VIRTUALES'
        '4' = '[4] RECUPERACION ANTE DESASTRES'
        '5' = '[5] PROGRAMACION Y SERVICIO'
        '6' = '[6] DIAGNOSTICO E INVENTARIO'
    }
    $clave = ('' + $Opcion).Trim().ToUpperInvariant()
    if (-not $tabla.ContainsKey($clave)) { return $null }
    return [pscustomobject]@{
        Opcion      = $clave
        Titulo      = $tabla[$clave]
        Refrescable = $false
        PropiaVista = $true
    }
}

function Write-CabeceraDeVista {
    <#
        .SYNOPSIS
            Pinta la cabecera con ruta de navegacion (breadcrumb) adaptada al ancho.
        .PARAMETER Titulo
            Titulo de la subvista activa.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string] $Titulo
    )

    $geo = Get-GeometriaDeConsola
    $script:AnchoTablero = $geo.Ancho
    $p = $script:Paleta
    $u = $script:Capacidades.Unicode
    Write-Linea ' '
    Write-Linea ('  {0}CONSOLA{1}  {2}>{1}  {3}{4}{1}' -f $p.Tenue, $p.Fin, $p.Marco, ($p.Fuerte + $p.Titulo), $Titulo)
    Write-Linea (Get-Regla -Paleta $p -Unicode $u -Ancho $geo.Ancho)
    Write-Linea ' '
}

function Test-ConfirmacionPositiva {
    <#
        .SYNOPSIS
            True solo si el usuario confirmo explicitamente con S o SI. Funcion pura.
        .PARAMETER Respuesta
            Texto introducido en el aviso de confirmacion.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [AllowEmptyString()][AllowNull()][string] $Respuesta = ''
    )

    $limpia = ('' + $Respuesta).Trim().ToUpperInvariant()
    return ($limpia -eq 'S' -or $limpia -eq 'SI')
}

function Confirm-AccionDeTablero {
    <#
        .SYNOPSIS
            Confirmacion de 1 paso con retorno seguro por omision (Enter = volver).
        .PARAMETER Resumen
            Que va a ocurrir si se confirma.
        .PARAMETER EtiquetaSi
            Pregunta corta delante de [S] si / [Enter] volver.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string] $Resumen,
        [ValidateNotNullOrEmpty()][string] $EtiquetaSi = 'Ejecutar ahora'
    )

    if (-not (Test-ConsolaInteractiva)) { return $true }
    $p = $script:Paleta
    Write-Linea ' '
    foreach ($l in @(Split-TextoPorLinea -Texto $Resumen -Ancho ($script:AnchoTablero - 2))) {
        Write-Linea ('   {0}{1}{2}' -f $p.Valor, $l, $p.Fin)
    }
    Write-Linea ' '
    Write-Linea ('   {0}{1}?{2}   {3}[S]{2} si    {4}/{2}    {3}[Enter]{2} volver sin tocar nada' -f
        $p.Ambar, $EtiquetaSi, $p.Fin, ($p.Fuerte + $p.Valor), $p.Tenue)
    Write-Linea ' '
    $resp = Read-Host '   confirmar'
    if (Test-ConfirmacionPositiva -Respuesta ('' + $resp)) {
        Write-Linea ' '
        return $true
    }
    $script:Ctx.CanceladaEnVista = $true
    return $false
}

function Wait-CierreDeVista {
    <#
        .SYNOPSIS
            Pausa obligatoria al cierre de una vista con opcion uniforme de volver o refrescar.
        .PARAMETER Refrescable
            Ofrece [1] actualizar junto a [0 / Enter] volver.
        .PARAMETER EtiquetaRefrescar
            Texto junto a [1].
        .PARAMETER EtiquetaVolver
            Texto junto a [0 / Enter].
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [switch] $Refrescable,
        [ValidateNotNullOrEmpty()][string] $EtiquetaRefrescar = 'actualizar',
        [ValidateNotNullOrEmpty()][string] $EtiquetaVolver = 'volver al tablero'
    )

    if (-not (Test-ConsolaInteractiva)) { return 'Volver' }
    $p = $script:Paleta
    $u = $script:Capacidades.Unicode
    Write-Linea ' '
    Write-Linea (Get-Regla -Paleta $p -Unicode $u)
    if ($Refrescable) {
        Write-Linea ('   {0}[1]{1} {2}      {0}[0 / Enter]{1} {3}' -f ($p.Fuerte + $p.Valor), $p.Fin, $EtiquetaRefrescar, $EtiquetaVolver)
    }
    else {
        Write-Linea ('   {0}[0 / Enter]{1} {2}' -f ($p.Fuerte + $p.Valor), $p.Fin, $EtiquetaVolver)
    }
    Write-Linea ' '
    $r = ('' + (Read-Host '   accion')).Trim().ToUpperInvariant()
    if ($Refrescable -and ($r -eq '1' -or $r -eq 'R')) { return 'Refrescar' }
    return 'Volver'
}

function Format-EstimacionDeDuracion {
    <#
        .SYNOPSIS
            Formatea una estimacion de minutos como "45 min" o "2.4 h".
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([int] $Minutos)

    if ($Minutos -le 0) { return '<1 min' }
    if ($Minutos -lt 90) { return '{0} min' -f $Minutos }
    return '{0:N1} h' -f ($Minutos / 60.0)
}

function Write-TarjetaDeLecturaPi {
    <#
        .SYNOPSIS
            Pinta el bloque de estado en vivo de una lectura [T] en la Pi.
        .PARAMETER EstadoLectura
            Lo que devuelve laboratorio.ps1 -Accion EstadoLectura.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][psobject] $EstadoLectura
    )

    $p = $script:Paleta
    $lec = $EstadoLectura.Lectura
    $av = $EstadoLectura.Avance
    $inicioTxt = if ($lec -and $lec.Inicio) { $lec.Inicio.Replace('T', ' ') } else { '?' }
    $minTxt = if ($lec) { Format-EstimacionDeDuracion -Minutos $lec.Minutos } else { '?' }
    $alcanceTxt = if ($lec -and $lec.Alcance) { $lec.Alcance } else { 'completo' }

    Write-Linea ('   {0}Lanzada    {1}  {2}  (hace {3}, alcance: {4})' -f $p.Etiqueta, $p.Fin, $inicioTxt, $minTxt, $alcanceTxt)

    if (-not $EstadoLectura.SshOk) {
        Write-Linea ('   {0}Estado Pi  {1}  {2}sin conexion ssh{1}' -f $p.Etiqueta, $p.Fin, $p.Ambar)
        Write-Linea ' '
        Write-Veredicto -Nivel 'ATENCION' -Frase $EstadoLectura.Detalle `
            -Accion 'Comprueba que la Pi responde por ssh; se vuelve a mirar sola cada 10 s.'
        return
    }

    $colorPi = if ($EstadoLectura.ProcesoVivo) { $p.Verde } else { $p.Rojo }
    $textoPi = if ($EstadoLectura.ProcesoVivo) { 'corriendo en la Pi (puedes usar tus VMs)' } else { 'NO SE VE CORRIENDO EN LA PI (sin FIN)' }
    Write-Linea ('   {0}Estado Pi  {1}  {2}{3}{1}' -f $p.Etiqueta, $p.Fin, $colorPi, $textoPi)

    if ($av -and $av.Total -gt 0) {
        Write-Linea ('   {0}Progreso   {1}  archivo {2} de {3}  ({4} terminados)' -f
            $p.Etiqueta, $p.Fin, $av.EnProceso, $av.Total, $av.Completados)
    }
    if ($av -and $av.ArchivoActual) {
        Write-Linea ('   {0}Leyendo    {1}  {2}' -f $p.Etiqueta, $p.Fin, $av.ArchivoActual)
        if ($av.TieneIntraArchivo) {
            Write-Linea ('   {0}Avance     {1}  {2}{3}%  ({4} / {5}, {6} MB/s){1}' -f
                $p.Etiqueta, $p.Fin, $p.Verde, $av.PorcentajeArchivo,
                (Format-BytesDelLaboratorio -Bytes $av.BytesLeidos),
                (Format-BytesDelLaboratorio -Bytes $av.TamanoArchivo),
                $av.MbPorSegundo)
        }
        else {
            Write-Linea ('   {0}Avance     {1}  {2}leyendo disco en la Pi (detalle % intra-archivo disponible en proximas lecturas){1}' -f
                $p.Etiqueta, $p.Fin, $p.Tenue)
        }
    }

    if (-not $EstadoLectura.ProcesoVivo) {
        Write-Linea ' '
        Write-Veredicto -Nivel 'FALLO' -Frase $EstadoLectura.Detalle `
            -Accion 'Si la Pi se reinicio o se corto, pulsa [C] para cancelar y limpiar esta lectura, y vuelve a lanzarla.'
    }
}

function Format-LineaVivaDeConsola {
    <#
        .SYNOPSIS
            Construye la linea inferior viva sin exceder el ancho visible (cero envoltura).
        .DESCRIPTION
            Permite actualizar el progreso activo in-place con retorno de carro
            (\r) sin redibujar toda la consola ni provocar parpadeo. Garantiza
            una longitud estrictamente menor al ancho de terminal. Funcion pura.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [ValidateRange(30, 500)][int] $Ancho = 96,
        [AllowNull()][psobject] $Progreso = $null,
        [string] $Etiqueta = '[1-6] abrir  [Enter] refrescar  [0] salir >',
        [bool] $Unicode = $false
    )

    $maxVis = [Math]::Max(20, $Ancho - 3)
    if ($Progreso -and ($Progreso.PSObject.Properties.Name -contains 'Activo') -and $Progreso.Activo) {
        $anchoBarra = if ($Ancho -ge 104) { 12 } else { 8 }
        $barra = Format-BarraDeProgreso -Porcentaje $Progreso.Porcentaje -Ancho $anchoBarra -Unicode $Unicode
        $partes = New-Object System.Collections.Generic.List[string]
        [void]$partes.Add(('{0}%' -f [int]$Progreso.Porcentaje))
        if (($Progreso.PSObject.Properties.Name -contains 'TasaMBs') -and [double]$Progreso.TasaMBs -gt 0.05) {
            [void]$partes.Add(('{0:N1} MB/s' -f [double]$Progreso.TasaMBs))
        }
        if (($Progreso.PSObject.Properties.Name -contains 'EtaSegundos') -and [int]$Progreso.EtaSegundos -gt 0) {
            $etaS = [int]$Progreso.EtaSegundos
            $etaTxt = if ($etaS -lt 90) { '{0}s' -f $etaS } elseif ($etaS -lt 5400) { '{0}m' -f [int][Math]::Ceiling($etaS / 60.0) } else { '{0:N1}h' -f ($etaS / 3600.0) }
            [void]$partes.Add(('ETA ' + $etaTxt))
        }
        if (($Progreso.PSObject.Properties.Name -contains 'Objetivo') -and -not [string]::IsNullOrWhiteSpace('' + $Progreso.Objetivo)) {
            [void]$partes.Add(('' + $Progreso.Objetivo))
        }
        elseif (($Progreso.PSObject.Properties.Name -contains 'Elemento') -and -not [string]::IsNullOrWhiteSpace('' + $Progreso.Elemento)) {
            [void]$partes.Add(('' + $Progreso.Elemento))
        }
        $sufijo = ' | [1-6] [Enter] [0] >'
        $prefijo = 'EN CURSO {0} ' -f $barra
        $hueco = [Math]::Max(10, $maxVis - $prefijo.Length - $sufijo.Length)
        $resumen = Limit-Texto -Texto ($partes -join ' ') -Maximo $hueco
        return (Limit-Texto -Texto ($prefijo + $resumen + $sufijo) -Maximo $maxVis)
    }
    return (Limit-Texto -Texto $Etiqueta -Maximo $maxVis)
}

function Read-AccionEnVivo {
    <#
        .SYNOPSIS
            Espera pulsacion directa con respuesta de 50 ms, barra viva in-place sin
            parpadeo y deteccion amortiguada de cambio de ancho.
        .DESCRIPTION
            No redibuja la pantalla completa cada 2 s. Cuando existe una operacion
            activa en PROGRESO.json actualiza UNICAMENTE la linea inferior en el
            sitio (\r + borrado de linea), manteniendo la consola completamente
            estable y el teclado reactivo al instante. Al finalizar o iniciar una
            operacion dispara un unico refresco limpio del tablero.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute(
        'PSReviewUnusedParameter', 'Etiqueta',
        Justification = 'Se usa dentro del scriptblock $pintarLinea, que el analizador no sigue.')]
    [CmdletBinding()]
    [OutputType([psobject])]
    param(
        [ValidateRange(1, 600)][int] $IntervaloSegundos = 60,
        [int] $AnchoInicial = 0,
        [string] $Etiqueta = '[1-6] abrir  [Enter] refrescar  [0] salir >',
        [AllowEmptyString()][string] $CarpetaEstado = '',
        [bool] $OperacionActivaInicial = $false
    )

    if (-not (Test-ConsolaInteractiva)) {
        $txt = ('' + (Read-Host '  opcion')).Trim().ToUpperInvariant()
        if ($txt -eq '0') { return [pscustomobject]@{ Tipo = 'Salir'; Tecla = '0' } }
        if ($txt -eq '')  { return [pscustomobject]@{ Tipo = 'Refrescar'; Tecla = '' } }
        return [pscustomobject]@{ Tipo = 'Opcion'; Tecla = $txt }
    }

    $p = $script:Paleta
    $u = [bool]$script:Capacidades.Unicode
    $conVt = [bool]$script:Capacidades.Color
    $esc = [char]27
    $anchoBase = if ($AnchoInicial -gt 0) { $AnchoInicial } else { Get-AnchoDeConsola }
    $estabaActiva = [bool]$OperacionActivaInicial
    $ultimaLinea = ''

    $pintarLinea = {
        param($Prog)
        $txt = Format-LineaVivaDeConsola -Ancho $anchoBase -Progreso $Prog -Etiqueta $Etiqueta -Unicode $u
        if ($txt -eq $ultimaLinea) { return }
        $ultimaLinea = $txt
        $colorLinea = if ($Prog -and $Prog.Activo) { $p.Verde } else { $p.Tenue }
        if ($conVt) {
            [Console]::Write(("`r  {0}{1}{2}{3}[K" -f $colorLinea, $txt, $p.Fin, $esc))
        }
        else {
            $relleno = $txt.PadRight([Math]::Max(1, $anchoBase - 3))
            [Console]::Write(("`r  {0}" -f $relleno))
        }
    }

    $progIni = $null
    if ($CarpetaEstado) { $progIni = Read-ProgresoDeOperacion -Carpeta $CarpetaEstado }
    & $pintarLinea $progIni

    $cronoTotal = [System.Diagnostics.Stopwatch]::StartNew()
    $cronoProg  = [System.Diagnostics.Stopwatch]::StartNew()
    $limiteMs   = $IntervaloSegundos * 1000

    while ($cronoTotal.ElapsedMilliseconds -lt $limiteMs) {
        try {
            $wAct = Get-AnchoDeConsola
            if ($wAct -ne $anchoBase) {
                # Amortiguacion (250 ms) para no parpadear mientras se arrastra el borde.
                Start-Sleep -Milliseconds 250
                while ((Get-AnchoDeConsola) -ne $wAct) {
                    $wAct = Get-AnchoDeConsola
                    Start-Sleep -Milliseconds 150
                }
                return [pscustomobject]@{ Tipo = 'Redimension'; Tecla = '' }
            }
            if ([Console]::KeyAvailable) {
                $k = [Console]::ReadKey($true)
                if ($k.Key -eq [System.ConsoleKey]::Escape) {
                    return [pscustomobject]@{ Tipo = 'Salir'; Tecla = '0' }
                }
                if ($k.Key -eq [System.ConsoleKey]::Enter) {
                    return [pscustomobject]@{ Tipo = 'Refrescar'; Tecla = '' }
                }
                $ch = ('' + $k.KeyChar).Trim().ToUpperInvariant()
                if (-not $ch) { continue }
                if ($ch -eq '0') {
                    return [pscustomobject]@{ Tipo = 'Salir'; Tecla = '0' }
                }
                return [pscustomobject]@{ Tipo = 'Opcion'; Tecla = $ch }
            }
            if ($CarpetaEstado -and $cronoProg.ElapsedMilliseconds -ge 2000) {
                $cronoProg.Restart()
                $progAct = Read-ProgresoDeOperacion -Carpeta $CarpetaEstado
                $ahoraActiva = [bool]($progAct -and $progAct.Activo)
                if ($ahoraActiva -ne $estabaActiva) {
                    # Cambio de estado (arranco o termino una copia): un unico refresco completo.
                    return [pscustomobject]@{ Tipo = 'Refrescar'; Tecla = '' }
                }
                if ($ahoraActiva) { & $pintarLinea $progAct }
            }
        }
        catch {
            break
        }
        Start-Sleep -Milliseconds 50
    }
    return [pscustomobject]@{ Tipo = 'Refrescar'; Tecla = '' }
}

# ---------------------------------------------------------------------------
#  LAS SEIS OPCIONES  -  2026-11-29
#
#  Cada opcion es un objetivo y sus pasos van dentro (vivo.ps1 cuenta el
#  porque y las fuentes). Las que escriben corren en su propio proceso
#  (operacion.ps1) y se siguen en vivo; si algo falla, se ofrece reintentar y
#  ver que paso. Ningun submenu pasa de tres opciones, y ninguna opcion es
#  "actualizar": la pantalla se rehace sola al volver a ella.
# ---------------------------------------------------------------------------

function Get-NivelDeOperacion {
    <#
        .SYNOPSIS
            El veredicto de una operacion a partir de sus pasos. Funcion pura.
        .DESCRIPTION
            El peor paso manda: un fallo es FALLO; un aviso o una parada,
            ATENCION; todo hecho, OK. Sin pasos -la operacion no llego a
            empezar- o con pasos sin terminar, SIN DATOS: "no se sabe" no puede
            parecerse a un verde.
        .PARAMETER Pasos
            Los pasos con su Estado (pasos.json).
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param([AllowNull()][AllowEmptyCollection()][psobject[]] $Pasos = @())

    $lista = @($Pasos | Where-Object { $null -ne $_ })
    if ($lista.Count -eq 0) { return [pscustomobject]@{ Nivel = 'SIN DATOS'; Paso = $null } }
    foreach ($par in @(@('fallo', 'FALLO'), @('detenido', 'ATENCION'), @('aviso', 'ATENCION'))) {
        $c = @($lista | Where-Object { $_.Estado -eq $par[0] })
        if ($c.Count -gt 0) { return [pscustomobject]@{ Nivel = $par[1]; Paso = $c[0] } }
    }
    if (@($lista | Where-Object { $_.Estado -notin @('hecho', 'omitido') }).Count -gt 0) {
        return [pscustomobject]@{ Nivel = 'SIN DATOS'; Paso = $null }
    }
    return [pscustomobject]@{ Nivel = 'OK'; Paso = $null }
}

function Get-DuracionDeOperacion {
    <#
        .SYNOPSIS
            Cuanto tardo una operacion, del primer paso al ultimo. Funcion pura.
        .PARAMETER Pasos
            Los pasos con su Inicio y Fin.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowNull()][AllowEmptyCollection()][psobject[]] $Pasos = @())
    $ini = $null
    $fin = $null
    foreach ($p in @($Pasos | Where-Object { $null -ne $_ })) {
        [datetime] $t = [datetime]::MinValue
        if ($p.Inicio -and [datetime]::TryParse(('' + $p.Inicio), [ref]$t) -and ($null -eq $ini -or $t -lt $ini)) { $ini = $t }
        if ($p.Fin -and [datetime]::TryParse(('' + $p.Fin), [ref]$t) -and ($null -eq $fin -or $t -gt $fin)) { $fin = $t }
    }
    if ($null -eq $ini -or $null -eq $fin) { return '' }
    return (Format-Duracion -Segundos ($fin - $ini).TotalSeconds)
}

function Get-AccionDeRecuperacion {
    <#
        .SYNOPSIS
            Que hacer despues de un paso que no salio bien. Funcion pura.
        .DESCRIPTION
            TODA ALERTA TIENE QUE SER ACCIONABLE (seccion 11, ANSI/ISA-18.2).
            Se reconoce la causa por lo que el motor ya dice -sus frases son
            estables y estan probadas- y se traduce a un gesto concreto.
        .PARAMETER Flujo
            La operacion.
        .PARAMETER Resumen
            Lo que dijo el paso.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyString()][string] $Flujo = '',
        [AllowEmptyString()][string] $Resumen = ''
    )
    if ($Resumen -match 'Ya hay una corrida en marcha') { return 'Espera a que termine (el tablero la ensena) y vuelve a intentarlo.' }
    if ($Resumen -match 'CENTINELA') { return 'Un archivo centinela cambio o falta: no se copio nada, a proposito. Mira [6] -> [2] y el registro antes de reintentar.' }
    if ($Resumen -match 'NO CABE|No cabe') { return 'Libera espacio en el NAS y vuelve a intentarlo.' }
    if ($Resumen -match 'no es UNC alcanzable|no responde|no respondio') { return 'Comprueba que el NAS esta encendido y en la red, y vuelve a intentarlo.' }
    if ($Resumen -match 'no esta conectado') { return 'Conecta el disco frio y vuelve a intentarlo.' }
    if ($Resumen -match 'VMs encendidas|vmrun dice') { return 'Apaga las VMs (sin suspender) y vuelve a intentarlo.' }
    if ($Resumen -match 'leer en la Pi|leerla en la Pi|lectura en la Pi') { return '[3] -> [1] ofrece leerlas en la Pi antes de guardar.' }
    if ($Resumen -match 'NO coinciden') { return 'Reintenta: si se repite, el problema no es la copia sino el original o el disco del NAS.' }
    if ($Resumen -match 'DEGRADADO') { return 'El NAS conserva su copia. Repite la comprobacion en unos dias; si vuelve a salir, el disco USB se esta estropeando: cambialo.' }
    switch ($Flujo) {
        'respaldo'   { return 'Reintenta: solo se copia lo que falta. Si se repite, mira que paso.' }
        'copiafria'  { return 'Reintenta: lo ya copiado no se repite.' }
        'guardarvms' { return 'Reintenta: solo viaja lo que no esta confirmado en el NAS.' }
        default      { return 'Mira que paso y vuelve a intentarlo.' }
    }
}

function Get-TituloDeFlujo {
    <#
        .SYNOPSIS
            El nombre de una operacion para la persona. Funcion pura.
        .PARAMETER Flujo
            La operacion, o 'externa' si no la lanzo este menu.
        .PARAMETER Tipo
            Para 'externa': el tipo de su marca.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowEmptyString()][string] $Flujo = '', [AllowEmptyString()][string] $Tipo = '')
    switch ($Flujo) {
        'respaldo'     { return 'Respaldo al NAS' }
        'copiafria'    { return 'Copia fria al disco USB' }
        'revisardisco' { return 'Comprobacion a fondo del disco frio (solo lee)' }
        'reparardisco' { return 'Reparacion del disco frio' }
        'guardarvms'   { return 'Guardar las VMs en el NAS' }
        'semilla'      { return 'Semilla de recuperacion' }
        default {
            if ($Tipo -eq 'disco') { return 'Copia fria en marcha (lanzada fuera de este menu)' }
            if ($Tipo -eq 'laboratorio') { return 'Guardado de las VMs en marcha (lanzado fuera de este menu)' }
            return 'Respaldo en marcha (lanzado fuera de este menu)'
        }
    }
}

function Show-VeredictoDeOperacion {
    <#
        .SYNOPSIS
            El cierre de una operacion: un veredicto con su cifra y que hacer.
        .DESCRIPTION
            Las cifras ya vienen en el resumen de cada paso (operacion.ps1), asi
            que el veredicto las junta en una frase. Devuelve el nivel para que
            quien llama decida si ofrece reintentar.
        .PARAMETER Fin
            Lo que devuelve Watch-OperacionEnVivo.
        .PARAMETER Flujo
            La operacion.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][psobject] $Fin,
        [AllowEmptyString()][string] $Flujo = ''
    )

    Write-Linea ' '
    if ($Fin.Final -eq 'Detenida') {
        $donde = switch ($Flujo) { 'respaldo' { '[1]' } 'copiafria' { '[2] -> [1]' } 'guardarvms' { '[3] -> [1]' } default { '' } }
        $accion = 'No se escribio nada.'
        if ($donde) { $accion = 'Lo ya hecho se queda. {0} la termina, y antes arregla lo que haya quedado a medias.' -f $donde }
        Write-Veredicto -Nivel 'ATENCION' -Frase 'Detenida por ti.' -Accion $accion
        return 'ATENCION'
    }
    $pasos = @($Fin.Pasos)
    $res = Get-NivelDeOperacion -Pasos $pasos
    $dur = Get-DuracionDeOperacion -Pasos $pasos
    $tardo = ''
    if ($dur) { $tardo = ' Tardo {0}.' -f $dur }
    if ($res.Nivel -eq 'SIN DATOS') {
        $err = 'La operacion no llego a terminar sus pasos.'
        if ($Fin.Resultado -and $Fin.Resultado.Error) { $err = '' + $Fin.Resultado.Error }
        Write-Veredicto -Nivel 'SIN DATOS' -Frase $err -Accion 'Mira que paso en el registro de hoy y vuelve a intentarlo.'
        return 'SIN DATOS'
    }
    if ($res.Nivel -eq 'OK') {
        $frase = switch ($Flujo) {
            'respaldo'     { 'Respaldo hecho y comprobado' }
            'copiafria'    { 'Copia fria al dia' }
            'revisardisco' { 'El disco frio esta sano' }
            'reparardisco' { 'Archivos reescritos con su original' }
            'guardarvms'   { 'VMs guardadas en el NAS y confirmadas por la Pi' }
            'semilla'      { 'Semilla actualizada y legible' }
            default        { 'Terminada' }
        }
        $cifras = @($pasos | Where-Object { $_.Resumen } | ForEach-Object { '' + $_.Resumen }) -join '; '
        if ($cifras) { $frase = '{0}: {1}' -f $frase, $cifras }
        Write-Veredicto -Nivel 'OK' -Frase ('{0}.{1}' -f $frase, $tardo)
        return 'OK'
    }
    Write-Veredicto -Nivel $res.Nivel -Frase ('{0}: {1}.{2}' -f $res.Paso.Titulo, $res.Paso.Resumen, $tardo) `
        -Accion (Get-AccionDeRecuperacion -Flujo $Flujo -Resumen ('' + $res.Paso.Resumen))
    return $res.Nivel
}

function Wait-DiscoFrio {
    <#
        .SYNOPSIS
            Espera a que se conecte el disco frio, mirando solo cada 2 s.
        .DESCRIPTION
            Sustituye a la opcion de volver a buscar el USB: nadie tiene que pedir que se
            mire otra vez. Devuelve el disco, o $null si se vuelve con [0].
        .PARAMETER Configuracion
            La configuracion vigente.
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param([Parameter(Mandatory)][psobject] $Configuracion)

    $disco = Get-DiscoFrio -Configuracion $Configuracion 2>$null
    if ($disco -or -not (Test-ConsolaInteractiva)) { return $disco }
    $ficha = $Configuracion.destinos.discoFrio
    $etiqueta = 'el disco frio'
    if ($ficha.PSObject.Properties.Name -contains 'etiqueta' -and $ficha.etiqueta) { $etiqueta = '' + $ficha.etiqueta }
    $p = $script:Paleta
    Write-Anuncio -Que ('Conecta {0}' -f $etiqueta) `
        -Detalle ('Se reconoce por su firma ({0}) y su archivo centinela, no por la letra. Se detecta solo.' -f $ficha.firma)
    Write-Linea ' '
    Write-Linea ('   {0}Esperando el disco...{1}    {2}[0 / Esc]{1} volver' -f $p.Tenue, $p.Fin, ($p.Fuerte + $p.Valor))
    $reloj = [System.Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        if ([Console]::KeyAvailable) {
            $k = [Console]::ReadKey($true)
            if ($k.KeyChar -eq '0' -or $k.Key -eq [ConsoleKey]::Escape -or $k.Key -eq [ConsoleKey]::Enter) { return $null }
        }
        if ($reloj.ElapsedMilliseconds -ge 2000) {
            $reloj.Restart()
            $disco = Get-DiscoFrio -Configuracion $Configuracion 2>$null
            if ($disco) { return $disco }
        }
        Start-Sleep -Milliseconds 100
    }
}

function Get-VmEncendida {
    <#
        .SYNOPSIS
            Las VMs del laboratorio encendidas o suspendidas ahora mismo.
        .PARAMETER Configuracion
            La configuracion vigente.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param([Parameter(Mandatory)][psobject] $Configuracion)
    $ficha = Get-FichaDelLaboratorio -Configuracion $Configuracion
    if (-not $ficha) { return @() }
    $abiertas = @(Get-VmAbiertaDelLaboratorio -Ficha $ficha)
    if ($abiertas.Count -eq 0 -and (Test-VmxEnMarcha)) { $abiertas = @('vmware-vmx sigue activo') }
    return $abiertas
}

function Confirm-VmApagada {
    <#
        .SYNOPSIS
            Si hay VMs encendidas lo dice y espera a que se apaguen.
        .DESCRIPTION
            Devuelve 'Apagadas', 'Seguir' (solo si se permite seguir sin ellas)
            o 'Volver'. "[1] comprobar otra vez" vuelve a mirar sin salir.
        .PARAMETER Configuracion
            La configuracion vigente.
        .PARAMETER QuePasa
            Que pasa si siguen encendidas.
        .PARAMETER PermitirSeguir
            Ofrece seguir sin ellas.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion,
        [Parameter(Mandatory)][string] $QuePasa,
        [switch] $PermitirSeguir
    )
    $p = $script:Paleta
    while ($true) {
        $abiertas = @(Get-VmEncendida -Configuracion $Configuracion)
        if ($abiertas.Count -eq 0) { return 'Apagadas' }
        if (-not (Test-ConsolaInteractiva)) { if ($PermitirSeguir) { return 'Seguir' } else { return 'Volver' } }
        Write-Veredicto -Nivel 'ATENCION' -Frase ('Hay VMs encendidas o suspendidas: {0}.' -f ($abiertas -join ', ')) -Accion $QuePasa
        Write-Linea ' '
        Write-Linea ('   {0}[1]{1} Ya las apague: comprobar otra vez' -f ($p.Fuerte + $p.Valor), $p.Fin)
        if ($PermitirSeguir) { Write-Linea ('   {0}[S]{1} Seguir sin ellas' -f ($p.Fuerte + $p.Valor), $p.Fin) }
        Write-Linea ('   {0}[0 / Enter]{1} Volver' -f ($p.Fuerte + $p.Valor), $p.Fin)
        Write-Linea ' '
        $r = ('' + (Read-Host '   accion')).Trim().ToUpperInvariant()
        if ($r -eq '1') { Write-Linea ' '; continue }
        if ($r -eq 'S' -and $PermitirSeguir) { return 'Seguir' }
        return 'Volver'
    }
}

function Watch-OperacionYaEnCurso {
    <#
        .SYNOPSIS
            Ensena en vivo la operacion que ya estaba corriendo y su cierre.
        .PARAMETER Operacion
            Lo que devuelve Get-OperacionEnCurso.
        .PARAMETER Configuracion
            La configuracion vigente.
        .PARAMETER Cabecera
            La ruta de la vista.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][psobject] $Operacion,
        [Parameter(Mandatory)][psobject] $Configuracion,
        [Parameter(Mandatory)][string] $Cabecera
    )
    $titulo = Get-TituloDeFlujo -Flujo $Operacion.Flujo -Tipo $Operacion.Tipo
    $fin = Watch-OperacionEnVivo -Operacion $Operacion -Titulo ('Ya estaba en marcha: {0}' -f $titulo) `
        -Configuracion $Configuracion -Cabecera $Cabecera -SoloLectura:($Operacion.Flujo -eq 'revisardisco')
    if ($fin.Final -eq 'SegundoPlano') { return }
    [void](Show-VeredictoDeOperacion -Fin $fin -Flujo $Operacion.Flujo)
    [void](Wait-CierreDeVista -EtiquetaVolver 'volver')
}

function Invoke-FlujoRespaldo {
    <#
        .SYNOPSIS
            [1]: respalda ya. Arregla lo que quedo a medias, copia y comprueba.
        .DESCRIPTION
            SIN ENSAYO EN SECO Y SIN CONFIRMAR, Y NO ES UN DESCUIDO. Es lo
            mismo que la tarea programada hace tres veces al dia sin nadie
            delante: el motor revisa antes de copiar -centinelas, origen,
            espacio, deuda- y no escribe nada si algo no cuadra. Lo que antes
            eran cuatro opciones (simular, ejecutar, verificar, actualizar) son
            los pasos de esta, a la vista mientras pasan.

            SI YA HAY UNA COPIA EN MARCHA no se lanza otra: se ensena esa.
            SI ALGO FALLA se ofrece reintentar -solo copia lo que falta- y ver
            que paso.
        .PARAMETER Configuracion
            La configuracion vigente.
        .PARAMETER RutaConfiguracion
            La ruta, si no es la de 3-Config.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion,
        [AllowEmptyString()][string] $RutaConfiguracion = ''
    )

    $cab = '[1] RESPALDO AL NODO SMB'
    while ($true) {
        $enCurso = Get-OperacionEnCurso -Configuracion $Configuracion
        if ($enCurso) { Watch-OperacionYaEnCurso -Operacion $enCurso -Configuracion $Configuracion -Cabecera $cab; return }

        Clear-PantallaInteractiva
        Write-CabeceraDeVista -Titulo $cab
        $unc = '' + $Configuracion.destinos.nodo.unc
        if (-not (Test-Path -LiteralPath $unc -ErrorAction SilentlyContinue)) {
            Write-Veredicto -Nivel 'SIN DATOS' -Frase ('El NAS no responde en {0}: no se copio nada.' -f $unc) `
                -Accion 'Comprueba que esta encendido y en la red.'
            if ((Read-OpcionDeRecuperacion -Configuracion $Configuracion) -eq 'Reintentar') { continue }
            return
        }

        $op = Start-OperacionDeFondo -Flujo 'respaldo' -Configuracion $Configuracion -RutaConfiguracion $RutaConfiguracion -Confirm:$false
        $fin = Watch-OperacionEnVivo -Operacion $op -Titulo (Get-TituloDeFlujo -Flujo 'respaldo') -Configuracion $Configuracion -Cabecera $cab
        if ($fin.Final -eq 'SegundoPlano') { return }

        # Si fallo el cotejo, su propia pantalla dice que raiz y cuantos
        # archivos: es la que ya estaba probada (Show-VeredictoDelCotejo).
        $pasoCotejo = @($fin.Pasos | Where-Object { $_.Id -eq 'comprobar' -and $_.Estado -in @('fallo', 'aviso') })
        $cotejo = $null
        if ($fin.Resultado -and $fin.Resultado.Resultados) { $cotejo = $fin.Resultado.Resultados['comprobar'] }
        if ($fin.Final -eq 'Terminada' -and $pasoCotejo.Count -gt 0 -and $cotejo) {
            Show-VeredictoDelCotejo -Resultado $cotejo
            $nivel = 'FALLO'
        }
        else { $nivel = Show-VeredictoDeOperacion -Fin $fin -Flujo 'respaldo' }

        if ($nivel -eq 'OK' -or $fin.Final -eq 'Detenida') { [void](Wait-CierreDeVista); return }
        if ((Read-OpcionDeRecuperacion -Configuracion $Configuracion -Desde $op.Inicio) -ne 'Reintentar') { return }
    }
}

function Invoke-VistaDiscoFrio {
    <#
        .SYNOPSIS
            [2]: la copia fria. Hacerla, o comprobar a fondo el disco.
        .PARAMETER Configuracion
            La configuracion vigente.
        .PARAMETER RutaConfiguracion
            La ruta, si no es la de 3-Config.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion,
        [AllowEmptyString()][string] $RutaConfiguracion = ''
    )

    $p = $script:Paleta; $u = $script:Capacidades.Unicode
    $carpeta = Get-CarpetaDeEstado -Configuracion $Configuracion
    $ficha = $Configuracion.destinos.discoFrio
    while ($true) {
        Clear-PantallaInteractiva
        Write-CabeceraDeVista -Titulo '[2] COPIA FRIA FUERA DE LINEA'
        $disco = Get-DiscoFrio -Configuracion $Configuracion 2>$null
        $est = Read-EstadoRespaldo -Carpeta $carpeta
        if ($disco) {
            $lib = Format-Espacio -Bytes (Get-EspacioLibre -Ruta $disco.Raiz)
            Write-Linea ('   {0}Disco         {1}  {2}Conectado en {3}{1}  (firma {4}, {5})' -f $p.Etiqueta, $p.Fin, $p.Verde, $disco.Raiz, $disco.Firma, $lib)
        }
        else {
            Write-Linea ('   {0}Disco         {1}  {2}Desconectado{1}  (se reconoce por su firma {3}, no por la letra)' -f $p.Etiqueta, $p.Fin, $p.Tenue, $ficha.firma)
        }
        $tonoU = switch ('' + $est['disco_estado']) { 'Protegido' { $p.Valor } 'Falla' { $p.Rojo } 'Atencion' { $p.Ambar } default { $p.Tenue } }
        Write-Linea ('   {0}Ultima copia  {1}  {2}{3}{1}' -f $p.Etiqueta, $p.Fin, $tonoU, (Format-Antiguedad -Momento ('' + $est['disco_momento'])))
        if ($est['disco_detalle']) { Write-Linea ('   {0}              {1}{2}' -f $p.Tenue, $est['disco_detalle'], $p.Fin) }
        $corte = Read-CorteDeCorrida -Tipo 'disco' -Estado $est
        if ($corte) { Write-Linea ('   {0}Se corto el {1:dd/MM HH:mm}: [1] arregla primero lo que quedo a medias.{2}' -f $p.Ambar, $corte.Desde, $p.Fin) }
        Write-Linea ('   {0}Siempre suma: copia lo nuevo del PC, del NAS y de las VMs, y nunca borra nada.{1}' -f $p.Tenue, $p.Fin)
        Write-Linea ' '
        Write-Linea (Get-Regla -Paleta $p -Unicode $u -Ancho $script:AnchoTablero)
        Write-Linea ('   {0}[1]{1} Hacer la copia fria ahora' -f ($p.Fuerte + $p.Valor), $p.Fin)
        Write-Linea ('   {0}[2]{1} Comprobar a fondo el disco (lo relee entero; no escribe)' -f ($p.Fuerte + $p.Valor), $p.Fin)
        Write-Linea ('   {0}[0]{1} Volver a la consola' -f ($p.Fuerte + $p.Valor), $p.Fin)
        Write-Linea ' '

        $el = ('' + (Read-Host '   accion')).Trim().ToUpperInvariant()
        switch ($el) {
            '1' { Invoke-FlujoCopiaFria -Configuracion $Configuracion -RutaConfiguracion $RutaConfiguracion }
            '2' { Invoke-FlujoRevisarDisco -Configuracion $Configuracion -RutaConfiguracion $RutaConfiguracion }
            { $_ -in @('', '0') } { return }
            default {
                Write-Veredicto -Nivel 'SIN DATOS' -Frase ('Opcion "{0}" no valida en esta vista.' -f $el)
                [void](Wait-CierreDeVista -EtiquetaVolver 'continuar')
            }
        }
    }
}

function Invoke-FlujoCopiaFria {
    <#
        .SYNOPSIS
            [2] -> [1]: la copia fria entera, en vivo: PC, NAS y VMs al disco USB.
        .DESCRIPTION
            Antes eran tres opciones -simular, ejecutar y copiar las VMs aparte-
            que hacian lo mismo por partes: la copia fria ya lleva las VMs en su
            tercera pasada, y es aditiva, asi que no hay nada que confirmar.

            SI EL DISCO NO ESTA, SE ESPERA A QUE SE CONECTE. Y si al conectarlo
            la copia automatica arranca sola, se ensena esa en vez de lanzar
            otra.
        .PARAMETER Configuracion
            La configuracion vigente.
        .PARAMETER RutaConfiguracion
            La ruta, si no es la de 3-Config.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion,
        [AllowEmptyString()][string] $RutaConfiguracion = ''
    )

    $cab = '[2] > [1] COPIA FRIA'
    $p = $script:Paleta
    while ($true) {
        $enCurso = Get-OperacionEnCurso -Configuracion $Configuracion
        if ($enCurso) { Watch-OperacionYaEnCurso -Operacion $enCurso -Configuracion $Configuracion -Cabecera $cab; return }

        Clear-PantallaInteractiva
        Write-CabeceraDeVista -Titulo $cab
        $estaba = $null -ne (Get-DiscoFrio -Configuracion $Configuracion 2>$null)
        $disco = Wait-DiscoFrio -Configuracion $Configuracion
        if (-not $disco) { return }
        if (-not $estaba) {
            # LA TAREA DEL DISCO ARRANCA SOLA AL CONECTARLO (automatismo). Se le
            # dan unos segundos para que tome el disco: dos copias a la vez al
            # mismo disco no tienen sentido.
            $auto = $null
            try { $auto = Get-AutomatismoDeDiscoFrio -Configuracion $Configuracion } catch { $auto = $null }
            if ($auto -and $auto.Habilitado -and $auto.AlConectar) {
                Write-Linea ('   {0}Disco conectado. Mirando si la copia automatica empieza sola...{1}' -f $p.Tenue, $p.Fin)
                $espera = [System.Diagnostics.Stopwatch]::StartNew()
                while ($espera.Elapsed.TotalSeconds -lt 12 -and -not $enCurso) {
                    Start-Sleep -Milliseconds 500
                    $enCurso = Get-OperacionEnCurso -Configuracion $Configuracion
                }
                if ($enCurso) { Watch-OperacionYaEnCurso -Operacion $enCurso -Configuracion $Configuracion -Cabecera $cab; return }
            }
        }
        $vms = Confirm-VmApagada -Configuracion $Configuracion -PermitirSeguir `
            -QuePasa 'Sus discos no se copiaran ahora y la copia quedara INCOMPLETA. Apagalas (sin suspender) para incluirlas.'
        if ($vms -eq 'Volver') { return }

        $op = Start-OperacionDeFondo -Flujo 'copiafria' -Configuracion $Configuracion -RutaConfiguracion $RutaConfiguracion -Confirm:$false
        $fin = Watch-OperacionEnVivo -Operacion $op -Titulo ('{0} ({1})' -f (Get-TituloDeFlujo -Flujo 'copiafria'), $disco.Raiz) `
            -Configuracion $Configuracion -Cabecera $cab
        if ($fin.Final -eq 'SegundoPlano') { return }
        $nivel = Show-VeredictoDeOperacion -Fin $fin -Flujo 'copiafria'
        if ($nivel -eq 'OK') {
            Write-Linea ('   {0}Ya puedes desconectar el disco (Quitar hardware de forma segura).{1}' -f $p.Tenue, $p.Fin)
        }
        if ($nivel -eq 'OK' -or $fin.Final -eq 'Detenida') { [void](Wait-CierreDeVista -EtiquetaVolver 'volver a Copia fria'); return }
        if ((Read-OpcionDeRecuperacion -Configuracion $Configuracion -Desde $op.Inicio) -ne 'Reintentar') { return }
    }
}

function Invoke-FlujoRevisarDisco {
    <#
        .SYNOPSIS
            [2] -> [2]: relee el disco frio entero y dice si algo se rompio.
        .DESCRIPTION
            JUNTA LO QUE ANTES ERAN DOS OPCIONES EN DOS MENUS: "auditar archivos
            incompletos" ([2]) y "validacion profunda del disco frio" ([3]).
            Las dos contestan lo mismo -lo que hay en el disco sigue bien?-,
            una para lo que copia robocopy y otra para las VMs. Solo lee; si
            encuentra archivos rotos ofrece reescribirlos con su original.
        .PARAMETER Configuracion
            La configuracion vigente.
        .PARAMETER RutaConfiguracion
            La ruta, si no es la de 3-Config.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion,
        [AllowEmptyString()][string] $RutaConfiguracion = ''
    )

    $cab = '[2] > [2] COMPROBAR A FONDO EL DISCO'
    $p = $script:Paleta
    $enCurso = Get-OperacionEnCurso -Configuracion $Configuracion
    if ($enCurso) { Watch-OperacionYaEnCurso -Operacion $enCurso -Configuracion $Configuracion -Cabecera $cab; return }
    Clear-PantallaInteractiva
    Write-CabeceraDeVista -Titulo $cab
    $disco = Wait-DiscoFrio -Configuracion $Configuracion
    if (-not $disco) { return }

    $op = Start-OperacionDeFondo -Flujo 'revisardisco' -Configuracion $Configuracion -RutaConfiguracion $RutaConfiguracion -Confirm:$false
    $fin = Watch-OperacionEnVivo -Operacion $op -Titulo (Get-TituloDeFlujo -Flujo 'revisardisco') -Configuracion $Configuracion -Cabecera $cab -SoloLectura
    $resultados = $null
    if ($fin.Resultado) { $resultados = $fin.Resultado.Resultados }
    $archivos = $null
    if ($resultados) { $archivos = $resultados['archivos'] }

    if ($fin.Final -eq 'Terminada' -and $archivos -and @($archivos.Rotos).Count -gt 0) {
        Write-Linea ' '
        Show-RevisionDelDisco -Revision $archivos.Revision -Rotos @($archivos.Rotos)
        Write-Linea ' '
        Write-Linea ('   {0}[1]{1} Reescribir esos {2} archivo(s) con su original (nunca borra)' -f ($p.Fuerte + $p.Valor), $p.Fin, @($archivos.Rotos).Count)
        Write-Linea ('   {0}[0 / Enter]{1} Volver sin tocar nada' -f ($p.Fuerte + $p.Valor), $p.Fin)
        Write-Linea ' '
        if (('' + (Read-Host '   accion')).Trim() -ne '1') { return }
        $op2 = Start-OperacionDeFondo -Flujo 'reparardisco' -Configuracion $Configuracion -RutaConfiguracion $RutaConfiguracion `
            -Opciones @{ Rotos = @($archivos.Rotos); Completa = [bool]$archivos.Completa } -Confirm:$false
        $fin2 = Watch-OperacionEnVivo -Operacion $op2 -Titulo (Get-TituloDeFlujo -Flujo 'reparardisco') -Configuracion $Configuracion -Cabecera $cab
        if ($fin2.Final -ne 'SegundoPlano') { [void](Show-VeredictoDeOperacion -Fin $fin2 -Flujo 'reparardisco'); [void](Wait-CierreDeVista -EtiquetaVolver 'volver a Copia fria') }
        return
    }
    [void](Show-VeredictoDeOperacion -Fin $fin -Flujo 'revisardisco')
    $vms = $null
    if ($resultados) { $vms = $resultados['vms'] }
    if ($vms) {
        foreach ($f in @($vms.Archivos | Where-Object { $_.Frio -notin @('OK', 'n/a') } | Select-Object -First 15)) {
            Write-Linea ('   {0}{1}: NAS {2}, disco frio {3}{4}' -f $p.Tenue, $f.Relativa, $f.Nodo, $f.Frio, $p.Fin)
        }
    }
    [void](Wait-CierreDeVista -EtiquetaVolver 'volver a Copia fria')
}

function Invoke-VistaLaboratorio {
    <#
        .SYNOPSIS
            [3]: las maquinas virtuales. Guardarlas en el NAS, o comprobar a
            fondo la copia del NAS en la Pi.
        .DESCRIPTION
            DE OCHO OPCIONES A DOS. Las simulaciones son pasos del guardado, la
            copia de las VMs al disco frio va en [2] (es su tercera pasada) y la
            validacion en tres sitios es esta misma pantalla. La lectura en la
            Pi deja de ser una opcion suelta: el guardado la ofrece cuando hace
            falta, y comprobar a fondo el NAS es justo eso.

            UNA LECTURA QUE YA TERMINO EN LA PI SE RECOGE SOLA al abrir esta
            pantalla: no hay que acordarse de volver a pedirla.
        .PARAMETER Configuracion
            La configuracion vigente.
        .PARAMETER RutaConfiguracion
            La ruta, si no es la de 3-Config.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion,
        [AllowEmptyString()][string] $RutaConfiguracion = ''
    )

    $comunes = @{}
    if ($RutaConfiguracion) { $comunes['RutaConfiguracion'] = $RutaConfiguracion }
    $p = $script:Paleta; $u = $script:Capacidades.Unicode
    $carpeta = Get-CarpetaDeEstado -Configuracion $Configuracion
    while ($true) {
        Clear-PantallaInteractiva
        Write-CabeceraDeVista -Titulo '[3] MAQUINAS VIRTUALES'
        $lectura = Read-LecturaDelLaboratorio -Carpeta $carpeta
        if ($lectura) {
            try {
                $estL = & "$nucleo\laboratorio.ps1" @comunes -Accion EstadoLectura
                if ($estL -and $estL.Terminada) {
                    Write-Anuncio -Que 'La lectura en la Pi termino: recogiendo lo leido' -Detalle 'Se bajan las huellas por bloque y se anota lo que el NAS tiene.'
                    Show-LecturaDelLaboratorio -Resultado (& "$nucleo\laboratorio.ps1" @comunes -Accion Leer -Confirm:$false)
                    Write-Linea ' '
                    $lectura = Read-LecturaDelLaboratorio -Carpeta $carpeta
                }
            }
            catch { Write-Verbose "No se pudo consultar la lectura en la Pi: $($_.Exception.Message)" }
        }
        Show-Laboratorio -Vista (& "$nucleo\laboratorio.ps1" @comunes -Accion Ver)
        Write-Linea ' '
        Write-Linea (Get-Regla -Paleta $p -Unicode $u -Ancho $script:AnchoTablero)
        Write-Linea ('   {0}[1]{1} Guardar las VMs en el NAS (solo viaja lo que cambio)' -f ($p.Fuerte + $p.Valor), $p.Fin)
        if ($lectura) {
            [datetime] $desdeL = [datetime]::MinValue
            $textoL = '' + $lectura.Inicio
            if ([datetime]::TryParse($textoL, [ref]$desdeL)) { $textoL = '{0:dd/MM HH:mm}' -f $desdeL }
            Write-Linea ('   {0}[2]{1} Seguir la lectura en la Pi (en curso desde {2})' -f ($p.Fuerte + $p.Valor), $p.Fin, $textoL)
        }
        else {
            Write-Linea ('   {0}[2]{1} Comprobar a fondo la copia del NAS (la Pi relee las VMs; horas)' -f ($p.Fuerte + $p.Valor), $p.Fin)
        }
        Write-Linea ('   {0}[0]{1} Volver a la consola' -f ($p.Fuerte + $p.Valor), $p.Fin)
        Write-Linea ' '

        $el = ('' + (Read-Host '   accion')).Trim().ToUpperInvariant()
        switch ($el) {
            '1' { Invoke-FlujoGuardarVm -Configuracion $Configuracion -RutaConfiguracion $RutaConfiguracion }
            '2' { Invoke-VistaLecturaPi -Configuracion $Configuracion -RutaConfiguracion $RutaConfiguracion }
            { $_ -in @('', '0') } { return }
            default {
                Write-Veredicto -Nivel 'SIN DATOS' -Frase ('Opcion "{0}" no valida en esta vista.' -f $el)
                [void](Wait-CierreDeVista -EtiquetaVolver 'continuar')
            }
        }
    }
}

function Invoke-FlujoGuardarVm {
    <#
        .SYNOPSIS
            [3] -> [1]: guarda las VMs en el NAS. Solo viaja lo que cambio.
        .DESCRIPTION
            ANTES DE EMPEZAR SE MIRA LO QUE HARIA FALLAR EL GUARDADO, y se dice
            con su salida: VMs encendidas (apagarlas y comprobar otra vez), una
            lectura en la Pi sin recoger, o VMs que el NAS tiene distintas de lo
            anotado y hay que leer antes en la Pi (se ofrece lanzarla).
        .PARAMETER Configuracion
            La configuracion vigente.
        .PARAMETER RutaConfiguracion
            La ruta, si no es la de 3-Config.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion,
        [AllowEmptyString()][string] $RutaConfiguracion = ''
    )

    $cab = '[3] > [1] GUARDAR LAS VMS EN EL NAS'
    $comunes = @{}
    if ($RutaConfiguracion) { $comunes['RutaConfiguracion'] = $RutaConfiguracion }
    $p = $script:Paleta
    $carpeta = Get-CarpetaDeEstado -Configuracion $Configuracion
    while ($true) {
        $enCurso = Get-OperacionEnCurso -Configuracion $Configuracion
        if ($enCurso) { Watch-OperacionYaEnCurso -Operacion $enCurso -Configuracion $Configuracion -Cabecera $cab; return }

        Clear-PantallaInteractiva
        Write-CabeceraDeVista -Titulo $cab
        if (-not (Get-FichaDelLaboratorio -Configuracion $Configuracion)) {
            Write-Veredicto -Nivel 'SIN DATOS' -Frase 'La configuracion no declara el laboratorio.' -Accion 'Anade el bloque laboratorio a 3-Config/respaldo.jsonc.'
            [void](Wait-CierreDeVista -EtiquetaVolver 'volver a Maquinas virtuales'); return
        }
        if (Read-LecturaDelLaboratorio -Carpeta $carpeta) {
            Write-Veredicto -Nivel 'ATENCION' -Frase 'Hay una lectura en la Pi sin recoger: mientras tanto no se puede guardar.' `
                -Accion '[3] -> [2] la ensena en vivo; al terminar se recoge sola y ya se puede guardar.'
            [void](Wait-CierreDeVista -EtiquetaVolver 'volver a Maquinas virtuales'); return
        }
        $vms = Confirm-VmApagada -Configuracion $Configuracion -QuePasa 'Las VMs tienen que estar apagadas (sin suspender) todo el guardado.'
        if ($vms -ne 'Apagadas') { return }

        Write-Linea ('   {0}Mirando si alguna VM hay que leerla antes en la Pi...{1}' -f $p.Tenue, $p.Fin)
        $plan = & "$nucleo\laboratorio.ps1" @comunes -Accion PlanLectura
        if ($plan -and $plan.NodoVivo -and $plan.PendientesArchivos -gt 0) {
            Write-Linea ' '
            Write-Veredicto -Nivel 'ATENCION' -Frase ('{0} VM(s) estan en el NAS distintas de lo anotado y hay que leerlas antes en la Pi: {1} ({2}, unos {3}).' -f
                @($plan.PendientesVms).Count, ($plan.PendientesVms -join ', '), (Format-BytesDelLaboratorio -Bytes $plan.PendientesBytes),
                (Format-EstimacionDeDuracion -Minutos $plan.PendientesMinutos)) `
                -Accion 'Sin esa lectura no se sabe que tiene el NAS de ellas y no se escribe encima.'
            Write-Linea ' '
            Write-Linea ('   {0}[1]{1} Leerlas ahora en la Pi (trabaja sola; puedes usar el PC y las VMs)' -f ($p.Fuerte + $p.Valor), $p.Fin)
            Write-Linea ('   {0}[2]{1} Guardar ya las demas' -f ($p.Fuerte + $p.Valor), $p.Fin)
            Write-Linea ('   {0}[0 / Enter]{1} Volver' -f ($p.Fuerte + $p.Valor), $p.Fin)
            Write-Linea ' '
            $r = ('' + (Read-Host '   accion')).Trim()
            if ($r -eq '1') {
                Show-LecturaDelLaboratorio -Resultado (& "$nucleo\laboratorio.ps1" @comunes -Accion Leer -SoloPendientes -Confirm:$false)
                Start-Sleep -Milliseconds 900
                Invoke-VistaLecturaPi -Configuracion $Configuracion -RutaConfiguracion $RutaConfiguracion
                return
            }
            if ($r -ne '2') { return }
        }

        $op = Start-OperacionDeFondo -Flujo 'guardarvms' -Configuracion $Configuracion -RutaConfiguracion $RutaConfiguracion -Confirm:$false
        $fin = Watch-OperacionEnVivo -Operacion $op -Titulo (Get-TituloDeFlujo -Flujo 'guardarvms') -Configuracion $Configuracion -Cabecera $cab
        if ($fin.Final -eq 'SegundoPlano') { return }
        $guardado = $null
        if ($fin.Resultado -and $fin.Resultado.Resultados) { $guardado = $fin.Resultado.Resultados['guardar'] }
        if ($fin.Final -eq 'Terminada' -and $guardado) {
            Write-Linea ' '
            Show-GuardadoDelLaboratorio -Resultado $guardado
            $nivel = if ($guardado.Estado -eq 'Protegido' -and -not $guardado.Abortada) { 'OK' } else { 'FALLO' }
        }
        else { $nivel = Show-VeredictoDeOperacion -Fin $fin -Flujo 'guardarvms' }
        if ($nivel -eq 'OK' -or $fin.Final -eq 'Detenida') { [void](Wait-CierreDeVista -EtiquetaVolver 'volver a Maquinas virtuales'); return }
        if ((Read-OpcionDeRecuperacion -Configuracion $Configuracion -Desde $op.Inicio) -ne 'Reintentar') { return }
    }
}

function Invoke-VistaLecturaPi {
    <#
        .SYNOPSIS
            [3] -> [2]: la lectura de las VMs del NAS en la Pi. Lanzarla,
            seguirla en vivo, cancelarla y recogerla.
        .DESCRIPTION
            LA PI RELEE CADA DISCO VIRTUAL DEL NAS, Y SON HORAS. Sirve para dos
            cosas: comprobar a fondo que la copia del NAS no se ha degradado, y
            anotar lo que el NAS tiene de una VM que se toco por fuera. Corre en
            la Pi: el PC y las VMs se pueden usar mientras tanto.

            SIN OPCIONES DE "ACTUALIZAR". Con una lectura en marcha la pantalla
            se refresca sola y la recoge al terminar; sin lectura, dice cuanto
            costaria leer lo pendiente o todo.
        .PARAMETER Configuracion
            La configuracion vigente.
        .PARAMETER RutaConfiguracion
            La ruta, si no es la de 3-Config.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion,
        [AllowEmptyString()][string] $RutaConfiguracion = ''
    )

    $comunes = @{}
    if ($RutaConfiguracion) { $comunes['RutaConfiguracion'] = $RutaConfiguracion }
    $p = $script:Paleta; $u = $script:Capacidades.Unicode
    $carpeta = Get-CarpetaDeEstado -Configuracion $Configuracion
    $cab = '[3] > [2] LECTURA DE LAS VMS EN LA PI'
    $anunciar = {
        Write-Anuncio -Que 'Leer en la Pi las VMs del NAS' `
            -Detalle 'La Pi relee cada disco virtual del NAS y anota lo que tiene. Puedes seguir usando el PC y las VMs.'
        Write-Linea ' '
    }

    while ($true) {
        Clear-PantallaInteractiva
        Write-CabeceraDeVista -Titulo $cab
        if (Read-LecturaDelLaboratorio -Carpeta $carpeta) {
            Watch-LecturaPi -Comunes $comunes -Cabecera $cab
            return
        }
        & $anunciar
        Write-Linea ('   {0}Mirando que hay que leer...{1}' -f $p.Tenue, $p.Fin)
        $plan = & "$nucleo\laboratorio.ps1" @comunes -Accion PlanLectura
        Clear-PantallaInteractiva
        Write-CabeceraDeVista -Titulo $cab
        & $anunciar
        if (-not $plan -or -not $plan.TieneLaboratorio) {
            Write-Veredicto -Nivel 'SIN DATOS' -Frase 'La configuracion no declara el laboratorio.'
            [void](Wait-CierreDeVista -EtiquetaVolver 'volver a Maquinas virtuales'); return
        }
        if (-not $plan.NodoVivo) {
            Write-Veredicto -Nivel 'SIN DATOS' -Frase 'El NAS no responde: no se puede consultar el laboratorio.' `
                -Accion 'Comprueba que esta encendido y vuelve a entrar.'
            [void](Wait-CierreDeVista -EtiquetaVolver 'volver a Maquinas virtuales'); return
        }
        if ($plan.TotalArchivos -eq 0) {
            Write-Veredicto -Nivel 'SIN DATOS' -Frase 'En el NAS no hay discos virtuales grandes que leer.'
            [void](Wait-CierreDeVista -EtiquetaVolver 'volver a Maquinas virtuales'); return
        }

        $durTodo = Format-EstimacionDeDuracion -Minutos $plan.TotalMinutos
        Write-Linea ('   {0}Todas las VMs        {1}  {2} archivo(s), {3}  (unos {4} en la Pi)' -f
            $p.Etiqueta, $p.Fin, $plan.TotalArchivos, (Format-BytesDelLaboratorio -Bytes $plan.TotalBytes), $durTodo)
        $hayPendientes = ($plan.PendientesArchivos -gt 0)
        if ($hayPendientes) {
            Write-Linea ('   {0}Pendientes de leer   {1}  {2}{3} archivo(s) de {4}, {5}  (unos {6}){1}' -f
                $p.Etiqueta, $p.Fin, $p.Ambar, $plan.PendientesArchivos, ($plan.PendientesVms -join ', '),
                (Format-BytesDelLaboratorio -Bytes $plan.PendientesBytes), (Format-EstimacionDeDuracion -Minutos $plan.PendientesMinutos))
        }
        else {
            Write-Linea ('   {0}Pendientes de leer   {1}  {2}ninguna: lo anotado cuadra con el NAS{1}' -f $p.Etiqueta, $p.Fin, $p.Verde)
        }
        Write-Linea ' '
        Write-Linea (Get-Regla -Paleta $p -Unicode $u)
        if ($hayPendientes) {
            Write-Linea ('   {0}[1]{1} Leer solo las pendientes (unos {2})' -f ($p.Fuerte + $p.Valor), $p.Fin, (Format-EstimacionDeDuracion -Minutos $plan.PendientesMinutos))
            Write-Linea ('   {0}[2]{1} Leer todas: comprobacion completa (unos {2})' -f ($p.Fuerte + $p.Valor), $p.Fin, $durTodo)
        }
        else {
            Write-Linea ('   {0}[1]{1} Leer todas: comprobacion completa (unos {2})' -f ($p.Fuerte + $p.Valor), $p.Fin, $durTodo)
        }
        Write-Linea ('   {0}[0]{1} Volver' -f ($p.Fuerte + $p.Valor), $p.Fin)
        Write-Linea ' '

        $el = ('' + (Read-Host '   accion')).Trim()
        $soloPendientes = $false
        if ($hayPendientes -and $el -eq '1') { $soloPendientes = $true }
        elseif (($hayPendientes -and $el -eq '2') -or (-not $hayPendientes -and $el -eq '1')) { $soloPendientes = $false }
        else { return }

        $cuantos = if ($soloPendientes) { $plan.PendientesArchivos } else { $plan.TotalArchivos }
        $bytes = if ($soloPendientes) { $plan.PendientesBytes } else { $plan.TotalBytes }
        $minutos = if ($soloPendientes) { $plan.PendientesMinutos } else { $plan.TotalMinutos }
        $resumen = 'Se lanzara en la Pi la lectura de {0} archivo(s) ({1}, unos {2}). Mientras corre no se pueden guardar las VMs en el NAS.' -f
            $cuantos, (Format-BytesDelLaboratorio -Bytes $bytes), (Format-EstimacionDeDuracion -Minutos $minutos)
        if (-not (Confirm-AccionDeTablero -Resumen $resumen -EtiquetaSi 'Lanzar la lectura')) { return }
        $argsLeer = @{ Accion = 'Leer'; Confirm = $false }
        if ($soloPendientes) { $argsLeer['SoloPendientes'] = $true }
        $lanzada = & "$nucleo\laboratorio.ps1" @comunes @argsLeer
        Show-LecturaDelLaboratorio -Resultado $lanzada
        if (-not $lanzada -or $lanzada.Estado -ne 'Lanzada') { [void](Wait-CierreDeVista -EtiquetaVolver 'volver a Maquinas virtuales'); return }
        Start-Sleep -Milliseconds 900
    }
}

function Watch-LecturaPi {
    <#
        .SYNOPSIS
            Sigue en vivo una lectura en la Pi: se refresca cada 10 s, la recoge
            al terminar y se puede cancelar.
        .PARAMETER Comunes
            Los parametros comunes para laboratorio.ps1 (la ruta de config).
        .PARAMETER Cabecera
            La ruta de la vista.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][hashtable] $Comunes,
        [Parameter(Mandatory)][string] $Cabecera
    )

    $p = $script:Paleta; $u = $script:Capacidades.Unicode
    while ($true) {
        $est = & "$nucleo\laboratorio.ps1" @Comunes -Accion EstadoLectura
        Clear-PantallaInteractiva
        Write-CabeceraDeVista -Titulo $Cabecera
        if (-not $est -or -not $est.EnCurso) {
            Write-Veredicto -Nivel 'SIN DATOS' -Frase 'Ya no hay ninguna lectura en curso.'
            [void](Wait-CierreDeVista -EtiquetaVolver 'volver a Maquinas virtuales'); return
        }
        if ($est.Terminada) {
            Write-Anuncio -Que 'Lectura terminada en la Pi: recogiendo lo leido' -Detalle 'Se bajan las huellas por bloque y se anota lo que el NAS tiene.'
            Write-Linea ' '
            Show-LecturaDelLaboratorio -Resultado (& "$nucleo\laboratorio.ps1" @Comunes -Accion Leer -Confirm:$false)
            [void](Wait-CierreDeVista -EtiquetaVolver 'volver a Maquinas virtuales'); return
        }
        Write-TarjetaDeLecturaPi -EstadoLectura $est
        Write-Linea ' '
        Write-Linea (Get-Regla -Paleta $p -Unicode $u)
        Write-Linea ('   {0}Ultima consulta {1:HH:mm:ss} - se refresca sola cada 10 s y se recoge al terminar{2}' -f $p.Tenue, (Get-Date), $p.Fin)
        Write-Linea ('   {0}[0 / Esc]{1} volver (la Pi sigue)    {0}[C]{1} cancelar la lectura' -f ($p.Fuerte + $p.Valor), $p.Fin)
        if (-not (Test-ConsolaInteractiva)) { return }

        $accion = ''
        for ($paso = 0; $paso -lt 50 -and -not $accion; $paso++) {
            if ([Console]::KeyAvailable) {
                $k = [Console]::ReadKey($true)
                $c = ('' + $k.KeyChar).ToUpperInvariant()
                if ($c -eq '0' -or $k.Key -eq [ConsoleKey]::Escape) { $accion = 'Volver' }
                elseif ($c -eq 'C') { $accion = 'Cancelar' }
                elseif ($k.Key -eq [ConsoleKey]::Enter) { $accion = 'Refrescar' }
            }
            if (-not $accion) { Start-Sleep -Milliseconds 200 }
        }
        if ($accion -eq 'Volver') { return }
        if ($accion -eq 'Cancelar') {
            $resumen = 'Se detendra la lectura en la Pi. El disco del NAS y lo ya anotado no se tocan; lo que faltaba se puede volver a leer.'
            if (Confirm-AccionDeTablero -Resumen $resumen -EtiquetaSi 'Cancelar la lectura') {
                $c2 = & "$nucleo\laboratorio.ps1" @Comunes -Accion CancelarLectura -Confirm:$false
                if ($c2 -and $c2.Cancelada) { Write-Veredicto -Nivel 'OK' -Frase $c2.Detalle }
                else { Write-Veredicto -Nivel 'FALLO' -Frase $(if ($c2) { '' + $c2.Detalle } else { 'No se pudo cancelar la lectura.' }) }
                [void](Wait-CierreDeVista -EtiquetaVolver 'volver a Maquinas virtuales'); return
            }
        }
    }
}

function Invoke-VistaRecuperacion {
    <#
        .SYNOPSIS
            [4]: la semilla para rehacer este equipo desde cero, y el ensayo.
        .PARAMETER Configuracion
            La configuracion vigente.
        .PARAMETER RutaConfiguracion
            La ruta, si no es la de 3-Config.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion,
        [AllowEmptyString()][string] $RutaConfiguracion = ''
    )

    $p = $script:Paleta; $u = $script:Capacidades.Unicode
    $carpeta = Get-CarpetaDeEstado -Configuracion $Configuracion
    while ($true) {
        Clear-PantallaInteractiva
        Write-CabeceraDeVista -Titulo '[4] RECUPERACION ANTE DESASTRES (_SEMILLA)'
        $est = Read-EstadoRespaldo -Carpeta $carpeta
        $tonoS = switch ('' + $est['semilla_estado']) { 'OK' { $p.Valor } 'Falla' { $p.Rojo } default { $p.Ambar } }
        $ensayo = '' + $est['restauracion_momento']
        if (-not $ensayo) { $ensayo = '' + $est['restauracion_probada'] }
        $textoEnsayo = 'nunca (criterio 11)'
        $tonoE = $p.Ambar
        if ($ensayo) {
            $textoEnsayo = Format-Antiguedad -Momento $ensayo
            if ($est['restauracion_detalle']) { $textoEnsayo += (' - ' + $est['restauracion_detalle']) }
            $tonoE = if (('' + $est['restauracion_estado']) -eq 'Falla') { $p.Rojo } else { $p.Valor }
        }
        Write-Linea ('   {0}Semilla en el NAS    {1}  {2}{3}{1}  {4}' -f $p.Etiqueta, $p.Fin, $tonoS, (Format-Antiguedad -Momento ('' + $est['semilla_momento'])), ('' + $est['semilla_detalle']))
        Write-Linea ('   {0}Ensayo en limpio     {1}  {2}{3}{1}' -f $p.Etiqueta, $p.Fin, $tonoE, $textoEnsayo)
        Write-Linea ('   {0}La semilla es la lista de programas y el guion RESTAURAR.ps1 para rehacer este PC{1}' -f $p.Tenue, $p.Fin)
        Write-Linea ('   {0}desde cero (menos de 1 MB). No guarda programas ni llaves privadas.{1}' -f $p.Tenue, $p.Fin)
        Write-Linea ' '
        Write-Linea (Get-Regla -Paleta $p -Unicode $u -Ancho $script:AnchoTablero)
        Write-Linea ('   {0}[1]{1} Actualizar la semilla y comprobar que se lee' -f ($p.Fuerte + $p.Valor), $p.Fin)
        Write-Linea ('   {0}[2]{1} Anotar un ensayo de restauracion hecho en una maquina limpia' -f ($p.Fuerte + $p.Valor), $p.Fin)
        Write-Linea ('   {0}[0]{1} Volver a la consola' -f ($p.Fuerte + $p.Valor), $p.Fin)
        Write-Linea ' '

        $el = ('' + (Read-Host '   accion')).Trim().ToUpperInvariant()
        switch ($el) {
            '1' { Invoke-FlujoSemilla -Configuracion $Configuracion -RutaConfiguracion $RutaConfiguracion }
            '2' { Register-EnsayoDeRestauracion -Configuracion $Configuracion }
            { $_ -in @('', '0') } { return }
            default {
                Write-Veredicto -Nivel 'SIN DATOS' -Frase ('Opcion "{0}" no valida en esta vista.' -f $el)
                [void](Wait-CierreDeVista -EtiquetaVolver 'continuar')
            }
        }
    }
}

function Invoke-FlujoSemilla {
    <#
        .SYNOPSIS
            [4] -> [1]: regenera la semilla en el NAS y comprueba que se lee.
        .DESCRIPTION
            Antes eran dos opciones -regenerar y verificar- que solo tienen
            sentido juntas: una semilla recien escrita que no se comprueba es
            una promesa. Escribe menos de 1 MB en el NAS (_SEMILLA) y no lleva
            llaves privadas (ADR-0080).
        .PARAMETER Configuracion
            La configuracion vigente.
        .PARAMETER RutaConfiguracion
            La ruta, si no es la de 3-Config.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion,
        [AllowEmptyString()][string] $RutaConfiguracion = ''
    )

    $cab = '[4] > [1] SEMILLA DE RECUPERACION'
    while ($true) {
        Clear-PantallaInteractiva
        Write-CabeceraDeVista -Titulo $cab
        $unc = '' + $Configuracion.destinos.nodo.unc
        if (-not (Test-Path -LiteralPath $unc -ErrorAction SilentlyContinue)) {
            Write-Veredicto -Nivel 'SIN DATOS' -Frase ('El NAS no responde en {0}: no se escribio nada.' -f $unc) `
                -Accion 'Comprueba que esta encendido y en la red.'
            if ((Read-OpcionDeRecuperacion -Configuracion $Configuracion) -eq 'Reintentar') { continue }
            return
        }
        $op = Start-OperacionDeFondo -Flujo 'semilla' -Configuracion $Configuracion -RutaConfiguracion $RutaConfiguracion -Confirm:$false
        $fin = Watch-OperacionEnVivo -Operacion $op -Titulo (Get-TituloDeFlujo -Flujo 'semilla') -Configuracion $Configuracion -Cabecera $cab
        if ($fin.Final -eq 'SegundoPlano') { return }
        $comprobacion = $null
        if ($fin.Resultado -and $fin.Resultado.Resultados) { $comprobacion = $fin.Resultado.Resultados['comprobar'] }
        Write-Linea ' '
        if ($fin.Final -eq 'Terminada' -and $comprobacion) {
            Show-EstadoDeSemilla -Comprobacion $comprobacion -Estado (Read-EstadoRespaldo -Carpeta (Get-CarpetaDeEstado -Configuracion $Configuracion))
            $nivel = if ($comprobacion.Correcto) { 'OK' } else { 'FALLO' }
        }
        else { $nivel = Show-VeredictoDeOperacion -Fin $fin -Flujo 'semilla' }
        if ($nivel -eq 'OK' -or $fin.Final -eq 'Detenida') { [void](Wait-CierreDeVista -EtiquetaVolver 'volver a Recuperacion'); return }
        if ((Read-OpcionDeRecuperacion -Configuracion $Configuracion -Desde $op.Inicio) -ne 'Reintentar') { return }
    }
}

function Register-EnsayoDeRestauracion {
    <#
        .SYNOPSIS
            [4] -> [2]: anota un ensayo de restauracion que hizo una persona.
        .DESCRIPTION
            EL CRITERIO 11 LO CUMPLE UNA PERSONA, NO ESTE PROGRAMA: restaurar en
            una maquina limpia y cronometrarlo (aprovisionar maquinas queda
            fuera de alcance, seccion 16). Aqui se explica como y se anota cuando
            se hizo, cuanto tardo y si salio bien. Hasta el 2026-11-29 no habia
            donde anotarlo, y INTEGRIDAD se quedaba en ambar para siempre.

            UN ENSAYO QUE SALIO MAL TAMBIEN SE ANOTA, y no pone nada en verde:
            es la informacion mas util que puede dar un ensayo.
        .PARAMETER Configuracion
            La configuracion vigente.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param([Parameter(Mandatory)][psobject] $Configuracion)

    $p = $script:Paleta
    Clear-PantallaInteractiva
    Write-CabeceraDeVista -Titulo '[4] > [2] ENSAYO DE RESTAURACION'
    $nodo = $Configuracion.destinos.nodo
    $semilla = '{0}\{1}\{2}\_SEMILLA' -f ('' + $nodo.unc).TrimEnd('\'), $nodo.raiz, $nodo.prefijoEquipo
    Write-Anuncio -Que 'Ensayo de restauracion en una maquina limpia' -Detalle 'Lo haces tu; esta pantalla solo lo anota.'
    Write-Linea ' '
    Write-Linea '     1. Crea una VM limpia de Windows en VMware.'
    Write-Linea ('     2. Copia a ella la carpeta de la semilla: {0}' -f $semilla)
    Write-Linea '     3. Ejecuta RESTAURAR.ps1 y cronometra hasta tener el equipo usable.'
    Write-Linea '     4. Vuelve aqui y anota como fue.'
    Write-Linea ' '
    $minutos = ('' + (Read-Host '   Minutos que tardo (Enter para volver sin anotar)')).Trim()
    if (-not $minutos) { return }
    [int] $n = 0
    if (-not [int]::TryParse($minutos, [ref]$n) -or $n -lt 1 -or $n -gt 10000) {
        Write-Veredicto -Nivel 'SIN DATOS' -Frase ('"{0}" no son minutos. No se anoto nada.' -f $minutos)
        [void](Wait-CierreDeVista -EtiquetaVolver 'volver a Recuperacion'); return
    }
    $bien = Test-ConfirmacionPositiva -Respuesta (Read-Host '   Quedo el equipo usable? [S] si / [N] no')
    $nota = ('' + (Read-Host '   Nota breve (opcional)')).Trim()
    $detalle = '{0} en {1} min' -f $(if ($bien) { 'restaurado' } else { 'NO quedo usable' }), $n
    if ($nota) { $detalle += (': ' + $nota) }
    Write-EstadoDeComprobacion -Tipo 'restauracion' -Correcto $bien -Detalle $detalle `
        -Carpeta (Get-CarpetaDeEstado -Configuracion $Configuracion) -Confirm:$false
    Write-RegistroRespaldo -Nivel $(if ($bien) { 'OK' } else { 'ATENCION' }) -Etapa 'restauracion' -Mensaje ('Ensayo de restauracion anotado: {0}.' -f $detalle)
    Write-Linea ' '
    if ($bien) { Write-Veredicto -Nivel 'OK' -Frase ('Ensayo anotado: {0}. INTEGRIDAD ya lo cuenta.' -f $detalle) }
    else {
        Write-Veredicto -Nivel 'ATENCION' -Frase ('Ensayo anotado: {0}.' -f $detalle) `
            -Accion 'Lo que fallo es lo que hay que arreglar en la semilla o en RESTAURAR.ps1; despues repite el ensayo.'
    }
    Write-Linea ('   {0}Anotado en ESTADO.txt (restauracion_*).{1}' -f $p.Tenue, $p.Fin)
    [void](Wait-CierreDeVista -EtiquetaVolver 'volver a Recuperacion')
}

function Invoke-VistaProgramacion {
    <#
        .SYNOPSIS
            [5]: estado de las tareas e integridad del motor, y el horario.
        .PARAMETER Configuracion
            La configuracion vigente.
        .PARAMETER RutaConfiguracion
            La ruta, si no es la de 3-Config.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion,
        [AllowEmptyString()][string] $RutaConfiguracion = ''
    )

    $p = $script:Paleta; $u = $script:Capacidades.Unicode
    while ($true) {
        Clear-PantallaInteractiva
        Write-CabeceraDeVista -Titulo '[5] PROGRAMACION Y SERVICIO'
        Show-VeredictoDelAutomatismo
        Write-Linea ' '
        Write-Linea (Get-Regla -Paleta $p -Unicode $u -Ancho $script:AnchoTablero)
        Write-Linea ('   {0}[1]{1} Administrar ventanas de ejecucion y umbral de alerta' -f ($p.Fuerte + $p.Valor), $p.Fin)
        Write-Linea ('   {0}[0]{1} Volver a la consola' -f ($p.Fuerte + $p.Valor), $p.Fin)
        Write-Linea ' '

        $el = ('' + (Read-Host '   accion')).Trim().ToUpperInvariant()
        switch ($el) {
            '1' { $null = Show-Reparto -Configuracion $Configuracion -RutaConfiguracion $RutaConfiguracion }
            { $_ -in @('', '0') } { return }
            default {
                Write-Veredicto -Nivel 'SIN DATOS' -Frase ('Opcion "{0}" no valida en esta vista.' -f $el)
                [void](Wait-CierreDeVista -EtiquetaVolver 'continuar en Programacion')
            }
        }
    }
}

function Invoke-VistaDiagnostico {
    <#
        .SYNOPSIS
            [6]: alertas priorizadas, carpetas sin clasificar, estado completo y
            ultimos eventos del registro del dia. Solo lee.
        .PARAMETER Configuracion
            La configuracion vigente.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion
    )

    $p = $script:Paleta; $u = $script:Capacidades.Unicode
    while ($true) {
        Clear-PantallaInteractiva
        Write-CabeceraDeVista -Titulo '[6] DIAGNOSTICO E INVENTARIO'
        $dDiag = Get-DatosDeVentana -Configuracion $Configuracion
        Write-Linea ('   {0}ALERTAS PRIORIZADAS ({1}){2}' -f ($p.Fuerte + $p.Titulo), @($dDiag.Alertas).Count, $p.Fin)
        if (@($dDiag.Alertas).Count -eq 0) {
            Write-Linea ('     {0}0 incidencias activas.{1}' -f $p.Verde, $p.Fin)
        }
        else {
            foreach ($al in @($dDiag.Alertas)) {
                $col = if ($al.Nivel -eq 'Critico') { $p.Rojo } else { $p.Ambar }
                $etiq = if ($al.Nivel -eq 'Critico') { 'CRITICO    ' } else { 'ADVERTENCIA' }
                Write-Linea ('     {0}{1}{2}  [{3}] {4}' -f $col, $etiq, $p.Fin, $al.Opcion, $al.Mensaje)
            }
        }
        Write-Linea ' '
        Write-Linea (Get-Regla -Paleta $p -Unicode $u -Ancho $script:AnchoTablero)
        Write-Linea ('   {0}[1]{1} Carpetas sin clasificar en contenedores' -f ($p.Fuerte + $p.Valor), $p.Fin)
        Write-Linea ('   {0}[2]{1} Registro de estado completo (ESTADO.txt)' -f ($p.Fuerte + $p.Valor), $p.Fin)
        Write-Linea ('   {0}[3]{1} Ultimos 20 eventos del registro de hoy' -f ($p.Fuerte + $p.Valor), $p.Fin)
        Write-Linea ('   {0}[0]{1} Volver a la consola' -f ($p.Fuerte + $p.Valor), $p.Fin)
        Write-Linea ' '

        $el = ('' + (Read-Host '   accion')).Trim().ToUpperInvariant()
        switch ($el) {
            '1' {
                Clear-PantallaInteractiva; Write-CabeceraDeVista -Titulo '[6] > [1] CARPETAS SIN CLASIFICAR'
                Write-Anuncio -Que 'Carpetas sin clasificar en contenedores' -Detalle 'Solo lee en local (milisegundos). Excluye junctions de Windows.'
                Show-Huerfano -Configuracion $Configuracion
                [void](Wait-CierreDeVista -EtiquetaVolver 'continuar en Diagnostico')
            }
            '2' {
                Clear-PantallaInteractiva; Write-CabeceraDeVista -Titulo '[6] > [2] ESTADO COMPLETO'
                Write-Anuncio -Que 'Estado completo del cliente' -Detalle 'Solo lee ESTADO.txt y las raices locales vigentes.'
                $est = Read-EstadoRespaldo -Carpeta (Get-CarpetaDeEstado -Configuracion $Configuracion)
                Show-Texto -Objeto $est -Vacio 'No hay estado escrito todavia.'
                $raices = @(Get-RaicesDeRespaldo -Configuracion $Configuracion)
                $nivel = switch ('' + $est['estado']) { 'Protegido' { 'OK' } 'Falla' { 'FALLO' } 'SinDatos' { 'SIN DATOS' } default { 'ATENCION' } }
                Write-Veredicto -Nivel $nivel -Frase ('Estado {0}: {1} ({2} raices activas en disco).' -f ('' + $est['estado']), ('' + $est['detalle']), $raices.Count)
                [void](Wait-CierreDeVista -EtiquetaVolver 'continuar en Diagnostico')
            }
            '3' {
                Clear-PantallaInteractiva; Write-CabeceraDeVista -Titulo '[6] > [3] ULTIMOS EVENTOS DE HOY'
                $carpLog = Get-CarpetaDeRegistro -Configuracion $Configuracion
                $archLog = Join-Path $carpLog ('respaldo-{0:yyyy-MM-dd}.log' -f (Get-Date))
                if (Test-Path -LiteralPath $archLog -PathType Leaf) {
                    $ultimas = @(Get-Content -LiteralPath $archLog -Encoding UTF8 -Tail 20 -ErrorAction SilentlyContinue)
                    foreach ($l in $ultimas) { Write-Linea ('   ' + $l) }
                    Write-Veredicto -Nivel 'OK' -Frase ('Mostradas {0} linea(s) recientes de {1}.' -f $ultimas.Count, (Split-Path $archLog -Leaf))
                }
                else {
                    Write-Veredicto -Nivel 'SIN DATOS' -Frase ('No existe registro para hoy en {0}.' -f $carpLog)
                }
                [void](Wait-CierreDeVista -EtiquetaVolver 'continuar en Diagnostico')
            }
            { $_ -in @('', '0') } { return }
            default {
                Write-Veredicto -Nivel 'SIN DATOS' -Frase ('Opcion "{0}" no valida en esta vista.' -f $el)
                [void](Wait-CierreDeVista -EtiquetaVolver 'continuar en Diagnostico')
            }
        }
    }
}

function Invoke-OpcionDelTablero {
    <#
        .SYNOPSIS
            Ejecuta una opcion del menu.
        .DESCRIPTION
            ES UNA FUNCION, Y NO EL CUERPO DEL BUCLE, POR POWERSHELL 7 (ADR-0097).
            El tablero de 7 solo pinta: cada opcion la corre un PowerShell 5.1
            aparte con -Opcion, que llega aqui. El motor esta escrito y probado
            contra 5.1.

            UN FALLO DENTRO DE UNA OPCION NO PUEDE CERRAR LA VENTANA. Se cuenta y
            se vuelve al menu: el dia que algo va mal es justo el dia que hace
            falta el tablero.
        .PARAMETER Opcion
            Lo que se tecleo: un digito de [1] a [6].
        .PARAMETER Configuracion
            El objeto de configuracion vigente.
        .PARAMETER RutaConfiguracion
            La ruta, si se paso una; vacia para la de 3-Config.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string] $Opcion,
        [Parameter(Mandatory)][psobject] $Configuracion,
        [AllowEmptyString()][string] $RutaConfiguracion = ''
    )

    try {
        switch ($Opcion.ToUpperInvariant()) {
            '1' { Invoke-FlujoRespaldo -Configuracion $Configuracion -RutaConfiguracion $RutaConfiguracion }
            '2' { Invoke-VistaDiscoFrio -Configuracion $Configuracion -RutaConfiguracion $RutaConfiguracion }
            '3' { Invoke-VistaLaboratorio -Configuracion $Configuracion -RutaConfiguracion $RutaConfiguracion }
            '4' { Invoke-VistaRecuperacion -Configuracion $Configuracion -RutaConfiguracion $RutaConfiguracion }
            '5' { Invoke-VistaProgramacion -Configuracion $Configuracion -RutaConfiguracion $RutaConfiguracion }
            '6' { Invoke-VistaDiagnostico -Configuracion $Configuracion }
            default { Write-Warning 'Opcion no reconocida.' }
        }
    }
    catch {
        Write-Veredicto -Nivel 'FALLO' -Frase ('La opcion fallo: {0}' -f $_.Exception.Message) `
            -Accion 'Revisa el registro de hoy en LOCALAPPDATA\NasRespaldo\registro.'
        Write-Verbose ('' + $_.ScriptStackTrace)
        [void](Wait-CierreDeVista)
    }
}

function Invoke-VistaDeOpcion {
    <#
        .SYNOPSIS
            Abre una de las seis opciones con sus banderas de vista limpias.
        .PARAMETER Opcion
            Opcion elegida del menu.
        .PARAMETER Configuracion
            Configuracion vigente.
        .PARAMETER RutaConfiguracion
            Ruta de configuracion, si no es la de por omision.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string] $Opcion,
        [Parameter(Mandatory)][psobject] $Configuracion,
        [AllowEmptyString()][string] $RutaConfiguracion = ''
    )

    $meta = Get-MetaDeOpcion -Opcion $Opcion
    if (-not $meta) {
        Write-Warning 'Opcion no reconocida.'
        return
    }
    Reset-EstadoDeVista -Contexto $script:Ctx
    Invoke-OpcionDelTablero -Opcion $meta.Opcion -Configuracion $Configuracion -RutaConfiguracion $RutaConfiguracion
}

# CARGADO CON PUNTO SE EXPONEN LAS FUNCIONES Y NO SE ABRE NADA. Es la misma
# puerta que ya tienen verificar.ps1 y disco.ps1, y aqui hacia falta por una
# razon concreta: sin ella, la unica forma de comprobar como QUEDA PINTADA la
# ventana era abrirla a mano y mirarla, que es exactamente el "declarar hecho
# sin verlo" que este proyecto tiene prohibido.
if ($MyInvocation.InvocationName -eq '.') {
    Write-Verbose 'tablero.ps1 cargado con punto: se exponen las funciones y no se abre el menu.'
    return
}

$parametros = @{}
if ($PSBoundParameters.ContainsKey('RutaConfiguracion')) { $parametros['Ruta'] = $RutaConfiguracion }
$configuracion = Get-ConfiguracionRespaldo @parametros
$rutaConfig = if ($PSBoundParameters.ContainsKey('RutaConfiguracion')) { $RutaConfiguracion } else { $null }

# UNA SOLA OPCION, SIN MENU. Es como el tablero de PowerShell 7 pide cada una a
# un PowerShell 5.1 (ver Invoke-OpcionDelTablero). Con -Interactivo usa el
# ciclo completo de subvista (cabecera, confirmacion, refresco y pausa).
if ($PSBoundParameters.ContainsKey('Opcion')) {
    if ($Interactivo) {
        Invoke-VistaDeOpcion -Opcion $Opcion.ToUpperInvariant() -Configuracion $configuracion -RutaConfiguracion ('' + $rutaConfig)
    }
    else {
        Invoke-OpcionDelTablero -Opcion $Opcion.ToUpperInvariant() -Configuracion $configuracion -RutaConfiguracion ('' + $rutaConfig)
    }
    return
}

# EN POWERSHELL 7 ESTA VENTANA SOLO PINTA (ADR-0097). Las opciones corren en un
# PowerShell 5.1 que hereda esta misma consola: se ve y se teclea igual.
$enCore = ($PSVersionTable.PSVersion.Major -ge 6)
$powershell51 = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

$seguir = $true
$requiereLimpiezaTotal = $true
$primeraCarga = $true
$caboEnVentana = $false
$escVt = [char]27

while ($seguir) {
    $esInteractiva = Test-ConsolaInteractiva
    if ($primeraCarga -and $esInteractiva) {
        Clear-PantallaInteractiva
        Write-Linea ('  {0}Cargando consola de respaldo...{1}' -f $script:Paleta.Tenue, $script:Paleta.Fin)
        $primeraCarga = $false
    }
    elseif (-not $requiereLimpiezaTotal -and $esInteractiva -and $script:Capacidades.Color) {
        # Indicador sutil en el mismo sitio mientras se refresca sin borrar la pantalla.
        [Console]::Write(("`r  {0}Actualizando estado...{1}{2}[K" -f $script:Paleta.Tenue, $script:Paleta.Fin, $escVt))
    }

    # CALCULAR PRIMERO, PINTAR DESPUES: nunca se deja la terminal en negro
    # mientras SMB/WMI responden.
    $anchoDibujo = Get-AnchoDeConsola
    $datosPantalla = Get-DatosDeVentana -Configuracion $configuracion
    $carpetaEstadoVivo = Get-CarpetaDeEstado -Configuracion $configuracion

    $ocultoCursor = $false
    if ($esInteractiva -and $script:Capacidades.Color) {
        try { [Console]::Write(("{0}[?25l" -f $escVt)); $ocultoCursor = $true }
        catch { $ocultoCursor = $false }
    }
    try {
        if ($requiereLimpiezaTotal -or -not $caboEnVentana -or -not $script:Capacidades.Color) {
            Clear-PantallaInteractiva
        }
        elseif ($esInteractiva) {
            # Redibujo in-place desde esquina superior izquierda (cero Clear-Host, cero parpadeo).
            [Console]::Write(("{0}[H" -f $escVt))
        }

        # SI EL PANEL RICO FALLA, SE VUELVE A LA VENTANA DE SIEMPRE Y SE QUEDA ASI
        # (ADR-0097): una version nueva del modulo no puede dejar al tablero sin
        # ventana el dia que hace falta.
        $pintada = $false
        if ($script:PanelRico) {
            try {
                Show-VentanaRica -Datos $datosPantalla
                $pintada = $true
            }
            catch {
                Write-Warning ('El panel con Spectre fallo y se vuelve a la ventana de siempre: {0}' -f $_.Exception.Message)
                $script:PanelRico = $false
            }
        }
        if (-not $pintada) { Show-Ventana -Configuracion $configuracion -Datos $datosPantalla }

        if ($script:Ctx.AvisoMenu) {
            $pAviso = $script:Paleta
            Write-Linea ('  {0}! {1}{2}' -f $pAviso.Ambar, $script:Ctx.AvisoMenu, $pAviso.Fin)
            Write-Linea ' '
            $script:Ctx.AvisoMenu = ''
        }

        if ($esInteractiva -and $script:Capacidades.Color) {
            [Console]::Write(("{0}[J" -f $escVt))
        }

        $caboEnVentana = $false
        if ($esInteractiva) {
            try {
                $caboEnVentana = ([Console]::WindowTop -eq 0) -and ([Console]::CursorTop -lt ([Console]::WindowHeight - 2))
            }
            catch { $caboEnVentana = $false }
        }
        $requiereLimpiezaTotal = $false
    }
    finally {
        if ($ocultoCursor) {
            try { [Console]::Write(("{0}[?25h" -f $escVt)) } catch { Write-Verbose 'Restore cursor omitido.' }
        }
    }

    $operacionActiva = [bool]($datosPantalla.ProgresoActivo -and $datosPantalla.ProgresoActivo.Activo)
    $accion = Read-AccionEnVivo -IntervaloSegundos 60 -AnchoInicial $anchoDibujo `
        -Etiqueta '[1-6] abrir  [Enter] refrescar  [0] salir >' `
        -CarpetaEstado $carpetaEstadoVivo -OperacionActivaInicial $operacionActiva

    if ($accion.Tipo -eq 'Salir') {
        if ($esInteractiva) { Write-Host '' }
        $seguir = $false
        continue
    }
    if ($accion.Tipo -eq 'Redimension') {
        $requiereLimpiezaTotal = $true
        continue
    }
    if ($accion.Tipo -eq 'Refrescar') {
        try { $configuracion = Get-ConfiguracionRespaldo @parametros }
        catch { $script:Ctx.AvisoMenu = 'No se pudo releer la configuracion: {0}' -f $_.Exception.Message }
        continue
    }

    $elegida = '' + $accion.Tecla
    $metaElegida = if ($elegida -match '^[1-6]$') { Get-MetaDeOpcion -Opcion $elegida } else { $null }
    if (-not $metaElegida) {
        $script:Ctx.AvisoMenu = 'Opcion "{0}" no reconocida. Use [1]-[6], [Enter] o [0].' -f $elegida
        continue
    }

    $requiereLimpiezaTotal = $true
    if ($enCore) {
        # Respuesta visual inmediata (<1 ms) mientras arranca el proceso hijo 5.1.
        Clear-PantallaInteractiva
        Write-CabeceraDeVista -Titulo $metaElegida.Titulo
        Write-Linea ('   {0}Abriendo vista...{1}' -f $script:Paleta.Tenue, $script:Paleta.Fin)

        $argumentos = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, '-Opcion', $elegida, '-Interactivo')
        if ($rutaConfig) { $argumentos += @('-RutaConfiguracion', $rutaConfig) }
        $modPrevio = $env:PSModulePath
        try {
            $env:PSModulePath = '{0}\WindowsPowerShell\Modules;{1}\System32\WindowsPowerShell\v1.0\Modules' -f $env:ProgramFiles, $env:SystemRoot
            & $powershell51 @argumentos
        }
        finally { $env:PSModulePath = $modPrevio }
    }
    else {
        Invoke-VistaDeOpcion -Opcion $elegida -Configuracion $configuracion -RutaConfiguracion ('' + $rutaConfig)
    }

    try { $configuracion = Get-ConfiguracionRespaldo @parametros }
    catch { $script:Ctx.AvisoMenu = 'No se pudo releer la configuracion: {0}' -f $_.Exception.Message }
}
