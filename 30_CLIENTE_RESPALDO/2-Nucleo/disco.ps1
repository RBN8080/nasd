#Requires -Version 5.1
<#
    .SYNOPSIS
        Las DOS pasadas al disco frio. Siempre aditivas, sin excepcion.

    .DESCRIPTION
        Contrato: 30_CLIENTE_RESPALDO.md secciones 6, 6.1, 6.2 y 6.2.bis.
        Criterios de aceptacion 7, 7b, 7c y 7d.

        EL DISCO TIENE DOS ORIGENES, NO UNO, y esa correccion salio de un hecho
        que aporto el responsable: las fotos del telefono se suben DIRECTAMENTE
        al nodo y nunca pasan por el equipo. Si el disco se sincronizara solo
        desde el equipo, esas fotos tendrian dos copias -telefono y nodo- ambas
        en la misma casa.

          equipo -> disco    lo que nace en el equipo, clases A y B
          nodo   -> disco    los arboles que SOLO existen en el nodo

        SIEMPRE ADITIVO, TODA CLASE, SIN EXCEPCION. Es la ultima red: un borrado
        que llegue hasta aqui ya no tiene de donde volver. Aqui NO se espeja
        aunque la raiz sea clase B en el nodo; eso es deliberado y es la
        diferencia entre respaldo y sincronizacion.

        LA INDEPENDENCIA ENTRE COPIAS SE SOSTIENE POR EL MODO, NO POR EL ORIGEN.
        Una corrupcion del nodo podria anadir basura al disco, pero no puede
        destruir lo que ya esta bien. Esa es la razon por la que traer datos del
        nodo no rompe la regla 3-2-1.

        DOS CONDICIONES QUE EL IMPLEMENTADOR NO PUEDE PASAR POR ALTO (seccion 6.2):

          1. La pasada nodo -> disco necesita EL NODO ALCANZABLE **Y** EL DISCO
             CONECTADO A LA VEZ. El equipo es quien orquesta: lee del recurso
             compartido y escribe al disco.

          2. Si el disco esta pero el nodo no responde, corre SOLO la pasada
             equipo -> disco Y LO DICE. NUNCA declarar "al dia" una copia fria a
             la que le falto la mitad. Esta funcion devuelve `Completa = $false`
             en ese caso, y quien lo ignore esta mintiendo a proposito.

        EL PRIMER NIVEL DEL DISCO ES EL NOMBRE DE LA MAQUINA (seccion 6.2.bis).
        Con eso las dos pasadas tienen una raiz cada una y NO PUEDEN PISARSE
        JAMAS: equipo bajo EQUIPO-01\, nodo bajo NODO-01\. Es una propiedad de
        seguridad, no una preferencia estetica.

        EL DISCO SE RECONOCE POR SU FIRMA, NUNCA POR LETRA NI POR CAJA (seccion
        6.1, ADR-0102), y la confirmacion es el archivo centinela en su raiz. Los
        dos criterios, y los dos tienen que pasar: es como el criterio 7b
        -"conectar otro disco USB cualquiera"- se resuelve sin depender de que
        nadie renombre nada.

    .PARAMETER RutaConfiguracion
        Configuracion a usar. Por omision la de 3-Config.

    .PARAMETER SoloSimular
        Hace las guardas y la comparacion en seco, y no copia.

    .PARAMETER OmitirNodo
        Corre solo la pasada equipo -> disco. La copia queda declarada INCOMPLETA.

    .PARAMETER DesdeAutomatismo
        La lanzo la tarea NasRespaldo-DiscoFrio (al enchufar el disco o tras una
        corrida programada). Si el disco no esta conectado, si ya hay otra
        corrida viva o si el antirebote esta vigente, sale limpio sin ruido ni
        tocar ESTADO.txt.

    .PARAMETER OmitirLaboratorio
        Omite la pasada del laboratorio (Pasada C) aunque este declarada.

    .EXAMPLE
        .\disco.ps1 -SoloSimular
        .\disco.ps1
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
[OutputType([psobject])]
param(
    [ValidateNotNullOrEmpty()]
    [string] $RutaConfiguracion,

    [switch] $SoloSimular,

    [switch] $OmitirNodo,

    [switch] $DesdeAutomatismo,

    [switch] $OmitirLaboratorio
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. "$PSScriptRoot\comun.ps1"
. "$PSScriptRoot\clasificar.ps1"

function Invoke-PasadaAlDisco {
    <#
        .SYNOPSIS
            Copia un conjunto de raices al disco. SIEMPRE en modo aditivo.
        .DESCRIPTION
            La clase de la raiz NO decide el modo aqui: al disco todo va
            aditivo, "sin excepcion", porque es la ultima red (seccion 6). Lo
            que la clase decide es el modo hacia el NODO, no hacia el disco.
        .PARAMETER Raices
            Las raices ya resueltas.
        .PARAMETER RaizDestino
            F:\EQUIPO-01 o F:\NODO-01, ya con el nombre de maquina.
        .PARAMETER Traducciones
            La tabla de/a que corresponda a esta pasada.
        .PARAMETER Simular
            No copia: solo mide.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    [OutputType([psobject[]])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][psobject[]] $Raices,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string] $RaizDestino,
        [Parameter(Mandatory)][psobject[]] $Traducciones,
        [switch] $Simular,
        [AllowEmptyString()][string] $CarpetaEstado = '',
        [AllowEmptyString()][string] $NombrePasada = 'copiando'
    )

    $resultados = New-Object System.Collections.Generic.List[psobject]
    $idxPasada = 0
    $totalPasada = @($Raices).Count
    foreach ($r in $Raices) {
        $idxPasada++
        if (-not $Simular -and $CarpetaEstado) {
            Write-ProgresoDeOperacion -Operacion 'disco' -Fase $NombrePasada -Objetivo 'Disco frio' `
                -Elemento (Split-Path -Path $r.Ruta -Leaf) -Hechos ($idxPasada - 1) -Totales $totalPasada `
                -Unidad 'raices' -Carpeta $CarpetaEstado -Confirm:$false
        }
        $destino = Get-RutaEnDestino -RutaOrigen $r.Ruta -RaizDestino $RaizDestino -Traducciones $Traducciones

        if ($Simular) {
            $seco = Invoke-Robocopy -Origen $r.Ruta -Destino $destino -Clase 'A' -SoloListar
            $resultados.Add([pscustomobject]@{
                Origen = $r.Ruta; Destino = $destino; Simulado = $true
                NumACopiar = $seco.NumACopiar; NumABorrar = $seco.NumABorrar
                Codigo = $seco.Codigo; Correcto = $seco.Correcto
                SinClasificar = $seco.SinClasificar
            })
            continue
        }

        if (-not $PSCmdlet.ShouldProcess($r.Ruta, "Copiar al disco frio en $destino")) { continue }
        # EL AVANCE DENTRO DE LA RAIZ. Al disco no se mide antes de copiar, asi
        # que no hay total: se dice cuantos archivos lleva esta raiz, que basta
        # para ver que se mueve en una raiz de una hora (seccion 10.2).
        $avance = $null
        if ($CarpetaEstado) {
            $hojaP = Split-Path -Path $r.Ruta -Leaf
            $hechosP = $idxPasada - 1
            $avance = {
                param($n)
                Write-ProgresoDeOperacion -Operacion 'disco' -Fase $NombrePasada -Objetivo 'Disco frio' `
                    -Elemento $hojaP -Hechos $hechosP -Totales $totalPasada -Unidad 'raices' `
                    -Detalle ('{0} archivos en esta raiz' -f $n) -Carpeta $CarpetaEstado -Confirm:$false
            }.GetNewClosure()
        }
        # UN SOLO HILO: con /MT las lineas "*Archivo EXTRA" del disco salian
        # partidas y daban por FALLO una copia hecha (Invoke-Robocopy). El disco
        # es un solo cabezal por USB: ocho hilos no le compran gran cosa.
        $res = Invoke-Robocopy -Origen $r.Ruta -Destino $destino -Clase 'A' -UnSoloHilo -AlAvanzar $avance
        $resultados.Add($res)

        if ($res.Correcto) {
            Write-RegistroRespaldo -Etapa 'disco' -Mensaje "OK $($r.Ruta) -> $destino (robocopy $($res.Codigo), $($res.NumACopiar) archivos)"
        }
        else {
            Write-RegistroRespaldo -Nivel 'ERROR' -Etapa 'disco' -Mensaje "FALLO $($r.Ruta) -> $destino (robocopy $($res.Codigo))"
        }
    }
    return $resultados.ToArray()
}

