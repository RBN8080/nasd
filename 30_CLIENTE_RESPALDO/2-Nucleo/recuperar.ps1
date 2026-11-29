#Requires -Version 5.1
<#
    recuperar.ps1  -  Lo que queda a medias cuando una copia se corta, y la semilla.

    Contrato: 30_CLIENTE_RESPALDO.md secciones 5 y 9.

    POR QUE EXISTE. Una copia se corta -un apagon, un cierre de sesion, o
    alguien la detiene desde el menu- y el archivo que robocopy iba escribiendo
    se queda con la fecha de ese momento, mas nueva que la del origen. La clase
    A copia con /E /XO, asi que ese archivo NO se vuelve a copiar nunca y el
    motor lo da por bueno (Get-ArchivosEnVuelo cuenta el porque entero). Hasta
    el 2026-11-29 la unica salida era cargar el modulo a mano y llamar a
    Repair-ArchivosEnVuelo: nadie lo iba a hacer el dia malo.

    EL DISENO ES EL DE "CRASH-ONLY SOFTWARE" (Candea y Fox, HotOS 2003): parar
    es lo mismo que caerse, y arrancar es recuperarse. Cortar la copia no
    necesita un camino de salida propio que nadie prueba; necesita que la
    siguiente corrida sepa desde cuando revisar (Write-CorteDeCorrida, que
    anota Enter-MarcaDeCorrida al pisar una marca huerfana) y que la
    revision sea exacta: solo lo que se escribio DURANTE la corrida cortada, y
    solo se reescribe lo que la huella confirma roto. Nunca se borra nada.

    Uso: se carga con punto, y exige comun.ps1 y clasificar.ps1 cargados antes.
    No lleva param(), como clasificar.ps1, para poder cargarse con punto.
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Test-DiscoFrioEnVuelo {
    <#
        .SYNOPSIS
            Busca en el disco frio lo que una copia cortada dejo roto.

        .DESCRIPTION
            LA SECCION 9 DICE "CUBRE NODO Y DISCO EXTERNO EN LA MISMA VISTA", Y
            HASTA EL 2026-09-02 EL DISCO NO SE COMPROBABA. La verificacion solo
            miraba equipo -> nodo; del disco se decia si estaba conectado y nada
            mas. El hueco salio a la luz con un apagon a media copia: ocho
            archivos quedaron con el tamano correcto y el contenido distinto, y
            /XO los habria saltado en todas las corridas siguientes mientras el
            motor los daba por buenos.

            SE MIRAN LOS DOS ORIGENES DEL DISCO (seccion 6.2), porque el disco
            recibe de dos sitios y una copia cortada puede haber sido de
            cualquiera de los dos: las raices del equipo y las del nodo.

            NO REPARA. Detecta y devuelve. La reparacion pisa archivos y eso no
            se hace sin que una persona lo pida.

            Vivia en verificar.ps1; paso aqui el 2026-11-29 para que el menu la
            pueda usar sin cargar con punto un guion con param().
        .PARAMETER Configuracion
            El objeto de configuracion completo.
        .PARAMETER Disco
            Lo que devuelve Get-DiscoFrio.
        .PARAMETER Desde
            Solo se miran archivos del disco tocados a partir de ese momento.
            Por omision, nada se filtra.
        .PARAMETER CarpetaProgreso
            Si se da, publica el avance raiz por raiz en PROGRESO.json.
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion,
        [Parameter(Mandatory)][psobject] $Disco,
        [datetime] $Desde = [datetime]::MinValue,
        [AllowEmptyString()][string] $CarpetaProgreso = ''
    )

    $pares = Get-ParDeCopia -Configuracion $Configuracion -Tipo 'disco' -Disco $Disco
    try { $revision = Find-ArchivoEnVuelo -Pares @($pares.Pares) -Desde $Desde -CarpetaProgreso $CarpetaProgreso }
    finally {
        if ($CarpetaProgreso) { Remove-ProgresoDeOperacion -Carpeta $CarpetaProgreso -Operacion 'reparacion' -Confirm:$false }
    }
    $saltadas = @(@($pares.Saltadas) + @($revision.Saltadas) | Where-Object { $null -ne $_ })
    $enVuelo = @($revision.EnVuelo)

    return [pscustomobject]@{
        Revisadas = @($revision.Revisadas)
        Saltadas  = $saltadas
        EnVuelo   = $enVuelo
        # LIMPIO EXIGE LAS DOS COSAS: cero hallazgos Y cero saltadas. Declararlo
        # limpio sin haber podido mirar la mitad es el fallo que persigue todo
        # este archivo.
        Limpio    = ($enVuelo.Count -eq 0 -and $saltadas.Count -eq 0)
    }
}

