# Balão de aprovação pendente do Claude Code.
# Fica na tela enquanto houver pedido esperando resposta.
#   pedir    : hook PermissionRequest (registra o pedido e abre o balão)
#   resolver : hook PostToolUse / PostToolUseFailure / PermissionDenied
#   limpar   : hook Stop / UserPromptSubmit / SessionEnd
#   janela   : o balão em si (um só para todos os pedidos)
param(
    [ValidateSet('pedir', 'resolver', 'limpar', 'janela')][string]$Modo = 'janela',
    [string]$Previa
)

$ErrorActionPreference = 'Stop'
$pasta = Join-Path $env:TEMP 'claude-balao'
New-Item -ItemType Directory -Force $pasta | Out-Null

# ---------- Modos chamados pelos hooks (rápidos, sem interface) ----------
if ($Modo -ne 'janela') {
    $leitor = New-Object IO.StreamReader([Console]::OpenStandardInput(), [Text.Encoding]::UTF8)
    $d = $leitor.ReadToEnd() | ConvertFrom-Json
    $sessao = "$($d.session_id)" -replace '[^\w\-]', ''

    if ($Modo -eq 'limpar') {
        Remove-Item (Join-Path $pasta "$sessao`_*.json") -ErrorAction SilentlyContinue
        exit 0
    }

    # Perguntas e planos mudam o tool_input ao serem respondidos: identifica só pelo nome.
    $base = "$($d.tool_name)|$($d.agent_id)"
    if ($d.tool_name -notin 'AskUserQuestion', 'ExitPlanMode') {
        $base += '|' + ($d.tool_input | ConvertTo-Json -Compress -Depth 20)
    }
    $md5 = [Security.Cryptography.MD5]::Create()
    $chave = [BitConverter]::ToString($md5.ComputeHash([Text.Encoding]::UTF8.GetBytes($base))) -replace '-', ''
    $arquivo = Join-Path $pasta "$sessao`_$chave.json"

    if ($Modo -eq 'resolver') {
        Remove-Item $arquivo -ErrorAction SilentlyContinue
        exit 0
    }

    $detalhe = @($d.tool_input.command, $d.tool_input.file_path, $d.tool_input.url,
        $d.tool_input.questions.question, $d.tool_input.description) | Where-Object { $_ } | Select-Object -First 1
    $projeto = 'Claude Code'
    if ($d.cwd) { $projeto = Split-Path $d.cwd -Leaf }
    if ($projeto -like 'scratch-*') { $projeto = 'Sem pasta' }
    $inicio = 0
    if ($d.transcript_path -and (Test-Path $d.transcript_path)) { $inicio = (Get-Item $d.transcript_path).Length }

    @{ sessao = $sessao; ferramenta = $d.tool_name; detalhe = "$detalhe"; projeto = $projeto
       transcricao = $d.transcript_path; posicao = $inicio; quando = (Get-Date).ToString('o')
    } | ConvertTo-Json | Set-Content $arquivo -Encoding UTF8

    Start-Process powershell.exe -WindowStyle Hidden -ArgumentList "-NoProfile -STA -WindowStyle Hidden -File `"$PSCommandPath`" -Modo janela"
    exit 0
}

# ---------- Janela ----------
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
Add-Type -Namespace Balao -Name Win -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
[DllImport("user32.dll")] public static extern bool ShowWindowAsync(IntPtr h, int c);
[DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
'@

$xamlTexto = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        ShowInTaskbar="False" ShowActivated="False" Topmost="True"
        Width="92" Height="92">
  <Grid x:Name="Raiz" Width="92" Height="92" Background="Transparent">
    <Grid x:Name="Bola" Width="60" Height="60" Cursor="Hand" RenderTransformOrigin="0.5,0.5">
      <Grid.RenderTransform><ScaleTransform x:Name="Zoom"/></Grid.RenderTransform>
      <Ellipse x:Name="Onda" Stroke="#D97757" StrokeThickness="2" RenderTransformOrigin="0.5,0.5" IsHitTestVisible="False">
        <Ellipse.RenderTransform><ScaleTransform x:Name="Pulso"/></Ellipse.RenderTransform>
      </Ellipse>
      <Ellipse Fill="#D97757">
        <Ellipse.Effect><DropShadowEffect BlurRadius="14" ShadowDepth="4" Direction="270" Opacity="0.5"/></Ellipse.Effect>
      </Ellipse>
      <Ellipse><Ellipse.Fill><ImageBrush x:Name="Icone" Viewbox="0.02,0.02,0.96,0.96"/></Ellipse.Fill></Ellipse>
    </Grid>
    <Border x:Name="Selo" MinWidth="24" Height="24" CornerRadius="12" Background="#E5484D" BorderBrush="White"
            BorderThickness="2" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,9,9,0" IsHitTestVisible="False">
      <TextBlock x:Name="Numero" Foreground="White" FontFamily="Segoe UI" FontSize="12" FontWeight="Bold"
                 HorizontalAlignment="Center" VerticalAlignment="Center" Margin="4,0,4,1"/>
    </Border>
  </Grid>
</Window>
"@

function Get-Pedidos {
    Get-ChildItem $pasta -Filter *.json | Sort-Object LastWriteTime | ForEach-Object {
        try {
            $p = Get-Content $_.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
            $p | Add-Member -NotePropertyName arquivo -NotePropertyValue $_.FullName -PassThru
        } catch {}
    }
}

# Recusa ou interrupção não dispara hook: procura o aviso no que foi escrito depois do pedido.
function Test-Recusado($p) {
    if (-not $p.transcricao -or -not (Test-Path $p.transcricao)) { return $false }
    $fs = [IO.File]::Open($p.transcricao, 'Open', 'Read', 'ReadWrite')
    try {
        if ($fs.Length -le $p.posicao) { return $false }
        [void]$fs.Seek($p.posicao, 'Begin')
        $novo = (New-Object IO.StreamReader($fs)).ReadToEnd()
        return $novo -match "The user doesn't want to (proceed|take this action)|\[Request interrupted by user"
    } finally { $fs.Dispose() }
}

# Link do app para a sessão do pedido; sem ela, abre a que estiver esperando.
function Get-Link($sessaoCli) {
    $raizes = "$env:LOCALAPPDATA\Claude-Data\*\claude-code-sessions", "$env:APPDATA\Claude*\claude-code-sessions"
    $achado = Get-ChildItem $raizes -Recurse -Filter local_*.json -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending |
        Select-String -SimpleMatch "`"$sessaoCli`"" -List | Select-Object -First 1
    if ($achado) {
        return "claude://code/continue?session=$([IO.Path]::GetFileNameWithoutExtension($achado.Path))"
    }
    return 'claude://code/needs-input'
}

