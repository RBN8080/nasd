$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$ssh = (Get-Command ssh.exe -CommandType Application).Source
$formulario = [Windows.Forms.Form]::new()
$formulario.Text = 'NAS | Claves de inteligencia'
$formulario.ClientSize = [Drawing.Size]::new(510, 270)
$formulario.StartPosition = 'CenterScreen'
$formulario.FormBorderStyle = 'FixedDialog'
$formulario.MaximizeBox = $false
$formulario.MinimizeBox = $false

$panel = [Windows.Forms.TableLayoutPanel]::new()
$panel.Dock = 'Fill'
$panel.Padding = [Windows.Forms.Padding]::new(18)
$panel.ColumnCount = 1
$panel.RowCount = 7
foreach ($alto in @(24, 27, 32, 27, 32, 36)) {
    [void]$panel.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute', $alto))
}
[void]$panel.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent', 100))
$formulario.Controls.Add($panel)

$ayuda = [Windows.Forms.Label]::new()
$ayuda.Text = 'Pega las dos claves para guardarlas por SSH en el NAS.'
$ayuda.Dock = 'Fill'
$panel.Controls.Add($ayuda, 0, 0)

$campos = @{}
$fila = 1
foreach ($proveedor in @('Shodan', 'IP2Location.io')) {
    $etiqueta = [Windows.Forms.Label]::new()
    $etiqueta.Text = $proveedor
    $etiqueta.TextAlign = 'BottomLeft'
    $etiqueta.Dock = 'Fill'
    $panel.Controls.Add($etiqueta, 0, $fila)
    $entrada = [Windows.Forms.TextBox]::new()
    $entrada.UseSystemPasswordChar = $true
    $entrada.MaxLength = 513
    $entrada.Dock = 'Top'
    $panel.Controls.Add($entrada, 0, $fila + 1)
    $campos[$proveedor] = $entrada
    $fila += 2
}

$boton = [Windows.Forms.Button]::new()
$boton.Text = 'Guardar y activar'
$boton.AutoSize = $true
$panel.Controls.Add($boton, 0, 5)
$formulario.AcceptButton = $boton
$mensaje = [Windows.Forms.Label]::new()
$mensaje.Dock = 'Fill'
$panel.Controls.Add($mensaje, 0, 6)

$operacion = @{ Proceso = $null; Limite = [DateTime]::MinValue }
$temporizador = [Windows.Forms.Timer]::new()
$temporizador.Interval = 300
$temporizador.Add_Tick({
    $proceso = $operacion.Proceso
    if (!$proceso.HasExited -and [DateTime]::UtcNow -lt $operacion.Limite) { return }
    $temporizador.Stop()
    $correcto = $proceso.HasExited -and $proceso.ExitCode -eq 0
    if (!$proceso.HasExited) { $proceso.Kill() }
    $proceso.Dispose()
    $operacion.Proceso = $null
    if ($correcto) {
        $mensaje.Text = 'Claves guardadas. El servicio del NAS está activo.'
        return
    }
    $mensaje.Text = 'El NAS no confirmó la operación. Comprueba el acceso SSH y vuelve a intentar.'
    $boton.Enabled = $true
})

$boton.Add_Click({
    $shodan = $campos['Shodan']
    $ubicacion = $campos['IP2Location.io']
    if ($shodan.Text -cnotmatch '^[!-~]{1,512}\z' -or $ubicacion.Text -cnotmatch '^[!-~]{1,512}\z') {
        $mensaje.Text = 'Pega las dos claves completas, sin espacios ni saltos de línea.'
        return
    }
    $boton.Enabled = $false
    $mensaje.Text = 'Guardando las claves y activando las fuentes en el NAS…'
    $inicio = [Diagnostics.ProcessStartInfo]::new()
    $inicio.FileName = $ssh
    $inicio.Arguments = '-T -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=8 rpi "sudo -n /usr/local/sbin/nas-inteligencia red-stdin && sudo -n systemctl restart nasd && systemctl is-active --quiet nasd"'
    $inicio.UseShellExecute = $false
    $inicio.CreateNoWindow = $true
    $inicio.RedirectStandardInput = $true
    $inicio.RedirectStandardOutput = $true
    $inicio.RedirectStandardError = $true
    $proceso = [Diagnostics.Process]::new()
    $proceso.StartInfo = $inicio
    try {
        if (!$proceso.Start()) { throw 'SSH no inició.' }
        $proceso.BeginOutputReadLine()
        $proceso.BeginErrorReadLine()
        $proceso.StandardInput.NewLine = [string][char]10
        $proceso.StandardInput.WriteLine($shodan.Text)
        $proceso.StandardInput.WriteLine($ubicacion.Text)
        $proceso.StandardInput.Close()
        $operacion.Proceso = $proceso
        $operacion.Limite = [DateTime]::UtcNow.AddMinutes(2)
        $temporizador.Start()
    } catch {
        try { if (!$proceso.HasExited) { $proceso.Kill() } } catch [InvalidOperationException] {}
        $proceso.Dispose()
        $mensaje.Text = 'No fue posible enviar las claves por SSH al NAS.'
        $boton.Enabled = $true
    } finally {
        $shodan.Clear()
        $ubicacion.Clear()
    }
})

$formulario.Add_FormClosing({
    if ($operacion.Proceso) { $_.Cancel = $true }
})
$formulario.Add_Shown({ [void]$campos['Shodan'].Focus() })
try {
    [void]$formulario.ShowDialog()
} finally {
    $temporizador.Dispose()
    $formulario.Dispose()
}
