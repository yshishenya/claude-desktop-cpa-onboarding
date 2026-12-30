# Assertions for the windows-e2e workflow (ASCII only: no BOM, Windows PowerShell 5.1).
# Run after install.ps1 has installed Claude and configured it against the
# fake CPA from tests/mock-cpa-server.py.
param(
    [Parameter(Mandatory)][string]$MockLog,
    [ValidateSet('first', 'second')][string]$Stage = 'first'
)
$ErrorActionPreference = 'Stop'

$expectedModels = 'claude-sonnet-5-6,claude-opus-5-6,claude-haiku-5-5,sonnet-sol-6-2-claude-code,haiku-luna-6-claude-code,sonnet-neon-4-claude-code'

$base = Join-Path $env:LOCALAPPDATA 'Claude-3p'
$packaged = Join-Path $env:LOCALAPPDATA 'Packages\Claude_pzs8sxrjxfjjc\LocalCache\Local\Claude-3p'
$support = $base
if (-not (Test-Path (Join-Path $base 'configLibrary\_meta.json'))) { $support = $packaged }
Write-Host "stage: $Stage; support dir: $support"

# The package is installed for this user.
$pkg = Get-AppxPackage -Name Claude | Where-Object PackageFamilyName -eq 'Claude_pzs8sxrjxfjjc'
if (-not $pkg) { throw 'Claude MSIX is not installed' }
Write-Host "package: Claude $($pkg.Version) at $($pkg.InstallLocation)"

# The 3P profile points at the fake CPA and lists exactly the reachable models.
$meta = Get-Content -Raw (Join-Path $support 'configLibrary\_meta.json') | ConvertFrom-Json
$prof = Get-Content -Raw (Join-Path $support ('configLibrary\' + $meta.appliedId + '.json')) | ConvertFrom-Json
$desktop = Get-Content -Raw (Join-Path $support 'claude_desktop_config.json') | ConvertFrom-Json
$names = (@($prof.inferenceModels) | ForEach-Object { $_.name }) -join ','
Write-Host "models: $names"
if ($names -ne $expectedModels) { throw "unexpected models: $names" }
if ($prof.inferenceProvider -ne 'gateway') { throw 'provider is not gateway' }
if ($prof.inferenceGatewayBaseUrl -ne 'http://127.0.0.1:8787') { throw 'wrong gateway url' }
if ($desktop.deploymentMode -ne '3p') { throw 'deploymentMode is not 3p' }
# The fake CPA does not know claude-fable-5-2, so Fable must not be listed.
if ($prof.desktopHome -ne 'standard') { throw 'desktopHome is not standard' }
if ($prof.PSObject.Properties['chatTabEnabled']) { throw 'the deprecated chatTabEnabled is in the profile' }
if ($prof.defaultModelEffort -ne 'high') { throw 'defaultModelEffort is not high' }

# Claude Code settings written for the terminal.
$ccPath = Join-Path $env:USERPROFILE '.claude\settings.json'
if (-not (Test-Path $ccPath)) { throw 'no Claude Code settings.json' }
$cc = Get-Content -Raw $ccPath | ConvertFrom-Json
if ($cc.env.ANTHROPIC_BASE_URL -ne 'http://127.0.0.1:8787') { throw 'Claude Code points at the wrong base URL' }
if (-not $cc.env.ANTHROPIC_AUTH_TOKEN) { throw 'Claude Code has no token' }
if ($cc.env.ANTHROPIC_DEFAULT_SONNET_MODEL -ne 'claude-sonnet-5-6') { throw 'Claude Code default sonnet model is wrong' }

$picker = @($cc.modelPicker.options | ForEach-Object { $_.model })
$expectedPicker = 'sonnet-sol-6-2-claude-code,haiku-luna-6-claude-code,sonnet-neon-4-claude-code'
if (($picker -join ',') -ne $expectedPicker) { throw ('Claude Code model picker should list ' + $expectedPicker + ', got: ' + ($picker -join ',')) }

$cliBin = Join-Path $env:USERPROFILE '.local\bin\claude.exe'
if (-not (Test-Path -LiteralPath $cliBin -PathType Leaf)) { throw "Claude Code CLI is missing at $cliBin" }
Write-Host "claude code cli: $cliBin"

# What reached the fake CPA. The installer identifies itself with its own
# User-Agent; every request it sends must carry the right key. Requests from
# the app itself are reported, not judged: they show how Claude authenticates.
$entries = @(Get-Content $MockLog | ForEach-Object { $_ | ConvertFrom-Json })
$entries | Group-Object method, path, model, key_ok, auth, key_len, ua | ForEach-Object { Write-Host ('  {0}  x{1}' -f $_.Name, $_.Count) }
$fromInstaller = @($entries | Where-Object { $_.ua -like 'claude-desktop-cpa*' })
if (@($fromInstaller | Where-Object { -not $_.key_ok }).Count -gt 0) { throw 'the installer sent a request with a wrong key' }
$fromApp = @($entries | Where-Object { $_.ua -notlike 'claude-desktop-cpa*' })
Write-Host "requests from the installer: $($fromInstaller.Count); from other clients (the app): $($fromApp.Count)"
$probed = @($fromInstaller | Where-Object { $_.method -eq 'POST' } | ForEach-Object { $_.model })
foreach ($alias in 'opus-astra-6-3-claude-code', 'opus-astra-6-2-claude-code', 'sonnet-sol-6-2-claude-code', 'sonnet-terra-6-1-claude-code', 'haiku-luna-6-claude-code', 'claude-haiku-5-5', 'claude-fable-5-2', 'haiku-helium-4-claude-code', 'sonnet-neon-4-claude-code', 'sonnet-carbon-4-claude-code') {
    if ($probed -notcontains $alias) { throw "the installer never probed $alias" }
}

# Claude is running and reported the gateway in its own log.
$procs = @(Get-Process -Name claude -ErrorAction SilentlyContinue | Where-Object {
        $path = $null
        try { $path = $_.Path } catch { $path = $null }
        $path -and $path -like '*\WindowsApps\Claude_*'
    })
if ($procs.Count -eq 0) { throw 'Claude is not running' }
Write-Host "claude processes: $($procs.Count)"
$log = Join-Path $support 'Logs\main.log'
if (-not (Test-Path $log)) { throw "no Claude log at $log" }
if (-not (Select-String -Path $log -SimpleMatch "provider: 'gateway'" -Quiet)) {
    Get-Content $log -Tail 40 | ForEach-Object { Write-Host "  log: $_" }
    throw "Claude's log has no provider: 'gateway' line"
}
Write-Host 'OK: configuration, probes and the running app match what is expected.'
