# Instala a bolinha de aprovacao pendente para o usuario atual (Windows).
$ErrorActionPreference = 'Stop'
$claude = Join-Path $env:USERPROFILE '.claude'
$hooks = Join-Path $claude 'hooks'
New-Item -ItemType Directory -Force $hooks | Out-Null

# O icone vem do app do Claude ja instalado; nao e distribuido neste repositorio.
$app = Get-AppxPackage -Name Claude | Select-Object -First 1
if (-not $app) { throw 'Instale o app do Claude para Windows antes.' }
Copy-Item (Join-Path $app.InstallLocation 'assets\Square44x44Logo.targetsize-256_altform-unplated.png') (Join-Path $hooks 'claude-icone.png') -Force

$script = Join-Path $hooks 'notificacao.ps1'
Copy-Item (Join-Path $PSScriptRoot 'notificacao.ps1') $script -Force
Unblock-File $script

$cfg = Join-Path $claude 'settings.json'
$config = New-Object psobject
if (Test-Path $cfg) {
    Copy-Item $cfg "$cfg.bak" -Force
    $config = Get-Content $cfg -Raw -Encoding UTF8 | ConvertFrom-Json
}
if (-not $config.hooks) { $config | Add-Member -NotePropertyName hooks -NotePropertyValue (New-Object psobject) -Force }

$eventos = [ordered]@{
    PermissionRequest = 'pedir'; PostToolUse = 'resolver'; PostToolUseFailure = 'resolver'
    PermissionDenied = 'resolver'; Stop = 'limpar'; UserPromptSubmit = 'limpar'; SessionEnd = 'limpar'
}
foreach ($evento in $eventos.Keys) {
    $modo = $eventos[$evento]
    $gancho = @{
        type = 'command'; timeout = 30
        command = "powershell.exe -NoProfile -WindowStyle Hidden -File `"$($script -replace '\\', '/')`" -Modo $modo"
    }
    if ($modo -eq 'resolver' -or $evento -in 'Stop', 'UserPromptSubmit') { $gancho.async = $true }
    # Mantem os hooks que ja existem e troca so uma instalacao anterior desta bolinha.
    $outros = @($config.hooks.$evento | Where-Object { $_ -and ($_.hooks.command -notmatch 'notificacao\.ps1') })
    $lista = @($outros) + @{ hooks = @($gancho) }
    $config.hooks | Add-Member -NotePropertyName $evento -NotePropertyValue $lista -Force
}

[IO.File]::WriteAllText($cfg, ($config | ConvertTo-Json -Depth 20), (New-Object Text.UTF8Encoding($false)))
Write-Host 'Pronto. Abra uma sessao nova do Claude Code.'
