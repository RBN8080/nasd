#Requires -Version 5.1
<#
    vivo.ps1  -  Las operaciones del menu, en vivo: lanzarlas, seguirlas,
                 dejarlas en segundo plano, detenerlas y recuperarse.

    Contrato: 30_CLIENTE_RESPALDO.md secciones 10.1 y 10.2. Lo carga con punto
    tablero.ps1; no lleva param() para poder cargarse asi.

    POR QUE CADA OPCION ES UN OBJETIVO Y NO UN MECANISMO (2026-11-29). El
    responsable, mirando el menu: "si pico la opcion uno es que quiero hacer
    respaldo y ya". Tenia cuatro opciones -simular, ejecutar, verificar,
    actualizar- que eran pasos de una sola tarea. Lo que pesa:

      - Decidir cuesta mas cuantas mas opciones hay (Hick 1952; Hyman 1953),
        y la memoria de trabajo sostiene unas cuatro cosas a la vez (Cowan
        2001): ningun submenu pasa de tres opciones.
      - Una opcion por objetivo y los pasos dentro (Norman, The Design of
        Everyday Things, 2013; Cooper et al., About Face, 2014: "simular" y
        "actualizar" eran trabajo administrativo, no objetivos).
      - Confirmar SOLO lo que no se puede deshacer: una confirmacion que sale
        siempre se acepta sin leer (Akhawe y Felt, USENIX Security 2013;
        Anderson et al., CHI 2015). Respaldar no pregunta: es lo mismo que la
        tarea hace tres veces al dia sin nadie delante.

    POR QUE EN VIVO. Mas de diez segundos sin respuesta y la persona deja de
    saber si esto trabaja (Nielsen, Usability Engineering, 1993, limites de
    respuesta); una barra con porcentaje real la tranquiliza (Myers, CHI 1985)
    y ver el trabajo hecho aumenta la confianza en el resultado (Buell y
    Norton, Management Science 2011). Por eso: los pasos con su estado, la
    barra con su cifra y lo ultimo que paso, refrescados cada segundo. Es la
    "visibilidad del estado del sistema" de Nielsen (1994) y la ISO 9241-110.

    POR QUE SE PUEDE PARAR SIN MIEDO. La copia corre en su propio proceso
    (operacion.ps1). [0] vuelve al menu y la copia sigue sola: el menu no es
    quien copia. [D] la detiene; detenerla es lo mismo que un apagon, y para
    eso el motor ya esta hecho (Candea y Fox, "Crash-only software", 2003):
    queda anotado el corte, y la siguiente vez se arregla lo que quedo a medias
    antes de seguir (recuperar.ps1). Cuando algo falla, la pantalla ofrece
    reintentar -lo hecho no se repite- y ver que paso: el error se reconoce,
    se explica y tiene salida (Nielsen, heuristica 9).
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Remove-OperacionAntigua {
    <#
        .SYNOPSIS
            Borra las carpetas de operaciones terminadas de hace mas de una semana.
        .PARAMETER Raiz
            La carpeta operaciones\ de la carpeta de estado.
        .PARAMETER Dias
            Cuantos dias se conservan.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][string] $Raiz,
        [ValidateRange(1, 365)][int] $Dias = 7
    )
    if (-not (Test-Path -LiteralPath $Raiz -PathType Container)) { return }
    $limite = (Get-Date).AddDays(-$Dias)
    foreach ($d in @(Get-ChildItem -LiteralPath $Raiz -Directory -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt $limite })) {
        $pasos = Read-PasoDeOperacion -Trabajo $d.FullName
        [datetime] $iniPasos = [datetime]::MinValue
        if ($pasos -and -not $pasos.Terminado -and [datetime]::TryParse(('' + $pasos.Inicio), [ref]$iniPasos) -and
            (Test-ProcesoDeOperacion -Id ([int]$pasos.Pid) -Desde $iniPasos)) { continue }
        if ($PSCmdlet.ShouldProcess($d.FullName, 'Borrar operacion antigua')) {
            Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

function Test-ProcesoDeOperacion {
    <#
        .SYNOPSIS
            Dice si ese PID sigue vivo y es la operacion (no un PID reciclado).
        .DESCRIPTION
            TRAS UN APAGON LOS PID SE REPARTEN DE NUEVO, y un PowerShell
            cualquiera -el del icono, que no termina nunca- puede heredar el de
            una operacion que murio sin cerrar su pasos.json. Sin mirar cuando
            arranco, el menu la daria por viva para siempre. Una operacion
            arranca antes de anotar su Inicio; un proceso que arranco despues
            no es ella.
        .PARAMETER Id
            El identificador del proceso.
        .PARAMETER Desde
            Cuando dice la operacion que empezo. Si se da, el proceso tiene que
            haber arrancado antes (con unos segundos de margen).
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [int] $Id,
        [AllowNull()][Nullable[datetime]] $Desde = $null
    )
    if ($Id -le 0) { return $false }
    $p = Get-Process -Id $Id -ErrorAction SilentlyContinue
    if (-not $p) { return $false }
    if ($p.ProcessName -notmatch '^(powershell|pwsh)$') { return $false }
    if ($null -ne $Desde) {
        try { if ($p.StartTime -gt ([datetime]$Desde).AddSeconds(10)) { return $false } }
        catch { Write-Verbose "Sin hora de arranque para el pid ${Id}: $($_.Exception.Message)" }
    }
    return $true
}

function Read-PasoDeOperacion {
    <#
        .SYNOPSIS
            Lee pasos.json de una operacion. $null si no hay o no se lee.
        .PARAMETER Trabajo
            La carpeta de la operacion.
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param([AllowEmptyString()][string] $Trabajo)
    if (-not $Trabajo) { return $null }
    $ruta = Join-Path $Trabajo 'pasos.json'
    try {
        if (-not (Test-Path -LiteralPath $ruta -PathType Leaf)) { return $null }
        return (Get-Content -LiteralPath $ruta -Raw -Encoding UTF8 | ConvertFrom-Json)
    }
    catch { return $null }
}

function Read-ResultadoDeOperacion {
    <#
        .SYNOPSIS
            Lee resultado.xml de una operacion terminada. $null si no hay.
        .PARAMETER Trabajo
            La carpeta de la operacion.
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param([AllowEmptyString()][string] $Trabajo)
    if (-not $Trabajo) { return $null }
    $ruta = Join-Path $Trabajo 'resultado.xml'
    try {
        if (-not (Test-Path -LiteralPath $ruta -PathType Leaf)) { return $null }
        return (Import-Clixml -LiteralPath $ruta)
    }
    catch { return $null }
}

function Start-OperacionDeFondo {
    <#
        .SYNOPSIS
            Lanza una operacion del menu en su propio PowerShell 5.1, sin ventana.
        .DESCRIPTION
            Como la tarea programada: el motor se escribio y se probo contra
            5.1 y asi corre. La peticion viaja en un archivo y no en la linea de
            mando: la trampa del 2026-09-03 (un -Confirm:$false detras de -File
            que llegaba como texto) no puede repetirse si no hay nada que
            interpretar.
        .PARAMETER Flujo
            La operacion (operacion.ps1, Get-PasoDelFlujo).
        .PARAMETER Configuracion
            La configuracion vigente.
        .PARAMETER RutaConfiguracion
            La ruta del .jsonc, si no es la de 3-Config.
        .PARAMETER Opciones
            Lo que necesite el paso (p. ej. los archivos a reescribir).
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([psobject])]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('respaldo', 'copiafria', 'revisardisco', 'reparardisco', 'guardarvms', 'semilla')]
        [string] $Flujo,
        [Parameter(Mandatory)][psobject] $Configuracion,
        [AllowEmptyString()][string] $RutaConfiguracion = '',
        [hashtable] $Opciones = @{}
    )

    $carpeta = Get-CarpetaDeEstado -Configuracion $Configuracion
    $raiz = Join-Path $carpeta 'operaciones'
    if (-not $PSCmdlet.ShouldProcess($raiz, ('Lanzar la operacion {0}' -f $Flujo))) { return $null }
    try { Remove-OperacionAntigua -Raiz $raiz -Confirm:$false } catch { Write-Verbose "Limpieza omitida: $($_.Exception.Message)" }

    $inicio = Get-Date
    $trabajo = Join-Path $raiz ('{0:yyyyMMdd-HHmmss}-{1}' -f $inicio, $Flujo)
    New-Item -ItemType Directory -Path $trabajo -Force | Out-Null
    [pscustomobject]@{ Flujo = $Flujo; RutaConfiguracion = $RutaConfiguracion; Opciones = $Opciones } |
        Export-Clixml -LiteralPath (Join-Path $trabajo 'peticion.xml') -Depth 6

    $ps51 = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $guion = Join-Path $PSScriptRoot 'operacion.ps1'
    $argumentos = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}" -Trabajo "{1}"' -f $guion, $trabajo
    $proceso = Start-Process -FilePath $ps51 -ArgumentList $argumentos -WindowStyle Hidden -PassThru
    return [pscustomobject]@{ Trabajo = $trabajo; Pid = $proceso.Id; Flujo = $Flujo; Inicio = $inicio; Tipo = ''; Quien = 'el menu' }
}