function Get-VeredictoDelDisco {
    <#
        .SYNOPSIS
            Que se puede afirmar de una copia fria, y con que estado se anota.
        .DESCRIPTION
            EL ORDEN IMPORTA. Una raiz que no se dio por buena pesa mas que la
            pasada del nodo que falto, y las dos pesan mas que el numero de
            archivos. El 2026-10-18 el tablero dijo "COMPLETA" justo debajo de
            "FALLO C:\dev": solo se miraba si el nodo habia respondido.
        .PARAMETER Copias
            Los resultados de las dos pasadas, sin nulos.
        .PARAMETER Completa
            Si corrieron las dos pasadas.
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][psobject[]] $Copias,
        [Parameter(Mandatory)][bool] $Completa,
        [AllowNull()][psobject] $Laboratorio = $null
    )

    $fallidas = @($Copias | Where-Object { -not $_.Correcto } | ForEach-Object { '' + $_.Origen })
    $copiados = 0
    foreach ($c in $Copias) { $copiados += [int]$c.NumACopiar }
    # El laboratorio cuenta como una raiz mas. Si fallo de verdad, es FALLA; si
    # solo se difirio (VMs encendidas), cae en INCOMPLETA mas abajo.
    if ($Laboratorio) {
        if ($Laboratorio.Abortada -or $Laboratorio.Estado -eq 'Falla') { $fallidas += ('laboratorio: ' + $Laboratorio.Motivo) }
        else { $copiados += @($Laboratorio.Archivos | Where-Object { $_.Estado -eq 'Enviado' }).Count }
    }

    if ($fallidas.Count -gt 0) {
        $estado  = 'Falla'
        $detalle = 'CON FALLOS: {0} de {1} raices sin dar por buenas ({2}). Ver el registro de hoy' -f `
            $fallidas.Count, @($Copias).Count, ($fallidas -join ', ')
    }
    elseif (-not $Completa -or ($Laboratorio -and -not $Laboratorio.Correcto)) {
        # UNA COPIA FRIA A LA QUE LE FALTO UNA PASADA NO SE PINTA DE VERDE.
        $estado  = 'Atencion'
        $detalle = 'INCOMPLETA: lo que solo vive en el nodo NO llego al disco'
        if ($Laboratorio -and -not $Laboratorio.Correcto -and $Laboratorio.Omitida) { $detalle = 'INCOMPLETA: ' + $Laboratorio.Motivo }
    }
    elseif ($copiados -eq 0) {
        $estado  = 'Protegido'
        $detalle = 'Al dia: las dos pasadas corrieron, nada nuevo que copiar'
    }
    else {
        $estado  = 'Protegido'
        $detalle = 'COMPLETA: las dos pasadas, {0} archivos nuevos' -f $copiados
    }
    return [pscustomobject]@{
        Estado   = $estado
        Detalle  = $detalle
        Fallidas = $fallidas
        Copiados = $copiados
    }
}

function Invoke-CorridaAlDiscoFrio {
    <#
        .SYNOPSIS
            Las dos pasadas, con sus guardas y su veredicto honesto.
        .PARAMETER Configuracion
            El objeto de configuracion completo.
        .PARAMETER Simular
            No copia.
        .PARAMETER SinNodo
            Fuerza a saltarse la pasada del nodo.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    [OutputType([psobject])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion,
        [switch] $Simular,
        [switch] $SinNodo,
        [switch] $DesdeAutomatismo,
        [switch] $OmitirLaboratorio,
        [ValidateRange(0, 1440)][int] $MinutosAntirebote = 2
    )

    $resultado = [ordered]@{
        Inicio            = Get-Date
        Simulada          = [bool]$Simular
        Abortada          = $false
        Omitida           = $false
        Motivo            = $null
        Disco             = $null
        PasadaEquipo      = @()
        PasadaNodo        = @()
        PasadaLaboratorio = $null
        MotivoIncompleta  = $null
        NodoAlcanzable    = $false
        Completa          = $false
        Fallidas          = @()
        ArchivosCopiados  = 0
    }

    $carpetaEstado = Get-CarpetaDeEstado -Configuracion $Configuracion
    $auto = Get-AutomatismoDeDiscoFrio -Configuracion $Configuracion

    # --- Guardas de automatismo (silenciosas, antes de tocar disco o marcas) -
    if ($DesdeAutomatismo) {
        if (-not $auto.Habilitado) {
            $resultado.Omitida = $true
            $resultado.Motivo = 'Automatismo del disco frio deshabilitado en configuracion.'
            Write-Verbose $resultado.Motivo
            return [pscustomobject]$resultado
        }

        $mMotor = Get-MarcaDeCorrida -Carpeta $carpetaEstado
        $mLab = Get-MarcaDeCorrida -Carpeta $carpetaEstado -Archivo 'LABORATORIO.lock'
        $marcaAjena = ($mMotor.Existe -and -not $mMotor.Vieja -and $mMotor.Pid -ne $PID) -or
            ($mLab.Existe -and -not $mLab.Vieja -and $mLab.Pid -ne $PID)
        if ($marcaAjena) {
            $resultado.Omitida = $true
            $resultado.Motivo = 'Corrida automatica al disco frio omitida: ya hay otra corrida en curso.'
            Write-RegistroRespaldo -Etapa 'disco' -Mensaje $resultado.Motivo
            return [pscustomobject]$resultado
        }

        if (-not $Simular -and $MinutosAntirebote -gt 0) {
            $estPrev = Read-EstadoRespaldo -Carpeta $carpetaEstado
            [datetime] $dtPrev = [datetime]::MinValue
            if ($estPrev.ContainsKey('disco_momento') -and
                [datetime]::TryParse(('' + $estPrev['disco_momento']), [ref]$dtPrev)) {
                $minPrev = ((Get-Date) - $dtPrev).TotalMinutes
                if ($minPrev -ge 0 -and $minPrev -lt $MinutosAntirebote) {
                    $resultado.Omitida = $true
                    $resultado.Motivo = ('Corrida automatica al disco frio omitida por antirebote ({0:N0} min < {1} min).' -f $minPrev, $MinutosAntirebote)
                    Write-RegistroRespaldo -Etapa 'disco' -Mensaje $resultado.Motivo
                    return [pscustomobject]$resultado
                }
            }
        }
    }

    # --- Guarda 1: el disco, por FIRMA y por CENTINELA -----------------------
    # Los dos criterios. Asi es como el criterio 7b -"conectar otro disco USB
    # cualquiera"- se resuelve: sin firma coincidente NI centinela, no se
    # escribe nada. Y el criterio 7 -"otra letra"- sale gratis, porque la letra
    # no se usa para identificar.
    $disco = Get-DiscoFrio -Configuracion $Configuracion
    if (-not $disco) {
        if ($DesdeAutomatismo) {
            $resultado.Omitida = $true
            $resultado.Motivo = 'El disco frio no esta conectado: corrida automatica omitida.'
            Write-Verbose $resultado.Motivo
            return [pscustomobject]$resultado
        }
        $resultado.Abortada = $true
        $resultado.Motivo = 'El disco frio no esta conectado, o no supera la prueba de firma y centinela. No se escribe nada.'
        Write-RegistroRespaldo -Nivel 'ATENCION' -Etapa 'disco' -Mensaje $resultado.Motivo
        return [pscustomobject]$resultado
    }
    $resultado.Disco = $disco
    Write-RegistroRespaldo -Etapa 'disco' -Mensaje "Disco frio reconocido en $($disco.Raiz) por firma $($disco.Firma) y centinela."

    # --- Guarda 2: los centinelas del equipo --------------------------------
    # Si algo esta tocando archivos que nadie usa, tampoco se escribe al disco.
    # Un renombre legitimo de carpeta NN_* con centinela SHA-256 intacto se
    # reconoce y se anota en vez de bloquear la copia fria como ransomware.
    $cent = Test-Centinela -Centinelas @($Configuracion.centinelas) -Contenedores @($Configuracion.contenedores)
    if (-not $cent.Correcto) {
        $resultado.Abortada = $true
        $resultado.Motivo = "CENTINELA ALTERADO: $($cent.Fallos.Count) de $($cent.Revisados). No se escribe en el disco frio."
        Write-RegistroRespaldo -Nivel 'ERROR' -Etapa 'disco' -Mensaje $resultado.Motivo
        return [pscustomobject]$resultado
    }
    foreach ($ren in @($cent.Renombrados)) {
        Write-RegistroRespaldo -Nivel 'ATENCION' -Etapa 'disco' `
            -Mensaje ("Renombre reconocido por centinela intacto: {0} -> {1}. Ejecuta [1] para actualizar el nodo y la configuracion." -f $ren.RaizAnterior, $ren.RaizNueva)
    }
    foreach ($des in @($cent.Desactivados)) {
        Write-RegistroRespaldo -Nivel 'ATENCION' -Etapa 'disco' `
            -Mensaje ("Raiz desactivada por renombre (centinela intacto sin NN_): {0} -> {1}." -f $des.RaizAnterior, $des.RaizNueva)
    }

    $ficha = $Configuracion.destinos.discoFrio

    # LA COPIA FRIA TAMBIEN SE MARCA, Y HASTA HOY NO LO HACIA. El icono resuelve
    # "copiando" leyendo EN_CURSO.lock, que solo ponia la corrida al nodo: una
    # copia fria de hora y media dejaba el icono en verde fijo, diciendo
    # "protegido, nada en curso", mientras el disco escribia. Lo noto el
    # responsable mirando la barra el 2026-09-02. Un indicador que no se entera
    # de la mitad del trabajo no es un indicador.
    # SOLO LA MARCA, NO EL ESTADO. El icono resuelve "copiando" mirando
    # EN_CURSO.lock, asi que la marca basta para que la barra lo ensene. Escribir
    # ademas estado=Copiando pisaria el veredicto del NODO, que es de otro
    # destino y de otra corrida.
    if (-not $Simular) {
        Enter-MarcaDeCorrida -Carpeta $carpetaEstado -Tipo 'disco' -Confirm:$false | Out-Null
    }

    try {
        # --- Pasada A: equipo -> disco --------------------------------------
        $raicesEquipo = Get-RaicesDeRespaldo -Configuracion $Configuracion
        $raizEquipo = Join-Path $disco.Raiz $ficha.prefijoEquipo
        $resultado.PasadaEquipo = Invoke-PasadaAlDisco -Raices $raicesEquipo `
            -RaizDestino $raizEquipo -Traducciones @($ficha.traduccionDeRutas) `
            -Simular:$Simular -CarpetaEstado $(if ($Simular) { '' } else { $carpetaEstado }) `
            -NombrePasada 'pasada-equipo' -Confirm:$false

        # --- Pasada B: nodo -> disco ----------------------------------------
        # EXIGE LAS DOS COSAS A LA VEZ. Si el nodo no responde, esta pasada no
        # corre y la copia queda declarada INCOMPLETA.
        $nodoVivo = $false
        if (-not $SinNodo) {
            $nodoVivo = Test-DestinoNodo -Unc $Configuracion.destinos.nodo.unc
        }
        $resultado.NodoAlcanzable = $nodoVivo

        if ($nodoVivo) {
            $raicesNodo = Get-RaizDelNodoParaDisco -Configuracion $Configuracion
            $raizNodo = Join-Path $disco.Raiz $ficha.prefijoNodo
            $resultado.PasadaNodo = Invoke-PasadaAlDisco -Raices $raicesNodo `
                -RaizDestino $raizNodo -Traducciones @($ficha.traduccionDelNodo) `
                -Simular:$Simular -CarpetaEstado $(if ($Simular) { '' } else { $carpetaEstado }) `
                -NombrePasada 'pasada-nodo' -Confirm:$false
            $resultado.Completa = $true
        }
        else {
            $resultado.Completa = $false
            $motivo = if ($SinNodo) { 'se pidio omitir el nodo' } else { 'el nodo no responde' }
            # ESTA LINEA ES EL PUNTO DE LA SECCION 6.2. Nunca declarar "al dia"
            # una copia fria a la que le falto la mitad.
            Write-RegistroRespaldo -Nivel 'ATENCION' -Etapa 'disco' `
                -Mensaje "COPIA FRIA INCOMPLETA: corrio solo la pasada equipo -> disco porque $motivo. Lo que solo vive en el nodo NO llego."
            $resultado.MotivoIncompleta = 'corrio solo la pasada equipo -> disco: lo que solo vive en el nodo NO llego.'
        }

        # --- Pasada C: el laboratorio de D: -> disco ------------------------
        # El disco frio pesa lo mismo que el nodo, y el nodo tiene las VMs. Va
        # por bloques y en local: ni SMB ni Pi. Con las VMs encendidas se
        # difiere y la copia queda INCOMPLETA, por la misma regla de 6.2.
        # SE INVOCA COMO GUION, NO SE CARGA CON PUNTO: laboratorio.ps1 tiene param()
        # y ningun guion del nucleo carga a otro que lo tenga (la causa raiz del
        # 2026-09-02, comprobada en la bateria). El hijo corre en este proceso y
        # devuelve el objeto tal cual. Sin bloque discoFrio en el laboratorio, no hay pasada.
        $lab = $null
        $declaraLab = ($Configuracion.PSObject.Properties.Name -contains 'laboratorio') -and
            ($Configuracion.laboratorio.PSObject.Properties.Name -contains 'discoFrio')
        $saltarLab = [bool]$OmitirLaboratorio -or ($DesdeAutomatismo -and $auto.LaboratorioAlDisco -eq 'nunca')
        if ($declaraLab -and -not $saltarLab) {
            if (-not $Simular) {
                Write-ProgresoDeOperacion -Operacion 'disco' -Fase 'pasada-laboratorio' -Objetivo 'Disco frio' `
                    -Elemento 'Laboratorio VM' -Hechos 0 -Totales 1 -Unidad 'pasos' `
                    -Carpeta $carpetaEstado -Confirm:$false
            }
            $paramsLab = @{ Accion = $(if ($Simular) { 'PreviaFrio' } else { 'GuardarFrio' }) }
            $rutaCfgLab = Get-Variable -Name 'RutaConfiguracionDelDisco' -Scope Script -ValueOnly -ErrorAction SilentlyContinue
            if ($rutaCfgLab) { $paramsLab['RutaConfiguracion'] = $rutaCfgLab }
            $lab = & "$PSScriptRoot\laboratorio.ps1" @paramsLab -Confirm:$false
        }
        $resultado.PasadaLaboratorio = $lab
        if ($lab -and -not $lab.Correcto) {
            $resultado.Completa = $false
            if (-not $resultado.MotivoIncompleta) { $resultado.MotivoIncompleta = '' + $lab.Motivo }
        }
    }
    finally {
        # SIEMPRE en finally: una marca que se queda puesta hace que el icono
        # pinte FALLA, y eso es verdad cuando el motor murio y mentira cuando
        # solo faltaba retirarla.
        if (-not $Simular) {
            Remove-ProgresoDeOperacion -Carpeta $carpetaEstado -Operacion 'disco' -Confirm:$false
            Exit-MarcaDeCorrida -Carpeta $carpetaEstado -Confirm:$false
        }
    }

    # Ademas se cuenta lo que DE VERDAD se copio: decir "completa" cuando no se
    # movio un solo archivo es cierto pero no es lo que la persona pregunta. Lo
    # que quiere saber es si falto algo.
    $veredicto = Get-VeredictoDelDisco -Completa $resultado.Completa `
        -Copias @(@($resultado.PasadaEquipo) + @($resultado.PasadaNodo) | Where-Object { $_ }) `
        -Laboratorio $resultado.PasadaLaboratorio
    $resultado.Fallidas = $veredicto.Fallidas

    if (-not $Simular) {
        $resultado.ArchivosCopiados = $veredicto.Copiados

        # SE ANOTA EN LAS CLAVES DEL DISCO, NO EN EL VEREDICTO PRINCIPAL. Que la
        # copia fria fuera bien no dice nada sobre el respaldo diario al nodo, y
        # el 2026-09-02 escribir aqui "Protegido" borro un fallo real del nodo
        # que nadie habia arreglado.
        $origenDisco = if ($DesdeAutomatismo) { 'automatico' } else { 'manual' }
        Write-EstadoDelDisco -Estado $veredicto.Estado -Detalle $veredicto.Detalle `
            -Origen $origenDisco -Carpeta $carpetaEstado -Confirm:$false

        # La mitad "disco" de la tabla del tablero. Las dos pasadas juntas: para
        # quien mira la tabla, una raiz esta en el disco o no esta, y de que
        # camino llego es cosa del motor.
        Write-EstadoPorRaiz -Destino 'disco' `
            -Copias @(@($resultado.PasadaEquipo) + @($resultado.PasadaNodo) | Where-Object { $_ }) `
            -QuitarPrefijo ('' + $Configuracion.destinos.nodo.unc) `
            -Carpeta $carpetaEstado -Confirm:$false
    }

    $resultado.Fin = Get-Date
    return [pscustomobject]$resultado
}

