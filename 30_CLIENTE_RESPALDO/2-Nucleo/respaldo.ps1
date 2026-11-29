#Requires -Version 5.1
<#
    .SYNOPSIS
        El motor de respaldo. Es el archivo que la seccion 7 nombra por su nombre.

    .DESCRIPTION
        Contrato: 30_CLIENTE_RESPALDO.md secciones 4, 6.2, 7 y 8.

        ORDEN OBLIGATORIO DE UNA CORRIDA. Las cuatro primeras etapas pueden
        abortar, y ninguna de ellas escribe un byte en el destino:

          0. LA DEUDA DE LA SECCION 8, y solo la primera vez.
             El arbol del nodo lo poblo una persona el 2026-09-02, no el motor.
             Documents y dev son CLASE B, o sea espejo: la primera corrida real
             compara lo que hay alli contra esta configuracion y BORRA lo que no
             coincida. Se comprueba que las raices resueltas son EXACTAMENTE las
             siete que se subieron, ni una mas ni una menos.

          1. GUARDAS DEL DESTINO. Que sea UNC de verdad y que el nodo responda.
             Una barra de menos convirtio \\192.168.1.38\datos en una carpeta
             local el 2026-09-02, y al nodo no llego ni un archivo.

          2. CENTINELAS (capa 3). Si uno no cuadra se ABORTA. No hay
             autorizacion posible: un centinela alterado significa que algo esta
             tocando archivos que nadie usa.

          3. MEDIDA DEL CAMBIO. Corrida en seco y conteo de cuantos archivos
             se copiarian y cuantos se borrarian, raiz por raiz. INFORMA, NO
             DETIENE: la capa 2 se retiro el 2026-09-08 (ADR-0085) porque sus
             falsos positivos costaban mas respaldo del que ninguna de sus
             detecciones llego a salvar. El cifrado masivo lo cubre la capa 3.

          3b. QUE QUEPA. Se suman los bytes que la pasada en seco dijo que se
             copiarian y se compara contra el espacio libre del nodo. Se
             pregunta por lo que se va a escribir, no por la raiz entera, para
             que una corrida normal no despierte un freno. No saber cuanto hay
             libre NO aborta: se anota y se sigue.

          4. Copiar, invocando robocopy. NUNCA reimplementar la copia.

        Y SI ALGO REVIENTA A MITAD, se escribe Falla antes de que la excepcion
        suba (ver el catch de Invoke-CorridaConEstado). Hasta el 2026-09-14 no
        se escribia nada y el icono se quedaba en VERDE hasta 22 h.

    .PARAMETER RutaConfiguracion
        Configuracion a usar. Por omision la de 3-Config. Las pruebas apuntan a
        un arenero con archivos de mentira.

    .PARAMETER SoloSimular
        Hace TODO menos copiar: guardas, centinelas y medida reales, y despues
        informa de lo que habria hecho. Es como se mira una corrida antes de
        dejarla correr de verdad.

    .PARAMETER OmitirDeuda
        Salta la comprobacion de la etapa 0. Existe para las pruebas y para
        cuando la deuda ya se declaro saldada. En una corrida real sobre el nodo
        es exactamente lo que no hay que hacer.

    .PARAMETER DesdeTarea
        La lanzo el Programador de tareas, no una persona. LO PASA SOLO LA TAREA
        (ver Registrar-Tarea.ps1) y cambia UNA cosa: si esta corrida pertenece a
        una ventana de la cadencia.

        SIN ESTO LA CADENCIA MIENTE. Una corrida que alguien lanza a mano a las
        17:30 no "llego tarde" a la ventana de las 12:00-15:00: no iba a esa
        cita. El 2026-09-02 el responsable simulo desde el tablero y el registro
        la acuso de TARDE, que es el sistema afirmando algo falso sobre si mismo.

    .EXAMPLE
        .\respaldo.ps1 -SoloSimular -Verbose
        Ensena que haria, sin tocar el destino.

    .EXAMPLE
        .\respaldo.ps1 -WhatIf
        Lo mismo que -SoloSimular pero por el mecanismo estandar de PowerShell.

    .NOTES
        Los .ps1 de este directorio se escriben SIN ACENTOS (ADR-0078).
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
[OutputType([psobject])]
param(
    [ValidateNotNullOrEmpty()]
    [string] $RutaConfiguracion,

    [switch] $SoloSimular,

    [switch] $OmitirDeuda,

    [switch] $DesdeTarea
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. "$PSScriptRoot\comun.ps1"   # Test-Centinela y New-Centinela viven ahi
. "$PSScriptRoot\clasificar.ps1"
. "$PSScriptRoot\notificar.ps1"
. "$PSScriptRoot\testigo.ps1"

# ---------------------------------------------------------------------------
#  Etapa 0 - la deuda de la seccion 8
# ---------------------------------------------------------------------------

function Test-DeudaPrimeraCorrida {
    <#
        .SYNOPSIS
            Comprueba que las raices resueltas son EXACTAMENTE las declaradas.
        .DESCRIPTION
            La deuda que dejo adelantarse al motor. Se salda comparando el
            CONJUNTO de raices, que es lo que la seccion 8 pide: "ni una mas, ni
            una menos". Una raiz de mas significa copiar algo que nadie subio;
            una de menos significa que el espejo BORRARIA del nodo un arbol
            entero que si se subio.

            Los conteos y bytes del 2026-09-02 se comparan tambien, pero NO
            abortan: son procedencia, no invariante. Si el responsable edito un
            documento desde entonces, la cifra cambia y eso es normal. Abortar
            por ello seria un freno que suena todos los dias.
        .PARAMETER Configuracion
            El objeto de configuracion completo.
        .PARAMETER Raices
            Las raices ya resueltas por Get-RaicesDeRespaldo.
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion,
        [Parameter(Mandatory)][AllowEmptyCollection()][psobject[]] $Raices
    )

    $deuda = $Configuracion.deudaPrimeraCorrida
    $declaradas = @($deuda.raices | ForEach-Object { $_.ruta.TrimEnd('\').ToLowerInvariant() })
    $resueltas  = @($Raices | ForEach-Object { $_.Ruta.TrimEnd('\').ToLowerInvariant() })

    $deMas   = @($resueltas | Where-Object { $declaradas -notcontains $_ })
    $deMenos = @($declaradas | Where-Object { $resueltas  -notcontains $_ })

    $deriva = New-Object System.Collections.Generic.List[psobject]
    foreach ($d in $deuda.raices) {
        $ruta = $d.ruta
        if (-not (Test-Path -LiteralPath $ruta -PathType Container)) { continue }
        $arch = @(Get-ChildItem -LiteralPath $ruta -File -Force -Recurse -ErrorAction SilentlyContinue)
        # Sumar a mano: con Set-StrictMode, Measure-Object sobre un conjunto
        # vacio no expone .Sum y el acceso a la propiedad revienta.
        [int64]$suma = 0
        foreach ($a in $arch) { $suma += $a.Length }
        if ($arch.Count -ne $d.archivos -or $suma -ne $d.bytes) {
            $deriva.Add([pscustomobject]@{
                Ruta            = $ruta
                ArchivosAhora   = $arch.Count
                ArchivosEn0902  = $d.archivos
                BytesAhora      = [int64]$suma
                BytesEn0902     = [int64]$d.bytes
            })
        }
    }

    $saldada = ($deMas.Count -eq 0 -and $deMenos.Count -eq 0)
    return [pscustomobject]@{
        Saldada          = $saldada
        RaicesDeMas      = $deMas
        RaicesDeMenos    = $deMenos
        RaicesDeclaradas = $declaradas.Count
        RaicesResueltas  = $resueltas.Count
        Deriva           = $deriva.ToArray()
    }
}

# ---------------------------------------------------------------------------
#  Etapa 3 - la medida del cambio (era la capa 2, retirada en ADR-0085)
# ---------------------------------------------------------------------------

function Measure-CambioDeRaiz {
    <#
        .SYNOPSIS
            Corrida en seco y conteo de lo que se copiaria o se borraria.
        .DESCRIPTION
            INFORMA, NO DECIDE. Hasta el 2026-09-08 esta funcion era el freno
            de la capa 2 y devolvia un veredicto -Rebasado- que abortaba la
            corrida. La capa se retiro (ADR-0085) y con ella el veredicto:
            quedarse con un campo que ya no frena a nadie habria sido peor que
            quitarlo, porque el tablero seguiria pintando una alarma sin efecto.

            La comparacion en seco se hace de todos modos, asi que esta medida
            cuesta lo que ya se estaba pagando, y es lo que la opcion [2] del
            tablero ensena antes de copiar.

            El porcentaje es SOBRE EL TOTAL DE ARCHIVOS DEL ORIGEN. Se informan
            por separado los que se copiarian y los que se BORRARIAN, porque no
            dan el mismo susto aunque el umbral sea uno solo: mil archivos que
            cambian es un dia de trabajo, mil que desaparecen es un desastre.
        .PARAMETER Raiz
            La raiz a medir, ya resuelta.
        .PARAMETER Destino
            Su ruta en el destino.
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param(
        [Parameter(Mandatory)][psobject] $Raiz,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string] $Destino
    )

    # EL RECORRIDO SE APROVECHA DOS VECES. Esta enumeracion ya se pagaba para
    # contar el total del origen; quedarse ademas con el tamano de cada archivo
    # no cuesta ni una lectura mas de disco y es lo que permite responder
    # "cabe" antes de copiar, sin una segunda pasada.
    $archivosOrigen = @(Get-ChildItem -LiteralPath $Raiz.Ruta -File -Force -Recurse -ErrorAction SilentlyContinue)
    $totalOrigen = $archivosOrigen.Count
    $tamanos = @{}
    foreach ($a in $archivosOrigen) { $tamanos[$a.FullName.ToLowerInvariant()] = [int64]$a.Length }

    $seco = Invoke-Robocopy -Origen $Raiz.Ruta -Destino $Destino -Clase $Raiz.Clase -SoloListar

    # CUANTOS BYTES SON LOS QUE SE COPIARIAN. Se suman los archivos que la pasada
    # en seco nombro, NO la raiz entera: preguntar si cabe la raiz completa
    # cuando solo cambiaron cuatro capturas seria un freno que salta por su
    # propio acierto, que es el error que ADR-0085 ya hizo retirar una capa.
    #
    # Un archivo que la pasada nombro y el recorrido no vio -aparecio entre las
    # dos medidas- no suma: no se sabe cuanto ocupa, y adivinar un tamano para
    # despues frenar con el seria peor que no contarlo. Se cuenta aparte.
    [int64]$bytesACopiar = 0
    $sinTamano = 0
    foreach ($ruta in $seco.ACopiar) {
        $clave = ('' + $ruta).Trim().ToLowerInvariant()
        if ($tamanos.ContainsKey($clave)) { $bytesACopiar += $tamanos[$clave] }
        else { $sinTamano++ }
    }

    # LO QUE ROBOCOPY LISTA DEL LADO DEL DESTINO NO ES UN BORRADO: ES UN
    # SOBRANTE. Y si la clase es A -/E /XO, la politica que este cliente usa en
    # las OCHO raices- ese sobrante NO SE VA A TOCAR NUNCA. Contarlo como
    # "afectado" era medir un riesgo que esta clase no puede correr.
    #
    # MEDIDO EL 2026-09-04, y es el defecto que abrio este parche:
    #   Pictures\01_Capturas, clase A, 22 archivos en el origen.
    #   4 capturas nuevas que copiar + 6 sobrantes del 02/09 que el destino
    #   guarda porque clase A guarda = 10 afectados = 45.45 %.
    #   45.45 > 5 y 10 >= 10: FRENO, y el icono en ambar toda la noche.
    # Los 6 sobrantes eran EXACTAMENTE lo que la clase A existe para conservar
    # (criterio 2 del contrato). El freno se disparo por su propio acierto.
    #
    # Un freno que salta cuando el sistema hace bien su trabajo es un freno que
    # se acaba autorizando a ciegas: la misma fatiga de alarmas de ISA-18.2 que
    # ya obligo a poner el minimo absoluto.
    #
    # LA DEFENSA NO SE DEBILITA. Un cifrado masivo reescribe o renombra los
    # archivos DEL ORIGEN, y eso sale del lado del origen: cuenta entero en
    # ACopiar. El caso "el origen desaparecio" lo cubre Test-OrigenUtilizable,
    # que es anterior a esta medida. Lo unico que deja de contar es un borrado
    # que la clase A tiene prohibido hacer.
    $borraria = 0
    if ($Raiz.Clase -eq 'B') { $borraria = $seco.NumABorrar }

    $afectados = $seco.NumACopiar + $borraria
    $porcentaje = if ($totalOrigen -gt 0) { [math]::Round(100.0 * $afectados / $totalOrigen, 2) } else { 0 }
    # Un destino vacio contra un origen con archivos no es un cifrado: es la
    # primera siembra. Se marca aparte para que el mensaje no mienta.
    #
    # Basta el PRIMER archivo para saber que no esta vacio: contarlos todos
    # recorria el destino entero por la red en cada corrida y por cada raiz.
    $primeraSiembra = (-not (Test-Path -LiteralPath $Destino)) -or
                      (@(Get-ChildItem -LiteralPath $Destino -File -Force -Recurse -ErrorAction SilentlyContinue |
                            Select-Object -First 1).Count -eq 0)

    return [pscustomobject]@{
        Raiz           = $Raiz.Ruta
        Clase          = $Raiz.Clase
        Destino        = $Destino
        TotalOrigen    = $totalOrigen
        ACopiar        = $seco.NumACopiar
        # ABorrar es lo que robocopy vio sobrando en el destino; Borraria es lo
        # que esta clase HARIA con ello. Con clase A siempre es 0, y la
        # diferencia entre las dos columnas se ensena en la opcion [2]: quien
        # mira tiene que poder ver el sobrante sin que nadie se lo cuente como
        # una perdida.
        ABorrar        = $seco.NumABorrar
        Borraria       = $borraria
        Afectados      = $afectados
        Porcentaje     = $porcentaje
        # Lo que hay que tener sitio para escribir. `BytesSinMedir` son los
        # archivos que la pasada nombro y el recorrido no vio: si ese numero no
        # es cero, la suma es un MINIMO y no un total, y quien decida con ella
        # tiene que saberlo.
        BytesACopiar   = $bytesACopiar
        BytesSinMedir  = $sinTamano
        PrimeraSiembra = $primeraSiembra
        SinClasificar  = $seco.SinClasificar
        CodigoRobocopy = $seco.Codigo
    }
}

# ---------------------------------------------------------------------------
#  Guarda de origen - no esta en el contrato como capa, pero evita el
#  desastre que ninguna otra capa ve.
# ---------------------------------------------------------------------------

function Test-OrigenUtilizable {
    <#
        .SYNOPSIS
            Se niega a espejar desde un origen que no existe o esta vacio.
        .DESCRIPTION
            El freno mira la TASA de cambio; esta guarda mira el caso en que el
            origen desaparecio -letra de unidad distinta, carpeta renombrada,
            disco desconectado-. Con clase B eso es una orden de borrar el
            destino entero, y el freno la aprobaria si el umbral estuviera alto.
            Con clase A no borra, pero tampoco tiene sentido seguir.
        .PARAMETER Raiz
            La raiz a comprobar.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][psobject] $Raiz
    )
    if (-not (Test-Path -LiteralPath $Raiz.Ruta -PathType Container)) {
        Write-RegistroRespaldo -Nivel 'ERROR' -Etapa 'guarda' -Mensaje "El origen no existe: $($Raiz.Ruta). No se copia ni se borra nada."
        return $false
    }
    # Para saber que no esta vacio basta el primer archivo.
    $n = @(Get-ChildItem -LiteralPath $Raiz.Ruta -File -Force -Recurse -ErrorAction SilentlyContinue |
            Select-Object -First 1).Count
    if ($n -eq 0) {
        Write-RegistroRespaldo -Nivel 'ERROR' -Etapa 'guarda' -Mensaje "El origen esta VACIO: $($Raiz.Ruta). Con clase $($Raiz.Clase) eso seria una orden de vaciar el destino. Abortado."
        return $false
    }
    return $true
}

# ---------------------------------------------------------------------------
#  Guarda de espacio - la cuarta que no estaba
# ---------------------------------------------------------------------------

function Test-EspacioEnDestino {
    <#
        .SYNOPSIS
            Se niega a empezar una copia que no cabe.
        .DESCRIPTION
            NADIE MIRABA EL ESPACIO. `Get-EspacioLibre` existia desde el
            2026-09-02 y solo la usaba el tablero PARA PINTARLA: el motor copiaba
            sin preguntar si cabia. Llenar el nodo no era un fallo silencioso
            -robocopy devuelve >= 8 y el estado queda en Falla- pero se enteraba
            DESPUES del destrozo y sin poder decir que el problema era el sitio.

            SE COMPARA CONTRA LO QUE SE VA A ESCRIBIR, NO CONTRA LA RAIZ ENTERA.
            La suma sale de la pasada en seco que ya se hizo, asi que una corrida
            normal -cuatro capturas nuevas- pregunta por cuatro capturas y no por
            los 64 GB de Videos. Un umbral que salta cuando el sistema hace bien
            su trabajo se acaba autorizando a ciegas; ese error ya costo una capa
            entera (ADR-0085) y no se repite aqui.

            NO SABER NO ES MOTIVO PARA ABORTAR. `Get-EspacioLibre` devuelve $null
            cuando la API no puede responder, y eso es distinto de devolver cero.
            Un respaldo que se niega a correr porque no pudo medir el disco es un
            respaldo que no corre; se anota en ATENCION y se sigue.

            LA RESERVA EXISTE POR DOS MOTIVOS MEDIBLES. Uno, que entre la medida
            y la copia el nodo sigue vivo y puede escribir por su cuenta. Dos,
            que un espejo BORRA mientras copia y esos bytes liberados no se
            cuentan aqui: la suma es conservadora a proposito, y la reserva es lo
            que absorbe el margen sin tener que adivinar el orden de robocopy.
        .PARAMETER Unc
            Raiz UNC del recurso, que es de quien se pregunta el espacio.
        .PARAMETER BytesNecesarios
            Lo que suman las pasadas en seco de todas las raices.
        .PARAMETER ReservaBytes
            Lo que se exige libre POR ENCIMA de lo necesario.
    #>
    [CmdletBinding()]
    [OutputType([psobject])]
    param(
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string] $Unc,
        [Parameter(Mandatory)][int64] $BytesNecesarios,
        [int64] $ReservaBytes = 1GB
    )

    # Nada que escribir es nada que preguntar. Una corrida que solo comprueba que
    # todo estaba al dia no puede quedarse sin sitio.
    if ($BytesNecesarios -le 0) {
        return [pscustomobject]@{ Cabe = $true; Libres = $null; Necesarios = 0; Motivo = 'no hay nada que escribir' }
    }

    $libres = Get-EspacioLibre -Ruta $Unc
    if ($null -eq $libres) {
        Write-RegistroRespaldo -Nivel 'ATENCION' -Etapa 'guarda' `
            -Mensaje ("No se pudo medir el espacio libre en '{0}'. Se copia de todos modos: no saber no es lo mismo que no haber." -f $Unc)
        return [pscustomobject]@{ Cabe = $true; Libres = $null; Necesarios = $BytesNecesarios; Motivo = 'no se pudo medir' }
    }

    $hacenFalta = $BytesNecesarios + $ReservaBytes
    $cabe = ($libres -ge $hacenFalta)
    if (-not $cabe) {
        Write-RegistroRespaldo -Nivel 'ERROR' -Etapa 'guarda' -Mensaje (
            'NO CABE EN EL DESTINO. Se copiarian {0:N2} GiB, libres {1:N2} GiB y la reserva son {2:N2} GiB. No se escribe nada.' -f
            ($BytesNecesarios / 1GB), ($libres / 1GB), ($ReservaBytes / 1GB))
    }
    return [pscustomobject]@{
        Cabe       = $cabe
        Libres     = $libres
        Necesarios = $BytesNecesarios
        Reserva    = $ReservaBytes
        Motivo     = $(if ($cabe) { 'cabe' } else { 'no cabe' })
    }
}

# ---------------------------------------------------------------------------
#  La corrida
# ---------------------------------------------------------------------------

function Invoke-CorridaDeRespaldo {
    <#
        .SYNOPSIS
            Ejecuta el orden completo de una corrida y devuelve su resultado.
        .PARAMETER Configuracion
            El objeto de configuracion completo.
        .PARAMETER Simular
            No copia: informa.
        .PARAMETER SaltarDeuda
            Omite la etapa 0.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    [OutputType([psobject])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion,
        [switch] $Simular,
        [switch] $SaltarDeuda,
        [AllowEmptyString()][string] $RutaConfiguracion = ''
    )

    $inicio = Get-Date
    $resultado = [ordered]@{
        Inicio       = $inicio
        # SE DECLARA AQUI AUNQUE SE RELLENE AL FINAL. Las salidas por aborto no
        # pasan por donde se asigna, asi que sin esta linea devolvian un objeto
        # SIN la propiedad Fin -- y bajo Set-StrictMode leer una propiedad que no
        # existe LANZA. El primero que quisiera cronometrar una corrida abortada
        # se habria llevado la excepcion, y en el sitio donde una excepcion sale
        # mas cara: dentro de la corrida.
        Fin          = $null
        Simulada     = [bool]$Simular
        Abortada     = $false
        Motivo       = $null
        # Token estable y legible por maquina de POR QUE se aborto. El Motivo es
        # una frase para la persona y puede reescribirse; la Causa la lee el
        # indicador para decidir si un fallo sigue vigente o ya se resolvio solo.
        Causa        = $null
        Raices       = @()
        Huerfanos    = @()
        Secretos     = @()
        Cambios      = @()
        Copias       = @()
        Renombres    = @()
        Deuda        = $null
        Centinelas   = $null
        Espacio      = $null
    }

    # --- Etapa 1a: resolver que se copia -----------------------------------
    # EL @() NO ES ADORNO, Y SIN EL LA GUARDA DE ABAJO NO SERVIA. PowerShell
    # DESENVUELVE lo que devuelve una funcion: una lista vacia no llega como
    # array vacio sino como $null, y bajo Set-StrictMode `$null.Count` LANZA. O
    # sea que el caso que esta guarda existe para cubrir -que no se resuelva
    # ninguna raiz- era justo el unico que no podia cubrir: en vez del aborto
    # limpio con Causa 'sinRaices' salia una excepcion. Descubierto el
    # 2026-09-14 al probar el catch nuevo, que es lo que hizo visible el fallo.
    $raices = @(Get-RaicesDeRespaldo -Configuracion $Configuracion)
    $resultado.Raices = $raices
    if ($raices.Count -eq 0) {
        $resultado.Abortada = $true
        $resultado.Motivo = 'La configuracion no resuelve ninguna raiz. No hay nada que copiar.'
$resultado.Causa = 'sinRaices'
        Write-RegistroRespaldo -Nivel 'ERROR' -Etapa 'clasificar' -Mensaje $resultado.Motivo
        return [pscustomobject]$resultado
    }
    Write-RegistroRespaldo -Etapa 'clasificar' -Mensaje "Resueltas $($raices.Count) raices."

    # LOS HUERFANOS VAN ENTEROS AL ARCHIVO Y RESUMIDOS A LA PANTALLA.
    #
    # Uno por linea a la consola eran CATORCE ADVERTENCIA en cada corrida, y
    # tapaban el veredicto de la opcion que se acababa de pulsar -- ademas de
    # repetir lo que el tablero ya pinta en una sola linea. El detalle no se
    # pierde: sigue en el registro del dia, con su nivel, que es donde se mira
    # cuando hace falta la lista.
    $resultado.Huerfanos = @(Get-HuerfanosDeRespaldo -Configuracion $Configuracion)
    $huerfanosNuevos = @($resultado.Huerfanos | Where-Object { -not (($_.PSObject.Properties.Name -contains 'Conocido') -and $_.Conocido) })
    foreach ($h in $huerfanosNuevos) {
        Write-RegistroRespaldo -Nivel 'ATENCION' -Etapa 'huerfano' -SoloArchivo `
            -Mensaje "$($h.Ruta) -- $($h.Motivo)"
    }
    if ($huerfanosNuevos.Count -gt 0) {
        Write-RegistroRespaldo -Nivel 'ATENCION' -Etapa 'huerfano' -Mensaje (
            '{0} carpetas sin numerar, no se copian. La lista, en el registro de hoy o en [6] -> [1] del tablero.' -f $huerfanosNuevos.Count)
    }

    # --- Etapa 0: la deuda de la seccion 8 ---------------------------------
    # Es una puerta DE UNA SOLA VEZ, atada a la subida manual del 2026-09-02.
    # Una vez saldada, anadir una carpeta numerada es operacion normal y NO
    # puede abortar: eso es justo el criterio 1 de la seccion 15. Se cierra
    # poniendo "saldada": true en la configuracion, que es un commit legible.
    $deudaYaSaldada = $false
    if ($Configuracion.deudaPrimeraCorrida.PSObject.Properties.Name -contains 'saldada') {
        $deudaYaSaldada = [bool]$Configuracion.deudaPrimeraCorrida.saldada
    }
    if (-not $SaltarDeuda -and -not $deudaYaSaldada) {
        $deuda = Test-DeudaPrimeraCorrida -Configuracion $Configuracion -Raices $raices
        $resultado.Deuda = $deuda
        if (-not $deuda.Saldada) {
            $resultado.Abortada = $true
            $resultado.Motivo = ('DEUDA DE LA SECCION 8 SIN SALDAR. Declaradas {0} raices, resueltas {1}. De mas: {2}. De menos: {3}.' -f
                $deuda.RaicesDeclaradas, $deuda.RaicesResueltas,
                (($deuda.RaicesDeMas -join '; ')   -replace '^$', 'ninguna'),
                (($deuda.RaicesDeMenos -join '; ') -replace '^$', 'ninguna'))
            Write-RegistroRespaldo -Nivel 'ERROR' -Etapa 'deuda' -Mensaje $resultado.Motivo
        $resultado.Causa = 'deudaSinSaldar'
            return [pscustomobject]$resultado
        }
        Write-RegistroRespaldo -Etapa 'deuda' -Mensaje "Deuda saldada: las $($deuda.RaicesResueltas) raices resueltas son las declaradas."
    }

    # --- Etapa 1b: guardas del destino -------------------------------------
    $unc = $Configuracion.destinos.nodo.unc
    if (-not (Test-DestinoNodo -Unc $unc)) {
        $resultado.Abortada = $true
        $resultado.Motivo = "Guarda de destino: '$unc' no es UNC alcanzable."
$resultado.Causa = 'destinoInalcanzable'
        return [pscustomobject]$resultado
    }
    $raizNodo = '{0}\{1}\{2}' -f $unc.TrimEnd('\'), $Configuracion.destinos.nodo.raiz, $Configuracion.destinos.nodo.prefijoEquipo

    # --- Etapa 2: centinelas -----------------------------------------------
    $cent = Test-Centinela -Centinelas @($Configuracion.centinelas) -Contenedores @($Configuracion.contenedores)
    $resultado.Centinelas = $cent
    if (-not $cent.Correcto) {
        $resultado.Abortada = $true
        $resultado.Motivo = "CENTINELA ALTERADO. $($cent.Fallos.Count) de $($cent.Revisados) no cuadran. No se escribe nada, y esto no se puede autorizar."
        $resultado.Causa = 'centinelaAlterado'
        Write-RegistroRespaldo -Nivel 'ERROR' -Etapa 'centinela' -Mensaje $resultado.Motivo
        foreach ($f in $cent.Fallos) {
            Write-RegistroRespaldo -Nivel 'ERROR' -Etapa 'centinela' -Mensaje "$($f.Ruta) -- $($f.Motivo)"
        }
        return [pscustomobject]$resultado
    }

    foreach ($des in @($cent.Desactivados)) {
        Write-RegistroRespaldo -Nivel 'ATENCION' -Etapa 'centinela' `
            -Mensaje ("RAIZ DESACTIVADA POR RENOMBRE: {0} -> {1}. Centinela intacto; perdio el prefijo NN_ y deja de copiarse." -f $des.RaizAnterior, $des.RaizNueva)
    }

    $traducciones = @($Configuracion.destinos.nodo.traduccionDeRutas)
    $renombresHechos = New-Object System.Collections.Generic.List[psobject]
    foreach ($ren in @($cent.Renombrados)) {
        Write-RegistroRespaldo -Nivel 'ATENCION' -Etapa 'centinela' `
            -Mensaje ("RENOMBRE RECONOCIDO (centinela SHA-256 intacto): {0} -> {1}" -f $ren.RaizAnterior, $ren.RaizNueva)

        $migracion = Move-RaizRenombradaEnDestino `
            -RaizAnterior $ren.RaizAnterior -RaizNueva $ren.RaizNueva `
            -RaizDestino $raizNodo -Traducciones $traducciones `
            -Simular:$Simular -Confirm:$false

        if ($migracion.Migrada) {
            Write-RegistroRespaldo -Nivel 'OK' -Etapa 'renombre' `
                -Mensaje ("Destino migrado atomicamente en el nodo: {0} -> {1}" -f $migracion.DestinoAnterior, $migracion.DestinoNuevo)
        }
        else {
            Write-RegistroRespaldo -Nivel 'ATENCION' -Etapa 'renombre' `
                -Mensaje ("Migracion de destino ({0} -> {1}): {2}" -f $migracion.DestinoAnterior, $migracion.DestinoNuevo, $migracion.Motivo)
        }

        $configActualizada = $false
        if (-not $Simular -and $RutaConfiguracion -and (Test-Path -LiteralPath $RutaConfiguracion -PathType Leaf)) {
            try {
                $act = Set-RutaDeCentinelaEnConfig -RutaAnterior $ren.RutaAnterior -RutaNueva $ren.RutaNueva `
                    -Huella $ren.Huella -Ruta $RutaConfiguracion -Confirm:$false
                $configActualizada = [bool]$act.Escrito
                foreach ($ce in @($Configuracion.centinelas)) {
                    if (('' + $ce.ruta).Equals($ren.RutaAnterior, [System.StringComparison]::OrdinalIgnoreCase)) {
                        $ce.ruta = $ren.RutaNueva
                    }
                }
            }
            catch {
                Write-RegistroRespaldo -Nivel 'ATENCION' -Etapa 'centinela' `
                    -Mensaje ("No se pudo actualizar la ruta del centinela en configuracion: {0}" -f $_.Exception.Message)
            }
        }

        $renombresHechos.Add([pscustomobject]@{
            RaizAnterior      = $ren.RaizAnterior
            RaizNueva         = $ren.RaizNueva
            DestinoMigrado    = [bool]$migracion.Migrada
            ConfigActualizada = $configActualizada
            Motivo            = $migracion.Motivo
        })
    }
    $resultado.Renombres = $renombresHechos.ToArray()
    Write-RegistroRespaldo -Etapa 'centinela' -Mensaje "Centinelas correctos: $($cent.Revisados)."

    # --- Etapa 3: medir el cambio de TODAS las raices antes de copiar -------
    $carpetaProg = if (-not $Simular) { Get-CarpetaDeEstado -Configuracion $Configuracion } else { '' }
    try {
    $cambios = New-Object System.Collections.Generic.List[psobject]
    $idxMed = 0
    $totalRaices = @($raices).Count

    foreach ($r in $raices) {
        $idxMed++
        if ($carpetaProg) {
            Write-ProgresoDeOperacion -Operacion 'nodo' -Fase 'midiendo' -Objetivo 'Nodo SMB' `
                -Elemento (Split-Path -Path $r.Ruta -Leaf) -Hechos ($idxMed - 1) -Totales $totalRaices `
                -Unidad 'raices' -Carpeta $carpetaProg -Confirm:$false
        }
        if (-not (Test-OrigenUtilizable -Raiz $r)) {
            $resultado.Abortada = $true
            $resultado.Motivo = "Guarda de origen: $($r.Ruta) no es utilizable."
            $resultado.Causa = 'origenInutilizable'
            $resultado.Cambios = $cambios.ToArray()
            return [pscustomobject]$resultado
        }
        $destino = Get-RutaEnDestino -RutaOrigen $r.Ruta -RaizDestino $raizNodo -Traducciones $traducciones
        $cambios.Add((Measure-CambioDeRaiz -Raiz $r -Destino $destino))
    }
    $resultado.Cambios = $cambios.ToArray()

    # LA MEDIDA SE TOMA Y SE PUBLICA, PERO YA NO DETIENE NADA (ADR-0085).
    # Aqui vivia el freno de la capa 2. Se retiro el 2026-09-08 por decision del
    # responsable, con las cifras del rescate delante: en tres dias de vida util
    # no evito ni un solo incidente y produjo los DOS unicos abortos que dejaron
    # al equipo sin respaldo automatico durante cuatro dias.
    #
    # Lo que queda cubierto, y por que esto no deja la casa abierta:
    #   cifrado masivo    -> capa 3, los ocho centinelas. Un cifrador que toque
    #                        una raiz toca su centinela, y eso SI aborta.
    #   origen vacio      -> Test-OrigenUtilizable, justo arriba.
    #   origen ausente    -> Test-OrigenUtilizable, justo arriba.
    #
    # Lo que queda SIN cubrir, y hay que decirlo en voz alta: un borrado masivo
    # PARCIAL que no toque ningun centinela. El ADR lo documenta entero.
    #
    # El conteo sigue en $resultado.Cambios: la opcion [2] del tablero lo
    # ensena antes de copiar, que es donde una persona puede mirarlo y parar.

    # --- Etapa 3b: cabe ---------------------------------------------------
    # VA DESPUES DE MEDIR PORQUE BEBE DE LA MEDIDA, y antes de copiar porque es
    # una guarda: como las otras tres, no escribe un byte en el destino.
    [int64]$bytesTotales = 0
    $sinMedir = 0
    foreach ($c in $resultado.Cambios) {
        $bytesTotales += [int64]$c.BytesACopiar
        $sinMedir += [int]$c.BytesSinMedir
    }
    if ($sinMedir -gt 0) {
        Write-RegistroRespaldo -Nivel 'ATENCION' -Etapa 'guarda' -Mensaje (
            '{0} archivos aparecieron entre la medida y el conteo: la suma de bytes es un MINIMO.' -f $sinMedir)
    }
    $espacio = Test-EspacioEnDestino -Unc $unc -BytesNecesarios $bytesTotales
    $resultado.Espacio = $espacio
    if (-not $espacio.Cabe) {
        $resultado.Abortada = $true
        $resultado.Motivo = ('NO CABE EN EL NODO. Se copiarian {0:N2} GiB y quedan {1:N2} GiB libres. No se escribe nada.' -f
            ($espacio.Necesarios / 1GB), ($espacio.Libres / 1GB))
        $resultado.Causa = 'sinEspacio'
        return [pscustomobject]$resultado
    }

    # --- Etapa 4: copiar ----------------------------------------------------
    if ($Simular) {
        Write-RegistroRespaldo -Etapa 'copia' -Mensaje 'Simulacion: hasta aqui llega. No se copia nada.'
        $resultado.Fin = Get-Date
        return [pscustomobject]$resultado
    }

    $cambiosPorRaiz = @{}
    foreach ($c in @($resultado.Cambios)) {
        if ($c -and $c.Raiz) { $cambiosPorRaiz[$c.Raiz.ToLowerInvariant()] = $c }
    }

    # EL AVANCE SE CUENTA EN ARCHIVOS, NO EN RAICES. La etapa 3 ya midio cuantos
    # hay que copiar, asi que la barra puede decir "312 de 1076" en vez de
    # quedarse quieta en "3 de 8" mientras C:\dev copia mil archivos: una barra
    # parada se lee como colgado, y es lo que llevo a matar una corrida a mano
    # el 2026-09-02. Sin nada que copiar se sigue contando en raices.
    $totalACopiar = 0
    foreach ($c in @($resultado.Cambios)) { if ($c) { $totalACopiar += [int]$c.ACopiar } }
    $hechosCopia = 0

    $copias = New-Object System.Collections.Generic.List[psobject]
    $idxCop = 0
    foreach ($r in $raices) {
        $idxCop++
        $hojaCop = Split-Path -Path $r.Ruta -Leaf
        $detalleCop = 'raiz {0} de {1}' -f $idxCop, $totalRaices
        $avanceCop = $null
        if ($carpetaProg -and $totalACopiar -gt 0) {
            Write-ProgresoDeOperacion -Operacion 'nodo' -Fase 'copiando' -Objetivo 'Nodo SMB' `
                -Elemento $hojaCop -Hechos $hechosCopia -Totales $totalACopiar -Unidad 'archivos' `
                -Detalle $detalleCop -Carpeta $carpetaProg -Confirm:$false
            $baseCop = $hechosCopia
            $avanceCop = {
                param($n)
                Write-ProgresoDeOperacion -Operacion 'nodo' -Fase 'copiando' -Objetivo 'Nodo SMB' `
                    -Elemento $hojaCop -Hechos ([Math]::Min($totalACopiar, $baseCop + $n)) -Totales $totalACopiar `
                    -Unidad 'archivos' -Detalle $detalleCop -Carpeta $carpetaProg -Confirm:$false
            }.GetNewClosure()
        }
        elseif ($carpetaProg) {
            Write-ProgresoDeOperacion -Operacion 'nodo' -Fase 'copiando' -Objetivo 'Nodo SMB' `
                -Elemento $hojaCop -Hechos ($idxCop - 1) -Totales $totalRaices `
                -Unidad 'raices' -Carpeta $carpetaProg -Confirm:$false
        }
        $destino = Get-RutaEnDestino -RutaOrigen $r.Ruta -RaizDestino $raizNodo -Traducciones $traducciones
        $accion = 'Copiar clase {0} a {1}' -f $r.Clase, $destino
        if (-not $PSCmdlet.ShouldProcess($r.Ruta, $accion)) { continue }

        # Si la pasada en seco de Etapa 3 ya confirmo 0 archivos a copiar, 0 a
        # borrar, destino existente y salida limpia de robocopy (0, o 2 en clase
        # A por sobrantes conservados a proposito), omitir la segunda pasada SMB
        # ahorra recorridos redundantes sin perder fidelidad en RAICES.tsv.
        $med = $null
        $claveRaiz = $r.Ruta.ToLowerInvariant()
        if ($cambiosPorRaiz.ContainsKey($claveRaiz)) { $med = $cambiosPorRaiz[$claveRaiz] }
        $codigoLimpioSinCambios = ($med -and ($med.CodigoRobocopy -eq 0 -or ($r.Clase -eq 'A' -and $med.CodigoRobocopy -eq 2)))
        if ($codigoLimpioSinCambios -and -not $med.PrimeraSiembra -and
            $med.ACopiar -eq 0 -and $med.Borraria -eq 0 -and @($med.SinClasificar).Count -eq 0) {
            $res = [pscustomobject]@{
                Origen            = $r.Ruta
                Destino           = $destino
                Clase             = $r.Clase
                Codigo            = 0
                Correcto          = $true
                SoloListar        = $false
                ACopiar           = @()
                ABorrar           = @()
                SinClasificar     = @()
                NumACopiar        = 0
                NumABorrar        = 0
                OmitidaSinCambios = $true
            }
            $copias.Add($res)
            Write-RegistroRespaldo -Etapa 'copia' -Mensaje "OK $($r.Ruta) -> $destino (sin cambios en etapa 3, robocopy omitido)"
            continue
        }

        $res = Invoke-Robocopy -Origen $r.Ruta -Destino $destino -Clase $r.Clase -AlAvanzar $avanceCop
        $copias.Add($res)
        # Lo medido manda sobre lo contado al vuelo: robocopy lista tambien
        # algun archivo que ya no tiene que copiar, y la barra no debe pasarse.
        if ($med) { $hechosCopia += [int]$med.ACopiar } else { $hechosCopia += [int]$res.NumACopiar }
        if ($res.Correcto) {
            Write-RegistroRespaldo -Etapa 'copia' -Mensaje "OK $($r.Ruta) -> $destino (robocopy $($res.Codigo))"
        }
        else {
            Write-RegistroRespaldo -Nivel 'ERROR' -Etapa 'copia' -Mensaje "FALLO $($r.Ruta) -> $destino (robocopy $($res.Codigo), >= 8 es error)"
        }
    }
    $resultado.Copias = $copias.ToArray()
    $resultado.Fin = Get-Date
    return [pscustomobject]$resultado
    }
    finally {
        if ($carpetaProg) { Remove-ProgresoDeOperacion -Carpeta $carpetaProg -Operacion 'nodo' -Confirm:$false }
    }
}

# ---------------------------------------------------------------------------
#  La envoltura de estado, avisos y testigo - Fase 3
# ---------------------------------------------------------------------------

function Invoke-CorridaConEstado {
    <#
        .SYNOPSIS
            Corre el respaldo dejando rastro: ESTADO.txt, marca, evento y latido.
        .DESCRIPTION
            ENVOLTURA Y NO HILO SUELTO, a proposito. `Invoke-CorridaDeRespaldo`
            tiene siete puntos de salida -cada guarda que aborta es uno-, y
            escribir el estado en cada uno significa que el dia que se anada la
            octava guarda alguien se olvidara. Aqui el `finally` no se puede
            olvidar: pase lo que pase dentro, la marca se retira y el estado
            queda escrito.

            EL ORDEN IMPORTA. La marca se pone ANTES de empezar y se retira en el
            `finally`; si el motor muere a mitad, la marca se queda y el indicador
            la ve VIEJA -o con su PID muerto- y pinta FALLA. Es el criterio 9 de
            la seccion 15: matar el motor a media corrida pone el icono ROJO, no
            verde.
        .PARAMETER Configuracion
            El objeto de configuracion completo.
        .PARAMETER Simular
            No copia: informa.
        .PARAMETER SaltarDeuda
            Omite la etapa 0.
        .PARAMETER Programada
            La disparo el Programador de tareas, no una persona. Decide si esta
            corrida cuenta contra una ventana de la cadencia o no pertenece a
            ninguna -y por tanto si el registro puede llamarla TARDE-.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    [OutputType([psobject])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion,
        [switch] $Simular,
        [switch] $SaltarDeuda,
        [switch] $Programada,

        # Hace falta para poder invocar verificar.ps1 con la MISMA
        # configuracion: el objeto ya resuelto no sirve, porque ese guion tiene
        # su propio param() y no se puede cargar con punto (hay una prueba que
        # lo impide, y el 02/09 costo una simulacion que copio de verdad).
        [AllowEmptyString()]
        [string] $RutaConfiguracion = ''
    )

    if (-not $PSCmdlet.ShouldProcess('la corrida completa', 'Ejecutar respaldo')) { $Simular = $true }

    # La carpeta de estado sale de la CONFIGURACION, no de una ruta fija. Sin
    # esto, el arenero de pruebas escribia su ESTADO.txt encima del de
    # produccion y el indicador acababa pintando el resultado de una prueba
    # -medido el 2026-09-02-. Ademas es lo que el criterio 12 pide: clonar el
    # proyecto en otra maquina debe funcionar cambiando SOLO 3-Config.
    $carpetaEstado = Get-CarpetaDeEstado -Configuracion $Configuracion

    $rutaSistema = $null
    try {
        $rutaSistema = '{0}\{1}\{2}\_SISTEMA' -f `
            $Configuracion.destinos.nodo.unc.TrimEnd('\'),
            $Configuracion.destinos.nodo.raiz,
            $Configuracion.destinos.nodo.prefijoEquipo
    }
    catch { $rutaSistema = $null }

    # A QUE VENTANA PERTENECE ESTA CORRIDA. Es lo que hace auditable el sorteo:
    # con una hora fija bastaba anotar la hora, pero con un minuto sorteado
    # dentro de una ventana el registro tiene que poder afirmar que esa hora
    # CAIA DENTRO de la que le tocaba -o que no caia, y entonces es una corrida
    # recuperada por StartWhenAvailable despues de un apagon-. Sin esa linea, el
    # registro no distingue "todavia no le tocaba" de "no corrio".
    #
    # PERO SOLO SI LA DISPARO EL PROGRAMADOR. Una corrida a mano no pertenece a
    # ninguna ventana, y decir que "llego tarde" a una cita que no tenia es una
    # afirmacion falsa del sistema sobre si mismo. Se vio el 2026-09-02 en la
    # pantalla del responsable: pulso [2] simular a las 17:30 y el registro la
    # acuso de TARDE contra la ventana de las 12:00-15:00.
    #
    # UN PROBLEMA DE CADENCIA NO TUMBA LA CORRIDA. Copiar es lo importante y
    # anotar es lo secundario, que es el mismo orden que ya sigue el testigo.
    # Las dos declaradas ANTES del try: con StrictMode, leer una variable que el
    # try no llego a asignar es un error, y aqui se leen mas abajo.
    $ventana  = $null
    $cadencia = $null
    try {
        $cadencia = Get-CadenciaDeCorrida -Configuracion $Configuracion
        if ($Programada) {
            $ventana = Get-VentanaDeCorrida -Momento (Get-Date) -Cadencia $cadencia
            $nivelVentana = if ($ventana.ATiempo) { 'OK' } else { 'ATENCION' }
            Write-RegistroRespaldo -Nivel $nivelVentana -Etapa 'cadencia' -Mensaje $ventana.Descripcion
        }
        else {
            Write-RegistroRespaldo -Nivel 'OK' -Etapa 'cadencia' `
                -Mensaje ('corrida A MANO a las {0:HH:mm} - no pertenece a ninguna ventana y no cuenta contra la cadencia' -f (Get-Date))
        }
    }
    catch {
        Write-RegistroRespaldo -Nivel 'ATENCION' -Etapa 'cadencia' `
            -Mensaje "No se pudo situar la corrida en su ventana: $($_.Exception.Message)"
    }

    # UNA SOLA CORRIDA A LA VEZ, Y LA PUERTA VA EN EL MOTOR. Hasta el
    # 2026-11-29 la ponia solo el tablero, asi que una corrida programada que
    # cayera mientras otra -lanzada a mano, o la copia fria- seguia viva entraba
    # igual: dos robocopy sobre el mismo destino y una sola marca, que el que
    # acabara antes retiraba dejando al otro sin rastro. Se sale sin escribir
    # estado: no hay nada que juzgar, la que esta corriendo lo escribira.
    if (-not $Simular) {
        $viva = Get-MarcaDeCorrida -Carpeta $carpetaEstado
        if ($viva.Existe -and $viva.ProcesoVivo -and -not $viva.Vieja -and $viva.Pid -ne $PID) {
            $motivoViva = 'Ya hay una corrida en marcha ({0}, pid {1}, desde hace {2} min): esta no arranca.' -f $viva.Tipo, $viva.Pid, $viva.Minutos
            Write-RegistroRespaldo -Nivel 'ATENCION' -Etapa 'corrida' -Mensaje $motivoViva
            return [pscustomobject]@{
                Inicio = Get-Date; Fin = Get-Date; Simulada = $false; Abortada = $true; Omitida = $true
                Motivo = $motivoViva; Causa = 'otraCorridaEnCurso'
                Raices = @(); Huerfanos = @(); Secretos = @(); Cambios = @(); Copias = @(); Renombres = @()
                Deuda = $null; Centinelas = $null; Espacio = $null
            }
        }
    }

    $resultado = $null
    try {
        if (-not $Simular) {
            Enter-MarcaDeCorrida -Carpeta $carpetaEstado -Confirm:$false | Out-Null
            Write-EstadoRespaldo -Estado 'Copiando' -Detalle 'Corrida en curso' -Carpeta $carpetaEstado -Confirm:$false
            # SOLO LA CORRIDA PROGRAMADA ABRE EL TESTIGO, y esto no estaba asi:
            # el /start salia en TODA corrida, tambien en la que se lanza a mano
            # desde el menu. Como el verde exige ademas una verificacion, una
            # corrida a mano dejaba el check ABIERTO y sin cerrar nunca -- y
            # pasado el margen, Healthchecks lo daba por caido y avisaba por
            # Telegram de un sistema perfectamente sano.
            #
            # El testigo vigila el AUTOMATISMO. Quien pulsa una opcion ya esta
            # delante de la pantalla y no necesita un vigilante externo. Es la
            # misma distincion que -DesdeTarea ya trajo el 02/09 para que una
            # corrida a mano no saliera acusada de llegar tarde a una ventana.
            if ($Programada) {
                Send-LatidoDelCliente -Senal 'Inicio' -Detalle 'corrida iniciada' -Confirm:$false | Out-Null
            }
        }

        $resultado = Invoke-CorridaDeRespaldo -Configuracion $Configuracion `
            -Simular:$Simular -SaltarDeuda:$SaltarDeuda `
            -RutaConfiguracion $RutaConfiguracion -Confirm:$false
    }
    catch {
        # LO QUE FALTABA, Y DEJABA EL ICONO EN VERDE.
        #
        # Aqui habia un try/finally SIN catch. El finally retira la marca -- eso
        # funcionaba -- pero el estado se escribe MAS ABAJO, fuera del try. Una
        # excepcion se llevaba por delante todo lo que viene despues, asi que
        # quedaba: sin marca y con ESTADO.txt puesto en 'Copiando'.
        #
        # Y ESE PAR NO LO CAZABA NADIE. El indicador pregunta por orden: marca
        # vieja -no hay marca, el finally la quito-, estado en Falla o Atencion
        # -dice 'Copiando', que no es ninguno de los dos- y acaba cayendo en su
        # ultimo return, que es PROTEGIDO. Verde durante 22 h, despues ambar por
        # antiguedad, y rojo jamas. Reproducido el 2026-09-14.
        #
        # Es exactamente la mentira tranquilizadora contra la que se escribio
        # ADR-0074, y el comentario de esta misma funcion la desmentia sin querer:
        # "pase lo que pase dentro, la marca se retira y el estado queda escrito".
        # Lo primero era verdad; lo segundo, solo si no habia excepcion.
        #
        # POR DONDE SE LLEGA AQUI DE VERDAD, que no es teorico: Get-FileHash sobre
        # un centinela que esta pero no se puede leer -sector muerto, bloqueo,
        # permisos-, Get-RutaEnDestino cuando una raiz no tiene traduccion
        # declarada, o cualquier cosa nueva que se anada manana. El caso "matan el
        # motor" ya salia bien -la marca se queda y su PID muere-, y sigue igual.
        #
        # SE ANOTA Y SE RELANZA. Nadie aqui sabe arreglar una excepcion imprevista
        # y tragarsela seria peor: quien invoco al motor tiene que enterarse. Lo
        # unico que se hace es dejar el rastro que faltaba antes de que suba.
        $fallo = $_
        if (-not $Simular) {
            # EL RASTRO NO PUEDE MORIR POR UN SEGUNDO FALLO. Si el nodo esta
            # caido o el disco lleno, cada una de estas cuatro cosas puede
            # lanzar a su vez, y una excepcion dentro de un catch TAPA la
            # original -- que es la unica que explica lo que paso.
            try {
                $porque = $fallo.Exception.Message
                Write-RegistroRespaldo -Nivel 'ERROR' -Etapa 'corrida' `
                    -Mensaje "LA CORRIDA MURIO POR UNA EXCEPCION NO PREVISTA: $porque"

                # `causa` = 'excepcion' y no una de las conocidas. Resolve-EstadoVigente
                # solo rebaja a ambar la que se cura sola -el nodo que no respondia-;
                # esta no se cura sola y tiene que quedarse en ROJO hasta que una
                # persona mire el registro del dia.
                Write-EstadoRespaldo -Estado 'Falla' `
                    -Detalle "La corrida murio a mitad: $porque" `
                    -Datos @{ causa = 'excepcion' } -Carpeta $carpetaEstado -Confirm:$false

                if ($rutaSistema) {
                    Publish-EstadoAlNodo -RutaSistema $rutaSistema -Carpeta $carpetaEstado -Confirm:$false | Out-Null
                    Send-EventoAlNodo -Nivel 'ERROR' -Situacion 'respaldo.excepcion' `
                        -Mensaje "La corrida murio a mitad: $porque" `
                        -Hechos @{ etapa = 'desconocida' } -RutaSistema $rutaSistema -Confirm:$false | Out-Null
                }

                # El testigo se abrio con /start al empezar; si no se cierra, se
                # pondra rojo solo al pasar el margen. Cerrarlo en rojo AHORA dice
                # lo mismo pero sin esperar.
                if ($Programada) {
                    Send-LatidoDelCliente -Senal 'Mal' -Detalle "corrida muerta: $porque" -Confirm:$false | Out-Null
                }
            }
            catch {
                Write-Warning "Ademas fallo al dejar constancia de la corrida muerta: $($_.Exception.Message)"
            }
        }
        throw $fallo
    }
    finally {
        if (-not $Simular) {
            Remove-ProgresoDeOperacion -Carpeta $carpetaEstado -Operacion 'nodo' -Confirm:$false
            Exit-MarcaDeCorrida -Carpeta $carpetaEstado -Confirm:$false
        }
    }

    if ($Simular -or $null -eq $resultado) { return $resultado }

    # --- Que estado deja esta corrida --------------------------------------
    $fallos = @($resultado.Copias | Where-Object { -not $_.Correcto })
    if ($resultado.Abortada) {
        # YA NO HAY FRENO QUE DISTINGUIR (ADR-0085). Antes, aqui se separaba la
        # parada prudente del freno -ambar, espera una decision- del centinela
        # alterado -rojo, algo esta tocando archivos que nadie usa-. Retirada la
        # capa 2, todo aborto que llegue hasta aqui es de los que NO admiten
        # autorizacion: centinela, origen inutilizable o deuda sin saldar.
        # Pintarlos de ambar seria rebajar un rojo.
        $estado = 'Falla'; $nivel = 'ERROR'; $situacion = 'respaldo.abortado'
        $detalle = $resultado.Motivo
    }
    elseif ($fallos.Count -gt 0) {
        $estado = 'Falla'; $nivel = 'ERROR'; $situacion = 'respaldo.copia_fallida'
        $detalle = "{0} de {1} raices no se copiaron bien" -f $fallos.Count, $resultado.Copias.Count
    }
    else {
        $estado = 'Protegido'; $nivel = 'OK'; $situacion = 'respaldo.correcto'
        $copiados = 0
        foreach ($c in $resultado.Copias) { $copiados += $c.NumACopiar }
        $detalle = "{0} raices al dia, {1} archivos copiados" -f $resultado.Copias.Count, $copiados
    }

    $huerfanosNuevosEstado = @($resultado.Huerfanos | Where-Object { -not (($_.PSObject.Properties.Name -contains 'Conocido') -and $_.Conocido) })
    $huerfanosConocidosEstado = @($resultado.Huerfanos | Where-Object { ($_.PSObject.Properties.Name -contains 'Conocido') -and $_.Conocido })
    $datos = @{
        raices    = @($resultado.Raices).Count
        huerfanos = $huerfanosNuevosEstado.Count
        copias    = @($resultado.Copias).Count
        fallos    = $fallos.Count
    }
    if ($huerfanosConocidosEstado.Count -gt 0) {
        $datos['huerfanos_conocidos'] = $huerfanosConocidosEstado.Count
    }

    # UN ABORTO NO ES UNA COPIA, Y EL TABLERO NECESITA PODER DISTINGUIRLO.
    #
    # `momento` es cuando corrio ESTA corrida, haya copiado o no. El tablero lo
    # pintaba como "ult. copia" y por eso el 04/09 anunciaba "ult. copia hoy
    # 20:47" de una corrida que aborto en el freno con copias=0. La linea mas
    # tranquilizadora del tablero era la mas falsa, que es exactamente el engano
    # contra el que se escribio ADR-0074.
    #
    # `copia_momento` SOLO se escribe cuando la corrida llego a copiar y termino
    # sin fallos. Write-EstadoRespaldo hereda la familia `copia_*`, asi que
    # una corrida que aborta deja intacto el valor de la ultima que si copio, y
    # la edad de esa copia crece sola hasta que haya otra buena. Si nunca hubo
    # ninguna, la clave no existe y el tablero dice "nunca" -- que es distinto de
    # decir una fecha vieja, y mucho mas distinto de decir "hoy".
    #
    # UNA COPIA BUENA DE CERO ARCHIVOS SIGUE SIENDO UNA COPIA BUENA: significa
    # "comprobado que todo estaba al dia". Por eso la condicion es el estado de
    # la corrida y no el numero de archivos escritos, que se publica aparte.
    if ($estado -eq 'Protegido') {
        $datos['copia_momento']  = Get-Date -Format 's'
        $escritos = 0
        foreach ($c in $resultado.Copias) { $escritos += [int]$c.NumACopiar }
        $datos['copia_archivos'] = $escritos
    }

    # LA VENTANA VIAJA A ESTADO.txt, y hace falta para que el tablero pueda decir
    # "todavia no le tocaba" en vez de callarse: sin ella, quien abra la ventana
    # a las 09:00 no sabe si el sistema esta esperando o parado.
    #
    # SE ANOTA LA VENTANA Y NO UNA HORA, y esto se escribio mal primero. Se puso
    # `proxima` sacada de NextRunTime creyendo que traia el sorteo ya hecho.
    # NO LO TRAE: diez lecturas seguidas dan diez horas distintas -el Programador
    # sortea en cada consulta y solo fija el minuto al disparar-. Guardar esa
    # muestra habria puesto en ESTADO.txt un numero que se lee como promesa y
    # cambia solo, que es la clase de mentira que este archivo existe para no
    # cometer.
    if ($ventana) {
        $datos['ventana']         = $ventana.Ventana
        $datos['ventana_indice']  = '{0}/{1}' -f $ventana.Indice, $ventana.Total
        $datos['ventana_atiempo'] = $ventana.ATiempo
    }
    else {
        # "a mano" y no una ventana inventada. Que la ultima corrida la lanzara
        # una persona es un dato distinto de que llegara tarde a una cita, y el
        # tablero tiene que poder decirlo sin adornar.
        $datos['ventana'] = 'a mano'
    }
    if ($cadencia) {
        $excluirVentanaActual = [bool]($ventana -and $ventana.ATiempo)
        $siguiente = Get-ProximaVentanaDeCorrida -Cadencia $cadencia -ExcluirActual:$excluirVentanaActual
        $datos['proxima_ventana'] = $siguiente.Ventana
        $datos['proxima_inicio']  = $siguiente.Inicio.ToString('s')

        # EL UMBRAL VIAJA CON EL ESTADO, Y NO ES UN DATO DE ADORNO.
        #
        # ESTADO.txt se publica tambien en el nodo (Publish-EstadoAlNodo), y
        # desde el 2026-09-02 el nodo lo lee para decir si el respaldo de este
        # equipo esta al dia. El umbral que separa "al dia" de "viejo" vive en
        # `cadencia.horasParaAvisar` de respaldo.jsonc, que es un archivo del
        # EQUIPO: el nodo no lo puede leer.
        #
        # Si el nodo se escribiera su propio 22, habria DOS criterios para la
        # misma pregunta y el dia que alguien separase las ventanas aqui, el
        # nodo seguiria juzgando con el numero viejo -y las dos pantallas se
        # contradirian sin que nada fallara-. Es exactamente lo que
        # 05_OPERACION seccion 4.1 prohibe y lo que la 13.3 exigio del testigo.
        #
        # Asi que lo publica quien lo posee. El nodo lo usa si esta; si falta,
        # se queda con su valor por omision y LO DICE.
        $datos['horas_para_avisar'] = $cadencia.HorasParaAvisar
        $datos['hueco_maximo_horas'] = $cadencia.HuecoNominalMaximoHoras
        $datos['equipo'] = $Configuracion.equipo
    }

    # CUANTO CAMBIO DE VERDAD EN LA ULTIMA CORRIDA. Retirada la capa 2 ya no
    # hay umbral con el que comparar, y por eso esta cifra importa MAS que
    # antes y no menos: es lo unico que queda para notar de un vistazo que una
    # corrida movio diez veces lo normal. El tablero la ensena sin veredicto,
    # que es lo honesto: quien mira decide.
    $medido = @($resultado.Cambios | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_.Porcentaje })
    if ($medido.Count -gt 0) {
        $datos['cambio'] = '{0:N1}' -f (($medido | Measure-Object -Maximum).Maximum)
    }
    if ($resultado.Centinelas) {
        $revisados = [int]$resultado.Centinelas.Revisados
        $malos = @($resultado.Centinelas.Fallos).Count
        $datos['centinelas'] = '{0}/{1}' -f ($revisados - $malos), $revisados
    }
    # La causa viaja a ESTADO.txt para que el indicador pueda preguntarse si el
    # motivo del fallo SIGUE VIGENTE. Sin ella solo queda una frase en prosa, y
    # adivinar el estado del sistema leyendo prosa es como se construyen los
    # semaforos que mienten.
    if ($resultado.Causa) { $datos['causa'] = $resultado.Causa }
    Write-EstadoRespaldo -Estado $estado -Detalle $detalle -Datos $datos -Carpeta $carpetaEstado -Confirm:$false

    # LA TABLA POR RAIZ, QUE ES LA RESPUESTA A "QUE EXACTAMENTE". El tablero no
    # puede recorrer ocho raices por SMB cada vez que se abre, asi que la anota
    # quien acaba de medirla.
    Write-EstadoPorRaiz -Destino 'nodo' -Copias @($resultado.Copias) -Carpeta $carpetaEstado -Confirm:$false

    # La copia en el nodo, que pide la seccion 8. Va DESPUES de escribir el
    # original y antes de emitir: si el nodo esta, queda publicado; si no, se
    # anota y la corrida sigue siendo valida.
    if ($rutaSistema) { Publish-EstadoAlNodo -RutaSistema $rutaSistema -Carpeta $carpetaEstado -Confirm:$false | Out-Null }

    $emision = @{ Nivel = $nivel; Situacion = $situacion; Mensaje = $detalle; Hechos = $datos }
    if ($rutaSistema) { $emision['RutaSistema'] = $rutaSistema }
    Send-EventoAlNodo @emision -Confirm:$false | Out-Null

    # EL CIERRE DEL TESTIGO. Todo latido que se abrio hay que cerrarlo, asi que
    # esto va bajo la MISMA condicion que el /start: solo la corrida programada.
    if ($Programada) {
        if ($estado -ne 'Protegido') {
            # Una corrida que no llego a buen puerto no se verifica: no hay nada
            # nuevo que cotejar y serian minutos de leer archivos por la red
            # para confirmar lo que ya se sabe.
            Send-LatidoDelCliente -Senal 'Mal' -Detalle $detalle -Confirm:$false | Out-Null
        }
        else {
            # EL VERDE NO SE MANDA AQUI, Y ESA ES LA REGLA (ADR-0079). La
            # corrida termino, pero "termino" no es "esta bien": el verde exige
            # ademas que lo copiado SE LEA. Quien puede afirmarlo es
            # verificar.ps1, asi que se le pasa la pelota y el emite.
            #
            # Se invoca con & y NUNCA con punto: verificar.ps1 tiene param(), y
            # cargarlo con punto reinicia los interruptores del llamador. Eso
            # fue lo que el 2026-09-02 convirtio una "simulacion" en una copia
            # de verdad al disco frio.
            try {
                $argsCotejo = @{ EmitirLatido = $true; SoloHuellas = $true }
                if ($RutaConfiguracion) { $argsCotejo['RutaConfiguracion'] = $RutaConfiguracion }
                # LO QUE ESTA CORRIDA COPIO VIAJA AL COTEJO, y es lo que se lee
                # entero: releer lo que ya estaba lo deja al muestreo semanal
                # (seccion 9). Va aunque este vacio: vacio es "no copie nada",
                # que no es lo mismo que no decirlo.
                $recientes = New-Object System.Collections.Generic.List[string]
                foreach ($c in @($resultado.Copias)) {
                    foreach ($ruta in @($c.ACopiar)) { $recientes.Add(('' + $ruta).Trim()) }
                }
                $argsCotejo['Recientes'] = $recientes.ToArray()
                & "$PSScriptRoot\verificar.ps1" @argsCotejo | Out-Null
            }
            catch {
                # QUE EL COTEJO FALLE NO INVALIDA LA COPIA, que ya esta hecha y
                # escrita. Pero sin verde el testigo se pondra rojo por su
                # cuenta al pasar el margen, que es exactamente lo correcto:
                # nadie pudo afirmar que lo copiado se lee.
                Write-RegistroRespaldo -Nivel 'ATENCION' -Etapa 'testigo' `
                    -Mensaje "El cotejo posterior a la corrida fallo, asi que no hay latido verde: $($_.Exception.Message)"
            }
        }
    }

    # Limpieza ligera de registros >90 dias. Nunca tumba una corrida.
    Remove-RegistroAntiguo -CarpetaRegistro (Get-CarpetaDeRegistro -Configuracion $Configuracion) -DiasRetencion 90 -Confirm:$false | Out-Null

    # --- Automatismo post-corrida (Lab al nodo + disco frio si esta conectado) -
    # VA SIEMPRE AL FINAL, despues de retirar EN_CURSO.lock, publicar ESTADO.txt
    # y cerrar el testigo externo: un problema en el laboratorio o en el USB
    # nunca puede degradar el veredicto del nodo ni el latido a Healthchecks.
    if ($Programada -and $estado -eq 'Protegido') {
        try {
            $null = Invoke-AutomatismoPostCorrida -Configuracion $Configuracion `
                -RutaConfiguracion $RutaConfiguracion -CarpetaEstado $carpetaEstado -Confirm:$false
        }
        catch {
            Write-RegistroRespaldo -Nivel 'ATENCION' -Etapa 'automatismo' `
                -Mensaje "El automatismo post-corrida devolvio un error (el respaldo al nodo quedo sano): $($_.Exception.Message)"
        }
    }

    return $resultado
}

function Invoke-AutomatismoPostCorrida {
    <#
        .SYNOPSIS
            Al cerrar en verde una corrida programada, sincroniza deltas del
            laboratorio al nodo (si VMs apagadas) y dispara el disco frio si
            sigue conectado.
        .DESCRIPTION
            Corre secuencialmente: primero el laboratorio al nodo (solo si hay
            cambios y cero VMs abiertas) y despues dispara la tarea desacoplada
            NasRespaldo-DiscoFrio para no colisionar en LABORATORIO.lock.
        .PARAMETER Configuracion
            Objeto de configuracion completo.
        .PARAMETER RutaConfiguracion
            Ruta opcional del archivo .jsonc para pasarlo a laboratorio.ps1.
        .PARAMETER CarpetaEstado
            Carpeta de estado del cliente.
        .PARAMETER SoloEvaluar
            No ejecuta laboratorio.ps1 ni Start-ScheduledTask; devuelve la
            decision tomada (para pruebas deterministas).
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([psobject])]
    param(
        [Parameter(Mandatory)][psobject] $Configuracion,
        [AllowEmptyString()][string] $RutaConfiguracion = '',
        [AllowEmptyString()][string] $CarpetaEstado = '',
        [switch] $SoloEvaluar
    )

    $carpeta = if ($CarpetaEstado) { $CarpetaEstado } else { Get-CarpetaDeEstado -Configuracion $Configuracion }
    $auto = Get-AutomatismoDeDiscoFrio -Configuracion $Configuracion
    $salida = [ordered]@{
        Habilitado     = [bool]$auto.Habilitado
        LabElegible    = $false
        LabEjecutado   = $false
        MotivoLab      = 'no aplica'
        DiscoElegible  = $false
        DiscoDisparado = $false
        MotivoDisco    = 'no aplica'
    }

    if (-not $auto.Habilitado) {
        $salida.MotivoLab   = 'automatismo deshabilitado'
        $salida.MotivoDisco = 'automatismo deshabilitado'
        return [pscustomobject]$salida
    }

    # --- 1. Laboratorio VM -> Nodo (solo deltas, solo con VMs apagadas) ------
    if ($auto.LaboratorioAlNodo -eq 'siApagadas') {
        try {
            $fichaLab = Get-FichaDelLaboratorio -Configuracion $Configuracion
            if (-not $fichaLab) {
                $salida.MotivoLab = 'sin bloque laboratorio en configuracion'
            }
            elseif (-not (Test-Path -LiteralPath $fichaLab.Origen -PathType Container)) {
                $salida.MotivoLab = "origen del laboratorio ausente ($($fichaLab.Origen))"
            }
            elseif ($null -ne (Read-LecturaDelLaboratorio -Carpeta $carpeta)) {
                $salida.MotivoLab = 'lectura en la Pi en curso'
            }
            else {
                $marcaLab = Get-MarcaDeCorrida -Carpeta $carpeta -Archivo 'LABORATORIO.lock'
                if ($marcaLab.Existe -and -not $marcaLab.Vieja) {
                    $salida.MotivoLab = 'ya hay un guardado del laboratorio en curso'
                }
                else {
                    $abiertas = @(Get-VmAbiertaDelLaboratorio -Ficha $fichaLab)
                    if ($abiertas.Count -gt 0 -or (Test-VmxEnMarcha)) {
                        $quienes = if ($abiertas.Count -gt 0) { $abiertas -join ', ' } else { 'vmware-vmx activo' }
                        $salida.MotivoLab = "VMs encendidas o suspendidas ($quienes)"
                    }
                    else {
                        $estLab = Read-EstadoRespaldo -Carpeta $carpeta
                        $resLab = Get-ResumenDelLaboratorio -Configuracion $Configuracion -Estado $estLab
                        if ($resLab -and $resLab.NoAlDia -gt 0) {
                            $salida.LabElegible = $true
                            $salida.MotivoLab = ('{0} de {1} carpetas del laboratorio con cambios' -f $resLab.NoAlDia, $resLab.Vms)
                            if (-not $SoloEvaluar -and $PSCmdlet.ShouldProcess($fichaLab.Destino, 'Guardar deltas del laboratorio al nodo')) {
                                Write-RegistroRespaldo -Etapa 'automatismo' `
                                    -Mensaje ("Laboratorio VM con VMs apagadas ({0}): iniciando guardado delta al nodo." -f $salida.MotivoLab)
                                $argsLab = @{ Accion = 'Guardar' }
                                if ($RutaConfiguracion) { $argsLab['RutaConfiguracion'] = $RutaConfiguracion }
                                & "$PSScriptRoot\laboratorio.ps1" @argsLab -Confirm:$false | Out-Null
                                $salida.LabEjecutado = $true
                            }
                        }
                        else {
                            $salida.MotivoLab = 'laboratorio al dia en el nodo'
                        }
                    }
                }
            }
        }
        catch {
            $salida.MotivoLab = "error evaluando/guardando laboratorio: $($_.Exception.Message)"
            Write-RegistroRespaldo -Nivel 'ATENCION' -Etapa 'automatismo' -Mensaje $salida.MotivoLab
        }
    }
    else {
        $salida.MotivoLab = 'laboratorioAlNodo configurado en nunca'
    }

    # --- 2. Disco frio (si esta conectado y paso el cooldown) ----------------
    if ($auto.TrasCorridaProgramada) {
        try {
            $disco = Get-DiscoFrio -Configuracion $Configuracion 2>$null
            $estActual = Read-EstadoRespaldo -Carpeta $carpeta
            $mMotor = Get-MarcaDeCorrida -Carpeta $carpeta
            $mLab = Get-MarcaDeCorrida -Carpeta $carpeta -Archivo 'LABORATORIO.lock'
            $marcaActiva = ($mMotor.Existe -and -not $mMotor.Vieja) -or ($mLab.Existe -and -not $mLab.Vieja)

            $dec = Test-DebeDispararDiscoFrio -Automatismo $auto -Origen 'programada' `
                -DiscoConectado ($null -ne $disco) -Estado $estActual -MarcaActiva $marcaActiva
            $salida.DiscoElegible = [bool]$dec.Disparar
            $salida.MotivoDisco   = '' + $dec.Motivo

            if ($dec.Disparar -and -not $SoloEvaluar -and $PSCmdlet.ShouldProcess($auto.NombreTarea, 'Disparar tarea de disco frio')) {
                $tarea = Get-ScheduledTask -TaskName $auto.NombreTarea -ErrorAction SilentlyContinue
                if ($tarea -and $tarea.State -ne 'Disabled') {
                    Start-ScheduledTask -TaskName $auto.NombreTarea -ErrorAction Stop
                    $salida.DiscoDisparado = $true
                    Write-RegistroRespaldo -Etapa 'automatismo' `
                        -Mensaje ("Disco frio conectado en {0}; disparada tarea '{1}'." -f $disco.Raiz, $auto.NombreTarea)
                }
                else {
                    $salida.MotivoDisco = "la tarea '$($auto.NombreTarea)' no existe o esta deshabilitada"
                    Write-RegistroRespaldo -Nivel 'ATENCION' -Etapa 'automatismo' `
                        -Mensaje ("Disco frio conectado en {0}, pero {1}. Registrala con Registrar-Tarea.ps1 -Pieza DiscoFrio -Accion Registrar." -f $disco.Raiz, $salida.MotivoDisco)
                }
            }
        }
        catch {
            $salida.MotivoDisco = "error disparando disco frio: $($_.Exception.Message)"
            Write-RegistroRespaldo -Nivel 'ATENCION' -Etapa 'automatismo' -Mensaje $salida.MotivoDisco
        }
    }
    else {
        $salida.MotivoDisco = 'trasCorridaProgramada deshabilitado'
    }

    return [pscustomobject]$salida
}

# ---------------------------------------------------------------------------
#  Punto de entrada
#
#  Si el archivo se carga CON PUNTO -como hacen las pruebas para alcanzar
#  Test-Centinela y New-Centinela- no debe correr nada. Solo se ejecuta cuando
#  se le invoca como guion.
# ---------------------------------------------------------------------------

if ($MyInvocation.InvocationName -eq '.') {
    Write-Verbose 'respaldo.ps1 cargado con punto: se exponen las funciones y no se ejecuta ninguna corrida.'
    return
}

# LA VENTANA NEGRA, ESCONDIDA SI ES NUESTRA. Lanzado por la tarea o por un
# lanzador externo, este proceso creo su propia consola y aparecia una
# ventana en el escritorio en cada corrida. Lanzado desde una terminal
# abierta no se toca nada: ahi la ventana es de quien la abrio.
Hide-VentanaDeConsola | Out-Null

$parametrosConfig = @{}
if ($PSBoundParameters.ContainsKey('RutaConfiguracion')) { $parametrosConfig['Ruta'] = $RutaConfiguracion }
$configuracion = Get-ConfiguracionRespaldo @parametrosConfig

# -WhatIf es la forma estandar de pedir "ensename que harias"; la envoltura lo
# traduce a simulacion, asi que no hay dos caminos que mantener sincronizados.
$rutaCfg = if ($PSBoundParameters.ContainsKey('RutaConfiguracion')) {
    $RutaConfiguracion
}
else {
    Join-Path (Split-Path $PSScriptRoot -Parent) '3-Config\respaldo.jsonc'
}

Invoke-CorridaConEstado -Configuracion $configuracion `
    -Simular:$SoloSimular -SaltarDeuda:$OmitirDeuda `
    -Programada:$DesdeTarea -RutaConfiguracion $rutaCfg `
    -WhatIf:$WhatIfPreference -Confirm:$false