function Get-OperacionEnCurso {
    <#
        .SYNOPSIS
            Lo que ya esta corriendo, venga de donde venga. $null si nada.
        .DESCRIPTION
            NO HAY CALLEJONES SIN SALIDA. Si una copia ya esta en marcha -la
            lanzo este menu y se volvio, la tarea programada o el disco al
            conectarse-, pulsar su opcion no la rechaza: la ensena en vivo. Es
            la puerta de Test-HayCorridaEnCurso, que solo decia que no.
        .PARAMETER Configuracion
            La configuracion vigente.
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param([Parameter(Mandatory)][psobject] $Configuracion)

    $carpeta = Get-CarpetaDeEstado -Configuracion $Configuracion
    $raiz = Join-Path $carpeta 'operaciones'
    if (Test-Path -LiteralPath $raiz -PathType Container) {
        foreach ($d in @(Get-ChildItem -LiteralPath $raiz -Directory -ErrorAction SilentlyContinue | Sort-Object -Property Name -Descending)) {
            $pasos = Read-PasoDeOperacion -Trabajo $d.FullName
            if (-not $pasos -or $pasos.Terminado) { continue }
            [datetime] $ini = Get-Date
            if (-not [datetime]::TryParse(('' + $pasos.Inicio), [ref]$ini)) { continue }
            if (-not (Test-ProcesoDeOperacion -Id ([int]$pasos.Pid) -Desde $ini)) { continue }
            return [pscustomobject]@{ Trabajo = $d.FullName; Pid = [int]$pasos.Pid; Flujo = '' + $pasos.Flujo; Inicio = $ini; Tipo = ''; Quien = 'el menu' }
        }
    }
    foreach ($archivo in @('EN_CURSO.lock', 'LABORATORIO.lock')) {
        $m = Get-MarcaDeCorrida -Carpeta $carpeta -Archivo $archivo
        if ($m.Existe -and $m.ProcesoVivo -and -not $m.Vieja) {
            $ini = if ($m.Inicio) { [datetime]$m.Inicio } else { Get-Date }
            return [pscustomobject]@{ Trabajo = ''; Pid = $m.Pid; Flujo = 'externa'; Inicio = $ini; Tipo = '' + $m.Tipo; Quien = 'fuera de este menu' }
        }
    }
    return $null
}

