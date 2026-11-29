#Requires -Version 5.1
<#
    .SYNOPSIS
        Corre una operacion del menu de principio a fin, en un proceso aparte.

    .DESCRIPTION
        Contrato: 30_CLIENTE_RESPALDO.md seccion 10.1. Lo lanza el menu
        (vivo.ps1, Start-OperacionDeFondo) y nadie mas.

        POR QUE EN UN PROCESO APARTE, Y NO DENTRO DEL MENU. Hasta el 2026-11-29
        el menu llamaba al motor y se quedaba esperando: la pantalla no se movia
        hasta el final, no se podia volver al menu y cerrar la ventana mataba la
        copia a medias. Aqui el motor corre como lo corre la tarea programada
        -un PowerShell 5.1 propio, sin ventana-, y el menu solo mira:

          pasos.json      que pasos tiene la operacion y como va cada uno.
                          Atomico; se reescribe en cada cambio de paso.
          PROGRESO.json   lo publica el propio motor (Write-ProgresoDeOperacion):
                          porcentaje, archivos, MB/s y ETA dentro del paso.
          resultado.xml   al terminar, lo que devolvio cada paso, para que el
                          menu pinte el veredicto con su cifra.

        Si se cierra el menu, la operacion sigue y su rastro tambien: la marca,
        ESTADO.txt y el registro del dia son los de siempre.

        UNA OPERACION ES UN OBJETIVO, NO UN MECANISMO. "Respaldar" ya incluye
        arreglar lo que una copia cortada dejo a medias, copiar y comprobar lo
        copiado: son pasos de un mismo objetivo y no opciones del menu. Cada
        paso llama al motor igual que lo llamaria la tarea; aqui no hay logica
        de respaldo.

        UN PASO QUE FALLA PARA LOS SIGUIENTES. Comprobar una copia que fallo, o
        guardar con el nodo caido, solo produce un segundo error que tapa el
        primero.

    .PARAMETER Trabajo
        La carpeta de la operacion, con peticion.xml dentro.

    .NOTES
        Sin acentos (ADR-0078). No se carga con punto: tiene param().
#>
[CmdletBinding()]
[OutputType([void])]
param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string] $Trabajo
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$nucleo = Join-Path (Split-Path $PSScriptRoot -Parent) '2-Nucleo'
. "$nucleo\comun.ps1"
. "$nucleo\clasificar.ps1"
. "$nucleo\recuperar.ps1"

function Get-PasoDelFlujo {
    <#
        .SYNOPSIS
            Los pasos de una operacion, en orden. Funcion pura.
        .PARAMETER Flujo
            La operacion.
        .PARAMETER CorteNodo
            La copia al nodo cortada pendiente de revisar, o $null.
        .PARAMETER CorteDisco
            La copia al disco cortada pendiente de revisar, o $null.
        .PARAMETER ConVms
            Si el laboratorio declara copia al disco frio.
    #>
    [CmdletBinding()]
    [OutputType([psobject[]])]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('respaldo', 'copiafria', 'revisardisco', 'reparardisco', 'guardarvms', 'semilla')]
        [string] $Flujo,
        [AllowNull()][psobject] $CorteNodo = $null,
        [AllowNull()][psobject] $CorteDisco = $null,
        [bool] $ConVms = $true
    )

    $pasos = New-Object System.Collections.Generic.List[psobject]
    $nuevo = { param($Id, $Titulo) [pscustomobject]@{ Id = $Id; Titulo = $Titulo; Estado = 'pendiente'; Resumen = ''; Inicio = ''; Fin = '' } }
    switch ($Flujo) {
        'respaldo' {
            if ($CorteNodo) { $pasos.Add((& $nuevo 'reparar' ('Arreglar lo que quedo a medias (copia cortada el {0:dd/MM HH:mm})' -f $CorteNodo.Desde))) }
            $pasos.Add((& $nuevo 'copiar' 'Copiar al NAS lo que cambio'))
            $pasos.Add((& $nuevo 'comprobar' 'Comprobar lo copiado (lo relee y compara)'))
        }
        'copiafria' {
            if ($CorteDisco) { $pasos.Add((& $nuevo 'reparar' ('Arreglar lo que quedo a medias (copia cortada el {0:dd/MM HH:mm})' -f $CorteDisco.Desde))) }
            $pasos.Add((& $nuevo 'copiar' 'Copiar al disco frio: PC, NAS y VMs (nunca borra)'))
        }
        'revisardisco' {
            $pasos.Add((& $nuevo 'archivos' 'Buscar archivos a medias en el disco'))
            if ($ConVms) { $pasos.Add((& $nuevo 'vms' 'Releer las VMs del disco bit a bit')) }
        }
        'reparardisco' {
            $pasos.Add((& $nuevo 'reparar' 'Reescribir con su original los archivos rotos'))
        }
        'guardarvms' {
            $pasos.Add((& $nuevo 'guardar' 'Guardar las VMs en el NAS (solo lo que cambio)'))
        }
        'semilla' {
            $pasos.Add((& $nuevo 'regenerar' 'Actualizar la semilla en el NAS'))
            $pasos.Add((& $nuevo 'comprobar' 'Comprobar que se lee desde el NAS'))
        }
    }
    return $pasos.ToArray()
}