function Get-ParDeCopia {
    <#
        .SYNOPSIS
            Las parejas origen -> destino que escribe una copia, donde /XO puede
            dejar un archivo a medias para siempre.
        .DESCRIPTION
            NODO: solo las raices de CLASE A. Una de clase B va con /MIR, que
            vuelve a copiar un archivo cuyo tamano o fecha no cuadran: se cura
            sola en la siguiente corrida y revisarla seria leer por la red para
            nada.

            DISCO: todas, porque al disco todo va aditivo (seccion 6), y por los
            dos lados: lo que viene del equipo y lo que viene del nodo. Si el
            nodo no responde, su lado se anota como NO revisado, que es distinto
            de revisado y limpio.
        .PARAMETER Configuracion
            El objeto de configuracion completo.
        .PARAMETER Tipo
            'nodo' o 'disco'.
        .PARAMETER Disco
            Para 'disco': lo que devuelve Get-DiscoFrio.
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion,
        [Parameter(Mandatory)][ValidateSet('nodo', 'disco')][string] $Tipo,
        [AllowNull()][psobject] $Disco = $null
    )

    $pares = New-Object System.Collections.Generic.List[psobject]
    $saltadas = New-Object System.Collections.Generic.List[psobject]
    $nodo = $Configuracion.destinos.nodo
    $unc = ('' + $nodo.unc).TrimEnd('\')

    if ($Tipo -eq 'nodo') {
        $raizNodo = '{0}\{1}\{2}' -f $unc, $nodo.raiz, $nodo.prefijoEquipo
        foreach ($r in @(Get-RaicesDeRespaldo -Configuracion $Configuracion | Where-Object { $_.Clase -eq 'A' })) {
            $pares.Add([pscustomobject]@{
                    Origen  = $r.Ruta
                    Destino = (Get-RutaEnDestino -RutaOrigen $r.Ruta -RaizDestino $raizNodo -Traducciones @($nodo.traduccionDeRutas))
                    Lado    = 'nodo'
                })
        }
        return [pscustomobject]@{ Pares = $pares.ToArray(); Saltadas = $saltadas.ToArray() }
    }

    if (-not $Disco) {
        $saltadas.Add([pscustomobject]@{ Lado = 'disco'; Motivo = 'El disco frio no esta conectado' })
        return [pscustomobject]@{ Pares = $pares.ToArray(); Saltadas = $saltadas.ToArray() }
    }
    $ficha = $Configuracion.destinos.discoFrio
    $raizEquipo = '{0}{1}' -f $Disco.Raiz, $ficha.prefijoEquipo
    foreach ($r in @(Get-RaicesDeRespaldo -Configuracion $Configuracion)) {
        $pares.Add([pscustomobject]@{
                Origen  = $r.Ruta
                Destino = (Get-RutaEnDestino -RutaOrigen $r.Ruta -RaizDestino $raizEquipo -Traducciones @($ficha.traduccionDeRutas))
                Lado    = 'equipo'
            })
    }
    $raizDelNodo = '{0}{1}' -f $Disco.Raiz, $ficha.prefijoNodo
    if (Test-Path -LiteralPath $unc) {
        foreach ($r in @(Get-RaizDelNodoParaDisco -Configuracion $Configuracion)) {
            $pares.Add([pscustomobject]@{
                    Origen  = $r.Ruta
                    Destino = (Get-RutaEnDestino -RutaOrigen $r.Ruta -RaizDestino $raizDelNodo -Traducciones @($ficha.traduccionDelNodo))
                    Lado    = 'nodo'
                })
        }
    }
    else {
        $saltadas.Add([pscustomobject]@{ Lado = 'nodo'; Motivo = 'El nodo no responde: sus raices no se pudieron revisar' })
    }
    return [pscustomobject]@{ Pares = $pares.ToArray(); Saltadas = $saltadas.ToArray() }
}