function Stop-OperacionDeFondo {
    <#
        .SYNOPSIS
            Detiene una operacion y deja el estado diciendo la verdad.
        .DESCRIPTION
            SE CORTA COMO UN APAGON, Y SE ANOTA COMO TAL. Se mata el arbol de
            procesos -PowerShell y su robocopy- y despues se hace a proposito lo
            que tras un apagon haria la siguiente corrida: anotar desde cuando
            hay que revisar (Write-CorteDeCorrida) y quitar las marcas.

            EL ESTADO QUEDA EN AMBAR, NO EN ROJO NI EN VERDE. Detener no es un
            fallo -lo pidio la persona- y tampoco es una copia terminada: lo ya
            copiado se queda y lo que falta se copia la proxima vez. El
            laboratorio es la excepcion y va en rojo: es un espejo, y la VM que
            iba subiendo quedo a medias en el NAS (Get-DestinoDelLaboratorio).
        .PARAMETER Operacion
            Lo que devuelven Start-OperacionDeFondo o Get-OperacionEnCurso.
        .PARAMETER Configuracion
            La configuracion vigente.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][psobject] $Operacion,
        [Parameter(Mandatory)][psobject] $Configuracion
    )

    $carpeta = Get-CarpetaDeEstado -Configuracion $Configuracion
    $marca = Get-MarcaDeCorrida -Carpeta $carpeta
    $marcaLab = Get-MarcaDeCorrida -Carpeta $carpeta -Archivo 'LABORATORIO.lock'
    $prog = Read-ProgresoDeOperacion -Carpeta $carpeta
    if (-not $PSCmdlet.ShouldProcess(('pid {0}' -f $Operacion.Pid), 'Detener la operacion')) { return }

    # taskkill /T por Start-Process y no con &: ni salida que redirigir ni la
    # trampa del canal de error de 5.1 (Invoke-Robocopy cuenta cual).
    Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\taskkill.exe') `
        -ArgumentList ('/PID {0} /T /F' -f $Operacion.Pid) -WindowStyle Hidden -Wait | Out-Null
    $reloj = [System.Diagnostics.Stopwatch]::StartNew()
    while ((Get-Process -Id $Operacion.Pid -ErrorAction SilentlyContinue) -and $reloj.Elapsed.TotalSeconds -lt 10) { Start-Sleep -Milliseconds 200 }

    $ahora = Get-Date
    if ($marca.Existe -and $marca.Pid -eq $Operacion.Pid) {
        if ($marca.Tipo -eq 'nodo' -and $marca.Inicio) {
            Write-CorteDeCorrida -Tipo 'nodo' -Desde $marca.Inicio -Carpeta $carpeta `
                -Detalle ('detenida por ti a las {0:HH:mm}' -f $ahora) -Confirm:$false
            Write-EstadoRespaldo -Estado 'Atencion' -Carpeta $carpeta -Datos @{ causa = 'detenida' } -Confirm:$false `
                -Detalle ('Copia al NAS detenida por ti a las {0:HH:mm}: lo ya copiado se queda. [1] la termina.' -f $ahora)
        }
        elseif ($marca.Tipo -eq 'disco' -and $marca.Inicio) {
            Write-CorteDeCorrida -Tipo 'disco' -Desde $marca.Inicio -Carpeta $carpeta `
                -Detalle ('detenida por ti a las {0:HH:mm}' -f $ahora) -Confirm:$false
            Write-EstadoDelDisco -Estado 'Atencion' -Origen 'manual' -Carpeta $carpeta -Confirm:$false `
                -Detalle ('DETENIDA por ti a las {0:HH:mm}: lo ya copiado se queda. [2] -> [1] la termina.' -f $ahora)
        }
        Exit-MarcaDeCorrida -Carpeta $carpeta -Confirm:$false
    }
    if ($marcaLab.Existe -and $marcaLab.Pid -eq $Operacion.Pid) {
        $eraGuardado = ($Operacion.Flujo -eq 'guardarvms') -or
            ($Operacion.Flujo -eq 'externa' -and -not ($marca.Existe -and $marca.Pid -eq $Operacion.Pid))
        if ($eraGuardado) {
            Write-EstadoDelLaboratorio -Estado 'Falla' -Metodo 'delta' -Carpeta $carpeta -Confirm:$false `
                -Detalle ('Guardado detenido por ti a las {0:HH:mm}: la VM que iba subiendo quedo a medias en el NAS. [3] -> [1] la termina.' -f $ahora)
        }
        Exit-MarcaDeCorrida -Carpeta $carpeta -Archivo 'LABORATORIO.lock' -Confirm:$false
        Remove-Item -LiteralPath (Join-Path $carpeta 'LABORATORIO.progreso') -Force -ErrorAction SilentlyContinue
    }
    if ($prog -and $prog.Pid -eq $Operacion.Pid) { Remove-ProgresoDeOperacion -Carpeta $carpeta -Forzar -Confirm:$false }

    $pasos = Read-PasoDeOperacion -Trabajo $Operacion.Trabajo
    if ($pasos) {
        foreach ($p in @($pasos.Pasos)) {
            if ($p.Estado -eq 'corriendo') { $p.Estado = 'detenido'; $p.Resumen = 'Detenido por ti'; $p.Fin = $ahora.ToString('s') }
            elseif ($p.Estado -eq 'pendiente') { $p.Estado = 'omitido' }
        }
        $pasos.Terminado = $true
        $pasos.Fin = $ahora.ToString('s')
        try { Set-ContenidoAtomico -Ruta (Join-Path $Operacion.Trabajo 'pasos.json') -Contenido ($pasos | ConvertTo-Json -Depth 5) -Confirm:$false }
        catch { Write-Verbose "No se pudo cerrar pasos.json: $($_.Exception.Message)" }
    }
    Write-RegistroRespaldo -Nivel 'ATENCION' -Etapa 'menu' `
        -Mensaje ('Operacion {0} (pid {1}) detenida por el usuario desde el menu.' -f $Operacion.Flujo, $Operacion.Pid)
}

function Get-NombreDeFase {
    <#
        .SYNOPSIS
            La fase del motor en palabras de la persona. Funcion pura.
        .PARAMETER Fase
            Lo que publica Write-ProgresoDeOperacion.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowEmptyString()][string] $Fase = '')
    switch ($Fase) {
        'midiendo'           { return 'revisando cambios' }
        'copiando'           { return 'copiando' }
        'verificando'        { return 'comprobando' }
        'auditando-disco'    { return 'revisando el disco' }
        'pasada-equipo'      { return 'del PC al disco' }
        'pasada-nodo'        { return 'del NAS al disco' }
        'pasada-laboratorio' { return 'VMs al disco' }
        'hasheando'          { return 'buscando cambios' }
        'escribiendo'        { return 'enviando' }
        default              { return $Fase }
    }
}