function Write-PasoDeOperacion {
    <#
        .SYNOPSIS
            Escribe pasos.json de forma atomica: el menu lo lee mientras tanto.
        .PARAMETER Estado
            El objeto con Flujo, Pid, Inicio, Terminado, Fin y Pasos.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([void])]
    param([Parameter(Mandatory)][psobject] $Estado)

    $ruta = Join-Path $Trabajo 'pasos.json'
    if (-not $PSCmdlet.ShouldProcess($ruta, 'Anotar los pasos de la operacion')) { return }
    try { Set-ContenidoAtomico -Ruta $ruta -Contenido ($Estado | ConvertTo-Json -Depth 5) -Confirm:$false }
    catch { Write-Verbose "No se pudo escribir pasos.json: $($_.Exception.Message)" }
}

function Get-ResumenDeCopia {
    <#
        .SYNOPSIS
            Cuanto copio y cuanto borro una corrida al nodo. Funcion pura.
        .DESCRIPTION
            SE CUENTA LO BORRADO SOLO EN CLASE B. En clase A lo que sobra en el
            destino se conserva a proposito; contarlo como borrado seria una
            alarma inventada (la misma correccion que se hizo el 2026-09-04 en
            el veredicto de la antigua simulacion).
        .PARAMETER Resultado
            Lo que devuelve respaldo.ps1.
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param([Parameter(Mandatory)][psobject] $Resultado)

    $copiados = 0
    $borrados = 0
    $recientes = New-Object System.Collections.Generic.List[string]
    foreach ($c in @($Resultado.Copias | Where-Object { $null -ne $_ })) {
        $copiados += [int]$c.NumACopiar
        if (('' + $c.Clase) -eq 'B') { $borrados += [int]$c.NumABorrar }
        foreach ($ruta in @($c.ACopiar)) { $recientes.Add(('' + $ruta).Trim()) }
    }
    return [pscustomobject]@{
        Raices    = @($Resultado.Copias).Count
        Copiados  = $copiados
        Borrados  = $borrados
        Fallidas  = @($Resultado.Copias | Where-Object { $null -ne $_ -and -not $_.Correcto }).Count
        Recientes = $recientes.ToArray()
    }
}