function Find-ArchivoEnVuelo {
    <#
        .SYNOPSIS
            Recorre las parejas y junta los archivos con indicios de copia cortada.
        .DESCRIPTION
            Un origen que no responde NO es cero hallazgos (Get-ArchivosEnVuelo
            lanza a proposito): se anota como saltado.
        .PARAMETER Pares
            Lo que devuelve Get-ParDeCopia en Pares.
        .PARAMETER Desde
            Solo lo escrito a partir de ese momento.
        .PARAMETER CarpetaProgreso
            Si se da, publica el avance en PROGRESO.json (operacion reparacion).
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][psobject[]] $Pares,
        [datetime] $Desde = [datetime]::MinValue,
        [AllowEmptyString()][string] $CarpetaProgreso = ''
    )

    $enVuelo = New-Object System.Collections.Generic.List[psobject]
    $revisadas = New-Object System.Collections.Generic.List[psobject]
    $saltadas = New-Object System.Collections.Generic.List[psobject]
    $i = 0
    foreach ($par in $Pares) {
        if ($CarpetaProgreso) {
            Write-ProgresoDeOperacion -Operacion 'reparacion' -Fase 'revisando' -Objetivo $par.Lado `
                -Elemento (Split-Path -Path $par.Origen -Leaf) -Hechos $i -Totales @($Pares).Count `
                -Unidad 'raices' -Carpeta $CarpetaProgreso -Confirm:$false
        }
        $i++
        try {
            $hallado = @(Get-ArchivosEnVuelo -Origen $par.Origen -Destino $par.Destino -Desde $Desde)
            foreach ($h in $hallado) { $enVuelo.Add($h) }
            $revisadas.Add([pscustomobject]@{ Lado = $par.Lado; Origen = $par.Origen; Hallazgos = $hallado.Count })
        }
        catch {
            $saltadas.Add([pscustomobject]@{ Lado = $par.Lado; Motivo = $_.Exception.Message })
        }
    }
    return [pscustomobject]@{
        Revisadas = $revisadas.ToArray()
        Saltadas  = $saltadas.ToArray()
        EnVuelo   = $enVuelo.ToArray()
    }
}