function Format-Duracion {
    <#
        .SYNOPSIS
            Una duracion en palabras cortas: "45 s", "3 min 05 s", "1 h 12 min".
        .PARAMETER Segundos
            Cuantos segundos.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([double] $Segundos)
    $s = [int][Math]::Max(0, [Math]::Round($Segundos))
    if ($s -lt 60) { return ('{0} s' -f $s) }
    if ($s -lt 3600) { return ('{0} min {1:00} s' -f [int][Math]::Floor($s / 60), ($s % 60)) }
    return ('{0} h {1:00} min' -f [int][Math]::Floor($s / 3600), [int][Math]::Floor(($s % 3600) / 60))
}

function Format-LineaDeProgreso {
    <#
        .SYNOPSIS
            La linea de avance del paso en curso, en texto plano. Funcion pura.
        .DESCRIPTION
            SIN PORCENTAJE FINGIDO. Si el motor sabe el total, barra y cifra;
            si no lo sabe -la Pi relee lo escrito, el disco sin medir-, la fase
            y lo que haya (archivos llevados, tiempo estimado), nunca un numero
            inventado. Es la regla de la seccion 10.2 aplicada a la barra.
        .PARAMETER Progreso
            Lo que devuelve Read-ProgresoDeOperacion.
        .PARAMETER Unicode
            Bloques o almohadillas en la barra.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()][psobject] $Progreso = $null,
        [bool] $Unicode = $false
    )
    if (-not $Progreso -or -not $Progreso.Activo) { return '' }
    $sep = ' - '
    $partes = New-Object System.Collections.Generic.List[string]
    [void]$partes.Add((Get-NombreDeFase -Fase ('' + $Progreso.Fase)))
    if ([long]$Progreso.Totales -gt 0) {
        $barra = Format-BarraDeProgreso -Porcentaje ([int]$Progreso.Porcentaje) -Ancho 16 -Unicode $Unicode
        [void]$partes.Add(('{0} {1} %' -f $barra, [int]$Progreso.Porcentaje))
        $cuenta = switch ('' + $Progreso.Unidad) {
            'bytes'    { '{0} de {1}' -f (Format-BytesDelLaboratorio -Bytes ([long]$Progreso.Hechos)), (Format-BytesDelLaboratorio -Bytes ([long]$Progreso.Totales)) }
            'archivos' { '{0} de {1} archivos' -f $Progreso.Hechos, $Progreso.Totales }
            'raices'   { '{0} de {1} raices' -f $Progreso.Hechos, $Progreso.Totales }
            default    { '{0} de {1}' -f $Progreso.Hechos, $Progreso.Totales }
        }
        [void]$partes.Add($cuenta)
    }
    $esLab = ('' + $Progreso.Operacion) -like 'laboratorio*'
    if ($esLab -and $Progreso.Objetivo) { [void]$partes.Add(('' + $Progreso.Objetivo)) }
    if ($Progreso.Elemento) { [void]$partes.Add(('' + $Progreso.Elemento)) }
    if ($Progreso.Detalle) { [void]$partes.Add(('' + $Progreso.Detalle)) }
    if ([double]$Progreso.TasaMBs -gt 0.05) {
        [void]$partes.Add([string]::Format([System.Globalization.CultureInfo]::InvariantCulture, '{0:0.0} MB/s', [double]$Progreso.TasaMBs))
    }
    if ([int]$Progreso.EtaSegundos -gt 0) {
        # Una estimacion se dice redonda: "2 min 10 s" promete una precision que
        # una ETA no tiene (Harrison et al., UIST 2007).
        $eta = [int]$Progreso.EtaSegundos
        $texto = if ($eta -lt 90) { '{0} s' -f $eta }
        elseif ($eta -lt 5400) { '{0} min' -f [int][Math]::Ceiling($eta / 60.0) }
        else { [string]::Format([System.Globalization.CultureInfo]::InvariantCulture, '{0:0.0} h', ($eta / 3600.0)) }
        [void]$partes.Add(('quedan ~{0}' -f $texto))
    }
    return ($partes -join $sep)
}