function Update-Balao($janela, $pedidos) {
    $total = @($pedidos).Count
    $janela.FindName('Numero').Text = "$total"
    $p = @($pedidos)[0]
    $rotulo = "Permissão para usar $($p.ferramenta)"
    if ($p.ferramenta -eq 'AskUserQuestion') { $rotulo = 'O Claude tem uma pergunta' }
    if ($p.ferramenta -eq 'ExitPlanMode') { $rotulo = 'Plano aguardando aprovação' }
    $janela.FindName('Bola').ToolTip = "$rotulo`n$($p.projeto)`nClique para abrir • botão direito para ocultar"
}

function New-Balao {
    $j = [Windows.Markup.XamlReader]::Parse($xamlTexto)
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit()
    $img.CacheOption = 'OnLoad'
    $img.UriSource = New-Object Uri((Join-Path $PSScriptRoot 'claude-icone.png'))
    $img.EndInit()
    $j.FindName('Icone').ImageSource = $img
    $j
}

if ($Previa) {
    $janela = New-Balao
    Update-Balao $janela @([pscustomobject]@{ ferramenta = 'Bash'; projeto = 'meu-projeto' })
    $conteudo = $janela.Content
    $janela.Content = $null
    $conteudo.Measure((New-Object Windows.Size(92, 92)))
    $conteudo.Arrange((New-Object Windows.Rect(0, 0, 92, 92)))
    $conteudo.UpdateLayout()
    $img = New-Object Windows.Media.Imaging.RenderTargetBitmap(276, 276, 288, 288, [Windows.Media.PixelFormats]::Pbgra32)
    $img.Render($conteudo)
    $png = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $png.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($img))
    $arq = [IO.File]::Create($Previa)
    $png.Save($arq)
    $arq.Close()
    exit 0
}