if ($MyInvocation.InvocationName -eq '.') {
    Write-Verbose 'disco.ps1 cargado con punto: se exponen las funciones y no se copia nada.'
    return
}

# LA VENTANA NEGRA, ESCONDIDA SI ES NUESTRA. Lanzado por la tarea o por un
# lanzador externo, este proceso creo su propia consola y aparecia una
# ventana en el escritorio en cada corrida. Lanzado desde una terminal
# abierta no se toca nada: ahi la ventana es de quien la abrio.
Hide-VentanaDeConsola | Out-Null

$script:RutaConfiguracionDelDisco = $null
$parametrosConfig = @{}
if ($PSBoundParameters.ContainsKey('RutaConfiguracion')) {
    $parametrosConfig['Ruta'] = $RutaConfiguracion
    $script:RutaConfiguracionDelDisco = $RutaConfiguracion
}
$configuracion = Get-ConfiguracionRespaldo @parametrosConfig

Invoke-CorridaAlDiscoFrio -Configuracion $configuracion `
    -Simular:$SoloSimular -SinNodo:$OmitirNodo `
    -DesdeAutomatismo:$DesdeAutomatismo -OmitirLaboratorio:$OmitirLaboratorio `
    -WhatIf:$WhatIfPreference -Confirm:$false