function Get-ActividadReciente {
    <#
        .SYNOPSIS
            Las ultimas lineas del registro de hoy desde que empezo la operacion.
        .DESCRIPTION
            Lo que el motor ya escribe en el registro del dia, sin inventar otro
            canal: es lo que se leeria a mano. Sin la lista de huerfanos ni la
            linea de cadencia, que repiten lo que el tablero ya dice, y sin la
            ruta de destino, que no cabe y no dice nada nuevo.
        .PARAMETER Configuracion
            La configuracion vigente.
        .PARAMETER Desde
            Solo lo escrito a partir de ese momento.
        .PARAMETER Maximo
            Cuantas lineas.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion,
        [datetime] $Desde = [datetime]::MinValue,
        [ValidateRange(1, 200)][int] $Maximo = 3
    )
    $salida = New-Object System.Collections.Generic.List[string]
    try {
        $archivo = Join-Path (Get-CarpetaDeRegistro -Configuracion $Configuracion) ('respaldo-{0:yyyy-MM-dd}.log' -f (Get-Date))
        if (-not (Test-Path -LiteralPath $archivo -PathType Leaf)) { return $salida.ToArray() }
        $limite = $Desde.AddSeconds(-2)
        foreach ($l in @(Get-Content -LiteralPath $archivo -Tail ([Math]::Max(80, $Maximo * 4)) -Encoding UTF8 -ErrorAction SilentlyContinue)) {
            if ($l -notmatch '^(\S+)\s+(\S+)\s+(\S+)\s+(.*)$') { continue }
            [datetime] $t = [datetime]::MinValue
            if (-not [datetime]::TryParse($Matches[1], [ref]$t) -or $t -lt $limite) { continue }
            $nivel = $Matches[2]; $etapa = $Matches[3]; $msg = $Matches[4]
            if ($etapa -in @('huerfano', 'cadencia')) { continue }
            $msg = $msg -replace ' -> \\\\\S+', ''
            $pre = if ($nivel -in @('OK', 'INFO')) { '' } else { $nivel + ': ' }
            $salida.Add(('{0:HH:mm:ss}  {1}{2}' -f $t, $pre, $msg))
        }
    }
    catch { Write-Verbose "Sin actividad reciente: $($_.Exception.Message)" }
    $todo = $salida.ToArray()
    if ($todo.Count -le $Maximo) { return $todo }
    return @($todo | Select-Object -Last $Maximo)
}

function Format-VistaEnVivo {
    <#
        .SYNOPSIS
            Las lineas de la vista en vivo, ya decididas. Funcion pura.
        .DESCRIPTION
            Devuelve objetos { Texto, Tono } en texto plano: el color lo pone
            quien pinta (Show-VistaEnVivo) y las pruebas pueden mirar el
            contenido sin secuencias de escape.
        .PARAMETER Vista
            Titulo, Inicio, Ahora, Pasos, Progreso, Actividad, Teclas y Nota.
        .PARAMETER Unicode
            Simbolos y barra en Unicode o en ASCII.
        .PARAMETER Alto
            Cuantas lineas caben (0, sin limite). Si no caben, se recorta
            primero lo ultimo del registro y la nota; los pasos y las teclas
            no se pierden nunca.
    #>
    [CmdletBinding()]
    [OutputType([psobject[]])]
    param(
        [Parameter(Mandatory)][psobject] $Vista,
        [bool] $Unicode = $false,
        [ValidateRange(0, 1000)][int] $Alto = 0
    )

    $lineas = New-Object System.Collections.Generic.List[psobject]
    $agregar = { param($Texto, $Tono) $lineas.Add([pscustomobject]@{ Texto = ('' + $Texto); Tono = $Tono }) }
    $fijas = 3 + 2 * @($Vista.Pasos).Count + $(if ($Vista.Teclas) { 2 } else { 0 })
    $libres = if ($Alto -gt 0) { [Math]::Max(0, $Alto - $fijas) } else { [int]::MaxValue }
    $simbolo = @{
        hecho     = $(if ($Unicode) { [string][char]0x2713 } else { 'ok' })
        aviso     = '!!'
        fallo     = $(if ($Unicode) { [string][char]0x2717 } else { 'xx' })
        corriendo = $(if ($Unicode) { [string][char]0x25B6 } else { '>>' })
        pendiente = $(if ($Unicode) { [string][char]0x00B7 } else { '..' })
        omitido   = '--'
        detenido  = $(if ($Unicode) { [string][char]0x25A0 } else { '[]' })
    }
    $tono = @{ hecho = 'Verde'; aviso = 'Ambar'; fallo = 'Rojo'; corriendo = 'Valor'; pendiente = 'Tenue'; omitido = 'Tenue'; detenido = 'Ambar' }

    & $agregar ('  ' + $Vista.Titulo) 'Titulo'
    $lleva = Format-Duracion -Segundos (([datetime]$Vista.Ahora) - ([datetime]$Vista.Inicio)).TotalSeconds
    & $agregar ('  Empezo a las {0:HH:mm:ss} - lleva {1}' -f ([datetime]$Vista.Inicio), $lleva) 'Tenue'
    & $agregar '' 'Tenue'

    $n = 0
    foreach ($p in @($Vista.Pasos)) {
        $n++
        $estado = '' + $p.Estado
        if (-not $simbolo.ContainsKey($estado)) { $estado = 'pendiente' }
        & $agregar ('  {0,-2} {1}. {2}' -f $simbolo[$estado], $n, $p.Titulo) $tono[$estado]
        if ($estado -eq 'corriendo') {
            $lineaProg = Format-LineaDeProgreso -Progreso $Vista.Progreso -Unicode $Unicode
            if ($lineaProg) { & $agregar ('        ' + $lineaProg) 'Verde' }
            else { & $agregar '        trabajando...' 'Tenue' }
        }
        elseif ($p.Resumen) {
            $tonoRes = if ($estado -in @('fallo', 'aviso', 'detenido')) { $tono[$estado] } else { 'Tenue' }
            & $agregar ('        ' + $p.Resumen) $tonoRes
        }
    }

    $actividad = @($Vista.Actividad)
    $caben = [Math]::Min($actividad.Count, $libres - 2)
    if ($caben -gt 0) {
        & $agregar '' 'Tenue'
        & $agregar '  Lo ultimo:' 'Tenue'
        foreach ($a in @($actividad | Select-Object -Last $caben)) { & $agregar ('    ' + $a) 'Tenue' }
        $libres -= ($caben + 2)
    }
    if ($Vista.Nota -and $libres -ge 2) {
        & $agregar '' 'Tenue'
        & $agregar ('  ' + $Vista.Nota) 'Tenue'
    }
    if ($Vista.Teclas) {
        & $agregar '' 'Tenue'
        & $agregar ('  ' + $Vista.Teclas) 'Valor'
    }
    return $lineas.ToArray()
}