# Uma só bolinha para todos os pedidos; o número mostra quantos são.
$trava = New-Object Threading.Mutex($false, 'Local\ClaudeBalaoAprovacao')

while (@(Get-Pedidos).Count -gt 0) {
    try { if (-not $trava.WaitOne(0)) { exit 0 } } catch [Threading.AbandonedMutexException] {}

    $janela = New-Balao
    $script:anterior = @(Get-Pedidos).Count
    Update-Balao $janela @(Get-Pedidos)
    $area = [Windows.SystemParameters]::WorkArea
    $janela.Left = $area.Right - 92 - 8
    $janela.Top = $area.Bottom - 92 - 8

    $janela.Add_Loaded({
        $zoom = $janela.FindName('Zoom')
        $pop = New-Object Windows.Media.Animation.DoubleAnimation(0.3, 1, [TimeSpan]::FromMilliseconds(450))
        $mola = New-Object Windows.Media.Animation.BackEase
        $mola.Amplitude = 0.6
        $pop.EasingFunction = $mola
        $zoom.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, $pop)
        $zoom.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, $pop)

        $ciclo = [TimeSpan]::FromSeconds(1.8)
        $cresce = New-Object Windows.Media.Animation.DoubleAnimation(1, 1.35, $ciclo)
        $some = New-Object Windows.Media.Animation.DoubleAnimation(0.8, 0, $ciclo)
        $cresce.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
        $some.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
        $pulso = $janela.FindName('Pulso')
        $pulso.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, $cresce)
        $pulso.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, $cresce)
        $janela.FindName('Onda').BeginAnimation([Windows.UIElement]::OpacityProperty, $some)
        [System.Media.SystemSounds]::Asterisk.Play()
    })

    $janela.FindName('Bola').Add_MouseLeftButtonUp({
        $p = @(Get-Pedidos)[0]
        if (-not $p) { return }
        $app = Get-Process claude -ErrorAction SilentlyContinue |
            Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
        if ($app) {
            if ([Balao.Win]::IsIconic($app.MainWindowHandle)) { [void][Balao.Win]::ShowWindowAsync($app.MainWindowHandle, 9) }
            [void][Balao.Win]::SetForegroundWindow($app.MainWindowHandle)
        }
        Start-Process (Get-Link $p.sessao)
    })
    $janela.FindName('Bola').Add_MouseRightButtonUp({
        Remove-Item (Join-Path $pasta '*.json') -ErrorAction SilentlyContinue
        $janela.Close()
    })

    $relogio = New-Object Windows.Threading.DispatcherTimer
    $relogio.Interval = [TimeSpan]::FromMilliseconds(500)
    $relogio.Add_Tick({
        try {
            $pedidos = @(Get-Pedidos | Where-Object {
                if (Test-Recusado $_) { Remove-Item $_.arquivo -ErrorAction SilentlyContinue; $false } else { $true }
            })
            if ($pedidos.Count -eq 0) { $janela.Close(); return }
            if ($pedidos.Count -gt $script:anterior) { [System.Media.SystemSounds]::Asterisk.Play() }
            $script:anterior = $pedidos.Count
            Update-Balao $janela $pedidos
        } catch {}
    })
    $relogio.Start()
    [void]$janela.ShowDialog()
    $relogio.Stop()
    $trava.ReleaseMutex()
}