function Invoke-PasoDelFlujo {
    <#
        .SYNOPSIS
            Corre un paso y dice como quedo: hecho, aviso o fallo, con su resumen.
        .PARAMETER Paso
            El paso (Get-PasoDelFlujo).
        .PARAMETER Contexto
            Configuracion, ruta, carpeta de estado, opciones y lo que dejaron
            los pasos anteriores.
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param(
        [Parameter(Mandatory)][psobject] $Paso,
        [Parameter(Mandatory)][hashtable] $Contexto
    )

    $cfg = $Contexto.Configuracion
    $comunes = @{}
    if ($Contexto.RutaConfiguracion) { $comunes['RutaConfiguracion'] = $Contexto.RutaConfiguracion }
    $salida = { param($Estado, $Resumen, $Resultado) [pscustomobject]@{ Estado = $Estado; Resumen = $Resumen; Resultado = $Resultado } }

    switch ($Contexto.Flujo + ':' + $Paso.Id) {
        { $_ -in @('respaldo:reparar', 'copiafria:reparar') } {
            $tipo = if ($Contexto.Flujo -eq 'respaldo') { 'nodo' } else { 'disco' }
            $r = Invoke-ReparacionDeCorte -Configuracion $cfg -Tipo $tipo -CarpetaProgreso $Contexto.Carpeta -Confirm:$false
            $estado = if ($r.Limpio) { 'hecho' } else { 'aviso' }
            return (& $salida $estado ('{0} roto(s), {1} reescrito(s); {2} raices revisadas' -f @($r.Rotos).Count, $r.Reparados, $r.Revisadas) $r)
        }
        'respaldo:copiar' {
            $r = & "$nucleo\respaldo.ps1" @comunes -Confirm:$false
            if ($null -eq $r) { return (& $salida 'fallo' 'La corrida no devolvio resultado.' $null) }
            if ($r.Abortada) { return (& $salida 'fallo' ('' + $r.Motivo) $r) }
            $res = Get-ResumenDeCopia -Resultado $r
            $Contexto['Recientes'] = $res.Recientes
            $texto = '{0} raices al dia, {1} archivos copiados' -f $res.Raices, $res.Copiados
            if ($res.Borrados -gt 0) { $texto += (', {0} borrados en el NAS (ya no estaban en el PC)' -f $res.Borrados) }
            if ($res.Fallidas -gt 0) { return (& $salida 'fallo' ('{0} de {1} raices fallaron al copiar' -f $res.Fallidas, $res.Raices) $r) }
            return (& $salida 'hecho' $texto $r)
        }
        'respaldo:comprobar' {
            $argsV = @{ SoloHuellas = $true; Recientes = [string[]]@($Contexto['Recientes']) }
            $v = & "$nucleo\verificar.ps1" @comunes @argsV
            if ($null -eq $v -or -not $v.NodoVivo) { return (& $salida 'aviso' 'El NAS no respondio: no se pudo releer lo copiado.' $v) }
            $leidos = 0; $distintos = 0
            foreach ($h in @($v.Huellas | Where-Object { $null -ne $_ })) { $leidos += [int]$h.Comprobados; $distintos += @($h.Diferencias).Count }
            if ($distintos -gt 0) { return (& $salida 'fallo' ('{0} de {1} archivos releidos NO coinciden con el original' -f $distintos, $leidos) $v) }
            if ($leidos -eq 0) { return (& $salida 'aviso' 'No se pudo releer ningun archivo.' $v) }
            return (& $salida 'hecho' ('{0} archivos releidos y comparados, 0 diferencias' -f $leidos) $v)
        }
        'copiafria:copiar' {
            $r = & "$nucleo\disco.ps1" @comunes -Confirm:$false
            if ($null -eq $r) { return (& $salida 'fallo' 'La copia no devolvio resultado.' $null) }
            if ($r.Abortada) { return (& $salida 'fallo' ('' + $r.Motivo) $r) }
            if (@($r.Fallidas).Count -gt 0) { return (& $salida 'fallo' ('{0} raices sin dar por buenas: {1}' -f @($r.Fallidas).Count, (@($r.Fallidas) -join ', ')) $r) }
            if (-not $r.Completa) { return (& $salida 'aviso' ('INCOMPLETA: ' + $r.MotivoIncompleta) $r) }
            if ($r.ArchivosCopiados -eq 0) { return (& $salida 'hecho' 'Al dia: las tres pasadas corrieron y no habia nada nuevo' $r) }
            return (& $salida 'hecho' ('{0} archivos nuevos en el disco' -f $r.ArchivosCopiados) $r)
        }
        'revisardisco:archivos' {
            $disco = Get-DiscoFrio -Configuracion $cfg 2>$null
            if (-not $disco) { return (& $salida 'fallo' 'El disco frio no esta conectado.' $null) }
            $rev = Test-DiscoFrioEnVuelo -Configuracion $cfg -Disco $disco -CarpetaProgreso $Contexto.Carpeta
            $huellas = @(Test-HuellaEnVuelo -EnVuelo @($rev.EnVuelo))
            $rotos = @($huellas | Where-Object { -not $_.Identico })
            $r = [pscustomobject]@{ Revision = $rev; Rotos = $rotos; Completa = (@($rev.Saltadas).Count -eq 0) }
            $texto = '{0} raices revisadas: {1} con indicios, {2} rotos' -f @($rev.Revisadas).Count, @($rev.EnVuelo).Count, $rotos.Count
            if ($rotos.Count -gt 0) { return (& $salida 'fallo' $texto $r) }
            if (@($rev.Saltadas).Count -gt 0) { return (& $salida 'aviso' ($texto + ('; {0} sin revisar' -f @($rev.Saltadas).Count)) $r) }
            return (& $salida 'hecho' $texto $r)
        }
        'revisardisco:vms' {
            $val = & "$nucleo\laboratorio.ps1" @comunes -Accion Validar -Profundo -PassThru 6>$null
            if ($null -eq $val) { return (& $salida 'aviso' 'El laboratorio no esta declarado.' $null) }
            $degradados = @($val.Archivos | Where-Object { $_.Frio -eq 'DEGRADADO' }).Count
            $texto = '{0} de {1} carpetas confirmadas en el NAS y en el disco' -f $val.VmsEnTres, $val.VmsTotal
            if ($degradados -gt 0) { return (& $salida 'fallo' ('{0} disco(s) virtual(es) DEGRADADOS en el disco frio; {1}' -f $degradados, $texto) $val) }
            if ($val.VmsEnTres -lt $val.VmsTotal) { return (& $salida 'aviso' $texto $val) }
            return (& $salida 'hecho' ($texto + ', releidas bit a bit') $val)
        }
        'reparardisco:reparar' {
            $rotos = @($Contexto.Opciones['Rotos'])
            if ($rotos.Count -eq 0) { return (& $salida 'hecho' 'No habia nada que reescribir.' $null) }
            $hechos = @(Repair-ArchivosEnVuelo -EnVuelo $rotos -Confirm:$false)
            $bien = @($hechos | Where-Object { $_.Correcto }).Count
            if ($bien -eq $rotos.Count -and [bool]$Contexto.Opciones['Completa']) {
                # La revision entera cubre cualquier corte anotado del disco.
                Clear-CorteDeCorrida -Tipo 'disco' -Carpeta $Contexto.Carpeta -Confirm:$false
            }
            Write-RegistroRespaldo -Nivel $(if ($bien -eq $rotos.Count) { 'OK' } else { 'ATENCION' }) -Etapa 'reparacion' `
                -Mensaje ('Disco frio: {0} de {1} archivos rotos reescritos con su original.' -f $bien, $rotos.Count)
            $estado = if ($bien -eq $rotos.Count) { 'hecho' } else { 'fallo' }
            return (& $salida $estado ('{0} de {1} reescritos con su original' -f $bien, $rotos.Count) $hechos)
        }
        'guardarvms:guardar' {
            $r = & "$nucleo\laboratorio.ps1" @comunes -Accion Guardar -Confirm:$false
            if ($null -eq $r) { return (& $salida 'fallo' 'El guardado no devolvio resultado.' $null) }
            if ($r.Abortada) { return (& $salida 'fallo' ('No se escribio nada: ' + $r.Motivo) $r) }
            $total = Format-BytesDelLaboratorio -Bytes $r.Enviado
            if ($r.Estado -eq 'Protegido') { return (& $salida 'hecho' ('{0} enviados y confirmados por la Pi; lo demas ya estaba' -f $total) $r) }
            return (& $salida 'fallo' ('Incompleto ({0} enviados): mira las VMs en rojo o ambar' -f $total) $r)
        }
        'semilla:regenerar' {
            $nodo = $cfg.destinos.nodo
            $destino = '{0}\{1}\{2}\_SEMILLA' -f ('' + $nodo.unc).TrimEnd('\'), $nodo.raiz, $nodo.prefijoEquipo
            $r = & "$nucleo\semilla.ps1" -Destino $destino -Confirm:$false
            if ($null -eq $r) { return (& $salida 'fallo' 'La semilla no devolvio resultado.' $null) }
            $texto = '{0} piezas, {1:N0} bytes' -f @($r.Escritas).Count, $r.Bytes
            if (@($r.Fallidas).Count -gt 0) { return (& $salida 'aviso' ($texto + (', {0} fallida(s)' -f @($r.Fallidas).Count)) $r) }
            return (& $salida 'hecho' $texto $r)
        }
        'semilla:comprobar' {
            $t = Test-SemillaEnNodo -Configuracion $cfg
            if (-not $t.Existe) { return (& $salida 'fallo' 'La semilla no esta en el NAS.' $t) }
            if (-not $t.Correcto) { return (& $salida 'fallo' ('Incompleta: {0} archivo(s), falta o esta vacio RESTAURAR.ps1' -f @($t.Archivos).Count) $t) }
            return (& $salida 'hecho' ('{0} archivos; RESTAURAR.ps1 se lee ({1} lineas)' -f @($t.Archivos).Count, $t.LineasGuion) $t)
        }
        default { throw ('Paso desconocido: {0}' -f ($Contexto.Flujo + ':' + $Paso.Id)) }
    }
}

# --- Punto de entrada ------------------------------------------------------
Hide-VentanaDeConsola | Out-Null

$peticion = Import-Clixml -LiteralPath (Join-Path $Trabajo 'peticion.xml')
$estadoOp = [pscustomobject]@{
    Version   = 1
    Flujo     = '' + $peticion.Flujo
    Pid       = $PID
    Inicio    = (Get-Date).ToString('s')
    Terminado = $false
    Fin       = ''
    Error     = ''
    Pasos     = @()
}
$resultados = @{}
try {
    $parCfg = @{}
    if ($peticion.RutaConfiguracion) { $parCfg['Ruta'] = '' + $peticion.RutaConfiguracion }
    $configuracion = Get-ConfiguracionRespaldo @parCfg
    $carpeta = Get-CarpetaDeEstado -Configuracion $configuracion
    $opciones = @{}
    if ($peticion.Opciones) { foreach ($k in $peticion.Opciones.Keys) { $opciones[$k] = $peticion.Opciones[$k] } }

    $conVms = ($configuracion.PSObject.Properties.Name -contains 'laboratorio') -and
        ($configuracion.laboratorio.PSObject.Properties.Name -contains 'discoFrio')
    $estadoOp.Pasos = @(Get-PasoDelFlujo -Flujo $estadoOp.Flujo `
            -CorteNodo (Read-CorteDeCorrida -Tipo 'nodo' -Carpeta $carpeta) `
            -CorteDisco (Read-CorteDeCorrida -Tipo 'disco' -Carpeta $carpeta) -ConVms $conVms)
    Write-PasoDeOperacion -Estado $estadoOp -Confirm:$false

    $contexto = @{
        Flujo = $estadoOp.Flujo; Configuracion = $configuracion; Carpeta = $carpeta
        RutaConfiguracion = ('' + $peticion.RutaConfiguracion); Opciones = $opciones; Recientes = @()
    }
    $parar = $false
    foreach ($paso in $estadoOp.Pasos) {
        if ($parar) { $paso.Estado = 'omitido'; continue }
        $paso.Estado = 'corriendo'
        $paso.Inicio = (Get-Date).ToString('s')
        Write-PasoDeOperacion -Estado $estadoOp -Confirm:$false
        try {
            $hecho = Invoke-PasoDelFlujo -Paso $paso -Contexto $contexto
            $paso.Estado = $hecho.Estado
            $paso.Resumen = '' + $hecho.Resumen
            $resultados[$paso.Id] = $hecho.Resultado
        }
        catch {
            $paso.Estado = 'fallo'
            $paso.Resumen = 'Fallo inesperado: ' + $_.Exception.Message
            Write-RegistroRespaldo -Nivel 'ERROR' -Etapa 'menu' -Mensaje ('{0} / {1}: {2}' -f $estadoOp.Flujo, $paso.Id, $_.Exception.Message)
        }
        $paso.Fin = (Get-Date).ToString('s')
        if ($paso.Estado -eq 'fallo') { $parar = $true }
        Write-PasoDeOperacion -Estado $estadoOp -Confirm:$false
    }
}
catch {
    $estadoOp.Error = $_.Exception.Message
    try { Write-RegistroRespaldo -Nivel 'ERROR' -Etapa 'menu' -Mensaje ('{0}: {1}' -f $estadoOp.Flujo, $_.Exception.Message) }
    catch { Write-Verbose 'Sin registro para el fallo de la operacion.' }
}
finally {
    $estadoOp.Terminado = $true
    $estadoOp.Fin = (Get-Date).ToString('s')
    try {
        [pscustomobject]@{
            Flujo      = $estadoOp.Flujo
            Error      = $estadoOp.Error
            Pasos      = $estadoOp.Pasos
            Resultados = $resultados
        } | Export-Clixml -LiteralPath (Join-Path $Trabajo 'resultado.xml') -Depth 8
    }
    catch { $estadoOp.Error = ('{0} (y no se pudo guardar el resultado: {1})' -f $estadoOp.Error, $_.Exception.Message).Trim() }
    Write-PasoDeOperacion -Estado $estadoOp -Confirm:$false
}