function Show-VistaEnVivo {
    <#
        .SYNOPSIS
            Pinta las lineas en su sitio, sin borrar la pantalla: sin parpadeo.
        .DESCRIPTION
            Cada linea se escribe sobre la anterior y se rellena hasta el ancho;
            las que sobran del cuadro anterior se limpian. Es el redibujo en el
            sitio del tablero (ESC[H), con la API de consola para que valga
            tambien sin secuencias VT.
        .PARAMETER Lineas
            Lo que devuelve Format-VistaEnVivo.
        .PARAMETER Arriba
            La fila de la consola donde empieza.
        .PARAMETER Previas
            Cuantas lineas pinto el cuadro anterior.
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][psobject[]] $Lineas,
        [int] $Arriba = 0,
        [int] $Previas = 0
    )
    $p = $script:Paleta
    $ancho = [Math]::Max(40, [Console]::WindowWidth - 1)
    $alto = [Math]::Max(5, [Console]::WindowTop + [Console]::WindowHeight - $Arriba - 1)
    $visibles = @($Lineas | Select-Object -First $alto)
    $total = [Math]::Max($visibles.Count, [Math]::Min($Previas, $alto))
    for ($i = 0; $i -lt $total; $i++) {
        [Console]::SetCursorPosition(0, $Arriba + $i)
        if ($i -lt $visibles.Count) {
            $texto = Limit-Texto -Texto ('' + $visibles[$i].Texto) -Maximo $ancho
            $color = if ($p.ContainsKey('' + $visibles[$i].Tono)) { $p['' + $visibles[$i].Tono] } else { '' }
            if ($visibles[$i].Tono -eq 'Titulo') { $color = $p.Fuerte + $p.Titulo }
            [Console]::Write($color + $texto.PadRight($ancho) + $p.Fin)
        }
        else { [Console]::Write(' ' * $ancho) }
    }
    [Console]::SetCursorPosition(0, $Arriba + $visibles.Count)
    return $visibles.Count
}

function Read-ConfirmacionEnVivo {
    <#
        .SYNOPSIS
            Una pregunta de si o no dentro de la vista en vivo. Enter = no.
        .PARAMETER Pregunta
            Lo que se pregunta, con lo que pasa si se dice que si.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)][string] $Pregunta)
    $p = $script:Paleta
    [Console]::WriteLine('')
    [Console]::WriteLine(('  {0}{1}{2}' -f $p.Ambar, $Pregunta, $p.Fin))
    [Console]::Write(('  {0}[S]{1} si    {0}[Enter]{1} no, seguir  ' -f ($p.Fuerte + $p.Valor), $p.Fin))
    while ($true) {
        $k = [Console]::ReadKey($true)
        if ($k.Key -eq [ConsoleKey]::Enter -or $k.Key -eq [ConsoleKey]::Escape) { return $false }
        $c = ('' + $k.KeyChar).ToUpperInvariant()
        if ($c -eq 'S') { return $true }
        if ($c -eq 'N' -or $c -eq '0') { return $false }
    }
}

function Get-PasoExterno {
    <#
        .SYNOPSIS
            Un paso de mentira para seguir una copia que no lanzo este menu.
        .PARAMETER Operacion
            Lo que devuelve Get-OperacionEnCurso.
        .PARAMETER Vivo
            Si sigue corriendo.
        .PARAMETER Configuracion
            Para leer como quedo cuando termine.
    #>
    [CmdletBinding()]
    [OutputType([psobject[]])]
    param(
        [Parameter(Mandatory)][psobject] $Operacion,
        [bool] $Vivo = $true,
        [Parameter(Mandatory)][psobject] $Configuracion
    )
    $titulo = switch ($Operacion.Tipo) {
        'nodo'         { 'Respaldo al NAS (lo lanzo la tarea programada)' }
        'disco'        { 'Copia al disco frio (empezo sola al conectar el disco)' }
        'verificacion' { 'Comprobacion contra el NAS' }
        'laboratorio'  { 'Guardado de las VMs (lo lanzo el automatismo)' }
        default        { 'Copia en marcha' }
    }
    $inicio = ([datetime]$Operacion.Inicio).ToString('s')
    if ($Vivo) { return @([pscustomobject]@{ Id = 'externa'; Titulo = $titulo; Estado = 'corriendo'; Resumen = ''; Inicio = $inicio; Fin = '' }) }
    $e = Read-EstadoRespaldo -Carpeta (Get-CarpetaDeEstado -Configuracion $Configuracion)
    $pref = switch ($Operacion.Tipo) { 'disco' { 'disco_' } 'laboratorio' { 'laboratorio_' } default { '' } }
    $est = '' + $e[$pref + 'estado']
    $det = '' + $e[$pref + 'detalle']
    $marca = switch ($est) { 'Protegido' { 'hecho' } 'Falla' { 'fallo' } 'Atencion' { 'aviso' } default { 'hecho' } }
    return @([pscustomobject]@{ Id = 'externa'; Titulo = $titulo; Estado = $marca; Resumen = $det; Inicio = $inicio; Fin = (Get-Date).ToString('s') })
}