function Invoke-ReparacionDeCorte {
    <#
        .SYNOPSIS
            Revisa lo que una copia cortada dejo a medias y reescribe lo roto.
        .DESCRIPTION
            TRES PASOS, Y SOLO EL ULTIMO ESCRIBE:
              1. Candidatos por metadatos, solo desde que empezo la corrida
                 cortada (Get-ArchivosEnVuelo -Desde). Un archivo legitimo del
                 destino tiene la fecha de su origen, anterior a ese momento,
                 asi que no entra.
              2. Huella de cada candidato (Test-HuellaEnVuelo). Si el contenido
                 es identico solo le falto la fecha, y se deja: cuando el origen
                 cambie, su fecha sera mas nueva y /XO lo copiara.
              3. Lo que la huella da por roto se reescribe con el original
                 (Repair-ArchivosEnVuelo): sobrescribe, nunca borra.

            LA MARCA DEL CORTE SOLO SE QUITA SI SE PUDO MIRAR TODO y no queda
            nada roto. Con un lado sin revisar -el nodo apagado, el disco
            desconectado- se queda puesta y el tablero lo sigue diciendo.
        .PARAMETER Configuracion
            El objeto de configuracion completo.
        .PARAMETER Tipo
            'nodo' o 'disco'.
        .PARAMETER Desde
            Desde cuando revisar. Por omision, el corte anotado; sin corte
            anotado y sin -Desde no hay nada que hacer.
        .PARAMETER SoloRevisar
            Busca y comprueba, pero no reescribe nada ni quita la marca.
        .PARAMETER CarpetaProgreso
            Si se da, publica el avance en PROGRESO.json.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    [OutputType([psobject])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion,
        [Parameter(Mandatory)][ValidateSet('nodo', 'disco')][string] $Tipo,
        [AllowNull()][Nullable[datetime]] $Desde = $null,
        [switch] $SoloRevisar,
        [AllowEmptyString()][string] $CarpetaProgreso = ''
    )

    $carpeta = Get-CarpetaDeEstado -Configuracion $Configuracion
    $corte = Read-CorteDeCorrida -Tipo $Tipo -Carpeta $carpeta
    $desdeUsado = $Desde
    if ($null -eq $desdeUsado -and $corte) { $desdeUsado = $corte.Desde }

    $resultado = [ordered]@{
        Tipo      = $Tipo
        Desde     = $desdeUsado
        Revisadas = 0
        Saltadas  = @()
        Hallados  = 0
        Rotos     = @()
        Reparados = 0
        Fallidos  = @()
        Limpio    = $false
        Quitado   = $false
        Detalle   = ''
    }
    if ($null -eq $desdeUsado) {
        $resultado.Limpio = $true
        $resultado.Detalle = 'No hay ninguna copia cortada pendiente de revisar.'
        return [pscustomobject]$resultado
    }

    $disco = $null
    if ($Tipo -eq 'disco') { $disco = Get-DiscoFrio -Configuracion $Configuracion 2>$null }
    try {
        $pares = Get-ParDeCopia -Configuracion $Configuracion -Tipo $Tipo -Disco $disco
        $revision = Find-ArchivoEnVuelo -Pares @($pares.Pares) -Desde ([datetime]$desdeUsado) -CarpetaProgreso $CarpetaProgreso
        $resultado.Revisadas = @($revision.Revisadas).Count
        $resultado.Saltadas = @(@($pares.Saltadas) + @($revision.Saltadas) | Where-Object { $null -ne $_ })
        $resultado.Hallados = @($revision.EnVuelo).Count

        if ($CarpetaProgreso -and $resultado.Hallados -gt 0) {
            Write-ProgresoDeOperacion -Operacion 'reparacion' -Fase 'comprobando huellas' -Objetivo $Tipo `
                -Elemento ('{0} archivo(s)' -f $resultado.Hallados) -Hechos 0 -Totales $resultado.Hallados `
                -Unidad 'archivos' -Carpeta $CarpetaProgreso -Confirm:$false
        }
        $huellas = @(Test-HuellaEnVuelo -EnVuelo @($revision.EnVuelo))
        $resultado.Rotos = @($huellas | Where-Object { -not $_.Identico })

        if (-not $SoloRevisar -and @($resultado.Rotos).Count -gt 0 -and
            $PSCmdlet.ShouldProcess(('{0} archivo(s)' -f @($resultado.Rotos).Count), 'Reescribir con su original lo que la copia cortada dejo roto')) {
            if ($CarpetaProgreso) {
                Write-ProgresoDeOperacion -Operacion 'reparacion' -Fase 'reescribiendo' -Objetivo $Tipo `
                    -Elemento ('{0} archivo(s)' -f @($resultado.Rotos).Count) -Hechos 0 -Totales @($resultado.Rotos).Count `
                    -Unidad 'archivos' -Carpeta $CarpetaProgreso -Confirm:$false
            }
            $hechos = @(Repair-ArchivosEnVuelo -EnVuelo @($resultado.Rotos) -Confirm:$false)
            $resultado.Reparados = @($hechos | Where-Object { $_.Correcto }).Count
            $resultado.Fallidos = @($hechos | Where-Object { -not $_.Correcto })
        }
    }
    finally {
        if ($CarpetaProgreso) { Remove-ProgresoDeOperacion -Carpeta $CarpetaProgreso -Operacion 'reparacion' -Confirm:$false }
    }

    $quedanRotos = if ($SoloRevisar) { @($resultado.Rotos).Count } else { @($resultado.Rotos).Count - $resultado.Reparados }
    $resultado.Limpio = (@($resultado.Saltadas).Count -eq 0 -and $quedanRotos -eq 0)
    if ($resultado.Limpio -and -not $SoloRevisar -and $corte) {
        Clear-CorteDeCorrida -Tipo $Tipo -Carpeta $carpeta -Confirm:$false
        $resultado.Quitado = $true
    }

    $resultado.Detalle = '{0} raices revisadas desde {1:dd/MM HH:mm}: {2} con indicios, {3} rotos, {4} reescritos' -f
        $resultado.Revisadas, ([datetime]$desdeUsado), $resultado.Hallados, @($resultado.Rotos).Count, $resultado.Reparados
    if (@($resultado.Saltadas).Count -gt 0) { $resultado.Detalle += ('; {0} sin revisar' -f @($resultado.Saltadas).Count) }
    $nivel = if ($resultado.Limpio) { 'OK' } else { 'ATENCION' }
    Write-RegistroRespaldo -Nivel $nivel -Etapa 'reparacion' -Mensaje ('Copia cortada ({0}): {1}.' -f $Tipo, $resultado.Detalle)
    return [pscustomobject]$resultado
}