function Watch-OperacionEnVivo {
    <#
        .SYNOPSIS
            Sigue una operacion en vivo hasta que termina, se deja en segundo
            plano o se detiene.
        .DESCRIPTION
            Refresca cada segundo y atiende el teclado cada 100 ms. Sin consola
            de verdad (pruebas, salida redirigida) no pinta: espera y devuelve.
        .PARAMETER Operacion
            Lo que devuelven Start-OperacionDeFondo o Get-OperacionEnCurso.
        .PARAMETER Titulo
            El nombre de la operacion para la persona.
        .PARAMETER Configuracion
            La configuracion vigente.
        .PARAMETER Cabecera
            La ruta de la vista (la misma de Write-CabeceraDeVista).
        .PARAMETER SoloLectura
            No escribe nada: [0] la cancela en vez de dejarla en segundo plano.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute(
        'PSReviewUnusedParameter', 'Titulo',
        Justification = 'Se usa dentro del scriptblock $pintar, que el analizador no sigue.')]
    [CmdletBinding()]
    [OutputType([psobject])]
    param(
        [Parameter(Mandatory)][psobject] $Operacion,
        [Parameter(Mandatory)][string] $Titulo,
        [Parameter(Mandatory)][psobject] $Configuracion,
        [string] $Cabecera = '',
        [switch] $SoloLectura
    )

    $carpeta = Get-CarpetaDeEstado -Configuracion $Configuracion
    $externa = [string]::IsNullOrEmpty($Operacion.Trabajo)
    $teclas = if ($SoloLectura) { '[0] cancelar y volver (no ha escrito nada)' } else { '[0] volver al menu (sigue sola)    [D] detener' }
    $nota = if ($SoloLectura) { '' } else { 'Puedes cerrar esta ventana: la operacion sigue y el tablero la ensena.' }
    $interactiva = Test-ConsolaInteractiva
    $final = 'Terminada'
    $arriba = 0
    $previas = 0
    $ancho = 0
    $u = [bool]$script:Capacidades.Unicode

    $pintar = {
        param($Pasos, $Vivo)
        $vista = [pscustomobject]@{
            Titulo    = $Titulo
            Inicio    = $Operacion.Inicio
            Ahora     = Get-Date
            Pasos     = $Pasos
            Progreso  = $(if ($Vivo) { Read-ProgresoDeOperacion -Carpeta $carpeta } else { $null })
            Actividad = @(Get-ActividadReciente -Configuracion $Configuracion -Desde $Operacion.Inicio -Maximo 4)
            Teclas    = $(if ($Vivo) { $teclas } else { '' })
            Nota      = $(if ($Vivo) { $nota } else { '' })
        }
        $alto = [Math]::Max(8, [Console]::WindowTop + [Console]::WindowHeight - $script:ArribaVivo - 1)
        $lineas = Format-VistaEnVivo -Vista $vista -Unicode $u -Alto $alto
        $script:PreviasVivo = Show-VistaEnVivo -Lineas $lineas -Arriba $script:ArribaVivo -Previas $script:PreviasVivo
    }
    $leerPasos = {
        if ($externa) { return (Get-PasoExterno -Operacion $Operacion -Vivo (Test-ProcesoDeOperacion -Id $Operacion.Pid -Desde $Operacion.Inicio) -Configuracion $Configuracion) }
        $pj = Read-PasoDeOperacion -Trabajo $Operacion.Trabajo
        if ($pj) { return @($pj.Pasos) }
        return @([pscustomobject]@{ Id = 'preparando'; Titulo = 'Preparando...'; Estado = 'corriendo'; Resumen = ''; Inicio = ''; Fin = '' })
    }

    $cursorVisible = $true
    try {
        if ($interactiva) {
            try { $cursorVisible = [Console]::CursorVisible; [Console]::CursorVisible = $false } catch { $cursorVisible = $true }
            Clear-PantallaInteractiva
            if ($Cabecera) { Write-CabeceraDeVista -Titulo $Cabecera }
            $arriba = [Console]::CursorTop
            $ancho = [Console]::WindowWidth
        }
        $script:ArribaVivo = $arriba
        $script:PreviasVivo = $previas

        $reloj = [System.Diagnostics.Stopwatch]::StartNew()
        $primera = $true
        while ($true) {
            $vivo = Test-ProcesoDeOperacion -Id $Operacion.Pid -Desde $Operacion.Inicio
            if (-not $vivo) { break }
            if (-not $interactiva) { Start-Sleep -Milliseconds 500; continue }

            if ($primera -or $reloj.ElapsedMilliseconds -ge 1000) {
                $primera = $false
                $reloj.Restart()
                if ([Console]::WindowWidth -ne $ancho) {
                    # La ventana cambio de tamano: se repinta entera una vez.
                    $ancho = [Console]::WindowWidth
                    Clear-PantallaInteractiva
                    if ($Cabecera) { Write-CabeceraDeVista -Titulo $Cabecera }
                    $script:ArribaVivo = [Console]::CursorTop
                    $script:PreviasVivo = 0
                }
                & $pintar (& $leerPasos) $true
            }
            if ([Console]::KeyAvailable) {
                $k = [Console]::ReadKey($true)
                $c = ('' + $k.KeyChar).ToUpperInvariant()
                $volver = ($c -eq '0' -or $k.Key -eq [ConsoleKey]::Escape)
                if ($volver -and -not $SoloLectura) { $final = 'SegundoPlano'; break }
                $detener = ($c -eq 'D') -or ($volver -and $SoloLectura)
                if ($detener) {
                    $pregunta = if ($SoloLectura) { 'Cancelar la comprobacion? No se ha escrito nada.' }
                    else { 'Detener ahora? Lo ya copiado se queda; la proxima vez se arregla lo que quede a medias y se termina.' }
                    if (Read-ConfirmacionEnVivo -Pregunta $pregunta) {
                        Stop-OperacionDeFondo -Operacion $Operacion -Configuracion $Configuracion -Confirm:$false
                        $final = 'Detenida'
                        break
                    }
                    # Se repinta encima de la pregunta.
                    Clear-PantallaInteractiva
                    if ($Cabecera) { Write-CabeceraDeVista -Titulo $Cabecera }
                    $script:ArribaVivo = [Console]::CursorTop
                    $script:PreviasVivo = 0
                    $primera = $true
                }
            }
            Start-Sleep -Milliseconds 100
        }

        $resultado = $null
        $pasosFinales = & $leerPasos
        if (-not $externa) {
            # El proceso acaba de salir: el resultado puede tardar un instante en
            # quedar escrito del todo.
            $espera = [System.Diagnostics.Stopwatch]::StartNew()
            while ($final -eq 'Terminada' -and $espera.Elapsed.TotalSeconds -lt 5) {
                $pj = Read-PasoDeOperacion -Trabajo $Operacion.Trabajo
                if ($pj -and $pj.Terminado) { $pasosFinales = @($pj.Pasos); break }
                Start-Sleep -Milliseconds 200
            }
            $resultado = Read-ResultadoDeOperacion -Trabajo $Operacion.Trabajo
        }
        if ($interactiva -and $final -ne 'SegundoPlano') {
            if ($final -eq 'Detenida') {
                Clear-PantallaInteractiva
                if ($Cabecera) { Write-CabeceraDeVista -Titulo $Cabecera }
                $script:ArribaVivo = [Console]::CursorTop
                $script:PreviasVivo = 0
                $pj = Read-PasoDeOperacion -Trabajo $Operacion.Trabajo
                if ($pj) { $pasosFinales = @($pj.Pasos) }
            }
            & $pintar $pasosFinales $false
        }
        return [pscustomobject]@{ Final = $final; Pasos = @($pasosFinales); Resultado = $resultado }
    }
    finally {
        if ($interactiva) { try { [Console]::CursorVisible = $cursorVisible } catch { Write-Verbose 'Cursor sin restaurar.' } }
    }
}

function Read-OpcionDeRecuperacion {
    <#
        .SYNOPSIS
            Despues de un fallo: reintentar, ver que paso o volver.
        .DESCRIPTION
            REINTENTAR ES SEGURO, Y POR ESO ES LA PRIMERA OPCION. Todo lo que
            hace el motor se puede repetir sin estropear nada: robocopy solo
            copia lo que falta, el laboratorio solo envia los bloques que no
            estan confirmados y lo cortado se arregla antes de seguir.
        .PARAMETER Configuracion
            La configuracion vigente.
        .PARAMETER Desde
            Desde cuando mirar el registro.
        .PARAMETER Volver
            Que dice la opcion de salida.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion,
        [datetime] $Desde = (Get-Date),
        [string] $Volver = 'volver'
    )
    if (-not (Test-ConsolaInteractiva)) { return 'Volver' }
    $p = $script:Paleta
    while ($true) {
        Write-Linea ' '
        Write-Linea ('   {0}[1]{1} Reintentar (retoma donde se quedo; lo ya hecho no se repite)' -f ($p.Fuerte + $p.Valor), $p.Fin)
        Write-Linea ('   {0}[2]{1} Ver que paso (registro de hoy)' -f ($p.Fuerte + $p.Valor), $p.Fin)
        Write-Linea ('   {0}[0 / Enter]{1} {2}' -f ($p.Fuerte + $p.Valor), $p.Fin, $Volver)
        Write-Linea ' '
        $r = ('' + (Read-Host '   accion')).Trim()
        if ($r -eq '1') { return 'Reintentar' }
        if ($r -ne '2') { return 'Volver' }
        Write-Linea ' '
        $lineas = @(Get-ActividadReciente -Configuracion $Configuracion -Desde $Desde -Maximo 20)
        if ($lineas.Count -eq 0) { Write-Linea ('   {0}El registro de hoy no tiene nada desde que empezo.{1}' -f $p.Tenue, $p.Fin) }
        foreach ($l in $lineas) { Write-Linea ('   ' + $l) }
        Write-Linea ('   {0}Completo en: {1}{2}' -f $p.Tenue, (Join-Path (Get-CarpetaDeRegistro -Configuracion $Configuracion) ('respaldo-{0:yyyy-MM-dd}.log' -f (Get-Date))), $p.Fin)
    }
}