function Test-SemillaEnNodo {
    <#
        .SYNOPSIS
            Comprueba que la semilla esta en el nodo y que RESTAURAR.ps1 se lee.
        .DESCRIPTION
            LO QUE ESTO ES Y LO QUE NO ES. Comprueba que la semilla ESTA y SE
            LEE. El criterio 11 de la seccion 15 pide otra cosa -restaurar en
            una maquina limpia y cronometrarlo-, y eso lo hace una persona y lo
            anota [4] -> [2].

            SE LEE DE VERDAD, no se comprueba solo que exista: un archivo de
            cero bytes existe igual de bien que uno bueno. Y SE GUARDA, no solo
            se devuelve: sin eso el tablero no podria decir cuando fue la ultima
            vez.
        .PARAMETER Configuracion
            El objeto de configuracion completo.
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion
    )

    $nodo = $Configuracion.destinos.nodo
    $raiz = '{0}\{1}\{2}\_SEMILLA' -f ('' + $nodo.unc).TrimEnd('\'), $nodo.raiz, $nodo.prefijoEquipo
    $carpeta = Get-CarpetaDeEstado -Configuracion $Configuracion

    if (-not (Test-Path -LiteralPath $raiz -PathType Container)) {
        Write-EstadoDeComprobacion -Tipo 'semilla' -Correcto $false -Detalle 'la semilla no esta en el nodo' `
            -Carpeta $carpeta -Confirm:$false
        return [pscustomobject]@{ Raiz = $raiz; Existe = $false; Archivos = @(); LineasGuion = 0; Correcto = $false }
    }

    $archivos = @(Get-ChildItem -LiteralPath $raiz -File -Force -ErrorAction SilentlyContinue)
    $lineas = 0
    $guion = Join-Path $raiz 'RESTAURAR.ps1'
    if (Test-Path -LiteralPath $guion -PathType Leaf) {
        $texto = Get-Content -LiteralPath $guion -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
        if (-not [string]::IsNullOrWhiteSpace($texto)) { $lineas = @($texto -split "`n").Count }
    }
    $correcto = ($lineas -gt 0)
    $detalle = if ($correcto) { '{0} archivos, RESTAURAR.ps1 se lee' -f $archivos.Count } else { 'la semilla no esta completa' }
    Write-EstadoDeComprobacion -Tipo 'semilla' -Correcto $correcto -Detalle $detalle -Carpeta $carpeta -Confirm:$false
    return [pscustomobject]@{
        Raiz        = $raiz
        Existe      = $true
        Archivos    = @($archivos | ForEach-Object { [pscustomobject]@{ Nombre = $_.Name; Bytes = $_.Length; Fecha = $_.LastWriteTime } })
        LineasGuion = $lineas
        Correcto    = $correcto
    }
}
