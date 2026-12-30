# Offline tests for install.ps1. Runs in Windows PowerShell 5.1 and PowerShell 7.
# Every helper reads USERPROFILE / LOCALAPPDATA at call time, so both point at
# a temporary folder for the whole run: real user settings are never read.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingInvokeExpression', '', Justification = 'Users start the installer with `irm | iex`; the test reproduces exactly that.')]
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$installer = Join-Path $repo 'install.ps1'

$fake = Join-Path ([System.IO.Path]::GetTempPath()) ('cpa-test-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $fake
$realProfile = $env:USERPROFILE
$realLocal = $env:LOCALAPPDATA
$env:USERPROFILE = Join-Path $fake 'home'
$env:LOCALAPPDATA = Join-Path $fake 'local'
$null = New-Item -ItemType Directory -Force -Path (Join-Path $env:USERPROFILE '.claude'), (Join-Path $env:USERPROFILE '.codex'), (Join-Path $env:LOCALAPPDATA 'Claude-3p\configLibrary')
$env:CPA_API_KEY = $null
$env:CPA_INSTALL_SOURCE_ONLY = '1'

$failures = 0
function Assert-Equal {
    param([string]$Name, $Actual, $Expected)
    # Values are never printed: a mistake here must not leak a real key.
    if ([string]$Actual -ne [string]$Expected) {
        Write-Host ("FAIL: {0}: unexpected value (length {1}, expected length {2})" -f $Name, ([string]$Actual).Length, ([string]$Expected).Length) -ForegroundColor Red
        $script:failures++
    } else { Write-Host ("ok   {0}" -f $Name) }
}
function Assert-True {
    param([string]$Name, [bool]$Condition)
    if (-not $Condition) { Write-Host ("FAIL: {0}" -f $Name) -ForegroundColor Red; $script:failures++ }
    else { Write-Host ("ok   {0}" -f $Name) }
}
function Write-TestFile {
    param([string]$Path, [string]$Text)
    [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding $false))
}

try {
    # Read as UTF-8 explicitly: Windows PowerShell 5.1 would otherwise use the
    # ANSI code page for a file without a BOM.
    $text = [System.IO.File]::ReadAllText($installer, [System.Text.Encoding]::UTF8)
    . ([scriptblock]::Create($text))

    # --- parsing, encoding and help --------------------------------------------
    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$tokens, [ref]$errors)
    Assert-True 'install.ps1 parses without errors' ($errors.Count -eq 0)
    $paramNames = @($ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
    foreach ($switchName in @('WithChat', 'CodeOnly', 'WithExtensions', 'NoExtensions', 'KeepTelemetry', 'NoClaudeCode')) {
        Assert-True ("parameter -$switchName exists") ($paramNames -contains $switchName)
    }
    # The deprecated -WithChat is still accepted (it does nothing), so old commands keep working.
    $accepted = $true
    try { & ([scriptblock]::Create($text)) -WithChat -CodeOnly -WithExtensions -KeepTelemetry -NoClaudeCode } catch { $accepted = $false }
    Assert-True 'old and new switches are accepted' $accepted
    $raw = [System.IO.File]::ReadAllBytes($installer)
    Assert-True 'install.ps1 has no BOM (a BOM breaks `irm | iex`)' (-not ($raw[0] -eq 0xEF -and $raw[1] -eq 0xBB -and $raw[2] -eq 0xBF))

    $helpText = (& { Show-CpaUsage } 6>&1 | Out-String)
    foreach ($needle in @('-Check', '-DryRun', '-ConfigureOnly', '-AskKey', '-Yes', '-BaseUrl', '-AddModel', '-RemoveModel', '-ListModels', '-ClaudeOnly', '-CodeOnly', '-WithExtensions', '-NoExtensions', '-KeepTelemetry', '-NoClaudeCode', 'desktopHome', 'claude-fable-5-2', 'CPA_API_KEY', 'DownloadData', 'scriptblock')) {
        Assert-True ("help mentions $needle") ($helpText.Contains($needle))
    }

    # `irm | iex` hands the whole text to Invoke-Expression.
    $null = Invoke-Expression $text
    Assert-True 'script text loads through Invoke-Expression' ($null -ne (Get-Command Get-CpaPublisherId -ErrorAction SilentlyContinue))

    # --- static invariants ----------------------------------------------------
    Assert-Equal 'pinned package family' $script:CpaConst.PackageFamily 'Claude_pzs8sxrjxfjjc'
    Assert-True 'no hardcoded API key' (-not ($text -match 'sk-(clb|ant)-[A-Za-z0-9_-]{20,}'))

    # --- helpers ----------------------------------------------------------------
    Assert-Equal 'publisher id algorithm (Microsoft reference)' (Get-CpaPublisherId 'CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US') '8wekyb3d8bbwe'
    Assert-Equal 'url host' (Get-CpaUrlHost 'https://User@CPA.2brain.pro:443/v1/') 'cpa.2brain.pro'
    Assert-Equal 'url host of garbage' (Get-CpaUrlHost 'not a url') ''
    Assert-True 'version compare' ((ConvertTo-CpaVersion '6.28899.7') -gt (ConvertTo-CpaVersion '6.28899.6.0'))
    Assert-True 'same version is not newer' (-not ((ConvertTo-CpaVersion '6.28899.6') -gt (ConvertTo-CpaVersion '6.28899.6.0')))

    $manifest = @"
PackageIdentifier: Anthropic.Claude
PackageVersion: 6.28899.6
Installers:
- Platform:
  - Windows.Desktop
  MinimumOSVersion: 10.0.19041.0
  Architecture: x64
  InstallerType: msix
  InstallerUrl: https://downloads.claude.ai/releases/win32/x64/6.28899.6/Claude-abc.msix
  InstallerSha256: AAAA
  PackageFamilyName: Claude_pzs8sxrjxfjjc
- Platform:
  - Windows.Desktop
  Architecture: arm64
  InstallerType: msix
  InstallerUrl: https://downloads.claude.ai/releases/win32/arm64/6.28899.6/Claude-abc.msix
  InstallerSha256: BBBB
- Architecture: x64
  InstallerType: exe
  Scope: user
  InstallerUrl: https://downloads.claude.ai/releases/win32/x64/6.28899.6/Claude-abc.exe
  InstallerSha256: CCCC
  InstallerSwitches:
    Silent: --silent
ManifestType: installer
"@
    $entries = @(ConvertFrom-CpaWingetInstaller $manifest)
    Assert-Equal 'winget manifest: installer count' $entries.Count 3
    $x64 = $entries | Where-Object { $_['Architecture'] -eq 'x64' -and $_['InstallerType'] -eq 'msix' } | Select-Object -First 1
    Assert-Equal 'winget manifest: x64 msix sha' $x64['InstallerSha256'] 'AAAA'
    $arm = $entries | Where-Object { $_['Architecture'] -eq 'arm64' -and $_['InstallerType'] -eq 'msix' } | Select-Object -First 1
    Assert-Equal 'winget manifest: arm64 msix url' $arm['InstallerUrl'] 'https://downloads.claude.ai/releases/win32/arm64/6.28899.6/Claude-abc.msix'

    # --- key discovery: only keys tied to the CPA host are used ---------------
    $cpaHost = 'cpa.2brain.pro'
    $claudeSettings = Join-Path $env:USERPROFILE '.claude\settings.json'
    Write-TestFile $claudeSettings '{"env": {"ANTHROPIC_API_KEY": "direct-anthropic-key"}}'
    Assert-Equal 'claude settings without CPA base' (Get-CpaKeyFromClaudeSetting $cpaHost) ''
    Write-TestFile $claudeSettings '{"env": {"ANTHROPIC_BASE_URL": "https://api.anthropic.com", "ANTHROPIC_AUTH_TOKEN": "other-key"}}'
    Assert-Equal 'claude settings with other base' (Get-CpaKeyFromClaudeSetting $cpaHost) ''
    Write-TestFile $claudeSettings '{"env": {"ANTHROPIC_BASE_URL": "https://cpa.2brain.pro", "ANTHROPIC_AUTH_TOKEN": "cpa-key-from-claude"}}'
    Assert-Equal 'claude settings with CPA base' (Get-CpaKeyFromClaudeSetting $cpaHost) 'cpa-key-from-claude'

    $codex = Join-Path $env:USERPROFILE '.codex\config.toml'
    Write-TestFile $codex "api_key = `"top-level-openai-key`"`n`n[model_providers.openai]`nbase_url = `"https://api.openai.com/v1`"`napi_key = `"openai-key`"`n"
    Assert-Equal 'codex without CPA provider' (Get-CpaKeyFromCodex $cpaHost) ''
    Write-TestFile $codex "[model_providers.openai]`nbase_url = `"https://api.openai.com/v1`"`napi_key = `"openai-key`"`n`n[model_providers.cpa]`nname = `"CPA`"`nbase_url = `"https://cpa.2brain.pro/v1`"`n`n[model_providers.cpa.http_headers]`n`"X-Api-Key`" = `"cpa-key-from-codex`"`n"
    Assert-Equal 'codex with CPA provider (header table)' (Get-CpaKeyFromCodex $cpaHost) 'cpa-key-from-codex'
    Write-TestFile $codex "[model_providers.cpa]`nbase_url = `"https://cpa.2brain.pro/v1`"`nexperimental_bearer_token = `"cpa-bearer`"`n"
    Assert-Equal 'codex with CPA provider (bearer)' (Get-CpaKeyFromCodex $cpaHost) 'cpa-bearer'

    Assert-Equal 'support dir defaults to %LOCALAPPDATA%\Claude-3p' (Get-CpaSupportDir) (Join-Path $env:LOCALAPPDATA 'Claude-3p')
    $lib = Join-Path $env:LOCALAPPDATA 'Claude-3p\configLibrary'
    Write-TestFile (Join-Path $lib '_meta.json') '{"appliedId": "p1", "entries": [{"id": "p1", "name": "Other"}]}'
    Write-TestFile (Join-Path $lib 'p1.json') '{"inferenceGatewayBaseUrl": "https://gw.example.com", "inferenceGatewayApiKey": "gw-key"}'
    Assert-Equal 'profile with other gateway' (Get-CpaKeyFromProfile $cpaHost) ''
    Write-TestFile (Join-Path $lib 'p1.json') '{"inferenceGatewayBaseUrl": "https://cpa.2brain.pro", "inferenceGatewayApiKey": "cpa-key-from-profile"}'
    Assert-Equal 'profile with CPA gateway' (Get-CpaKeyFromProfile $cpaHost) 'cpa-key-from-profile'

    # --- key resolution without network (validation and prompts are stubbed) --
    function Test-CpaKey { param([string]$ApiKey) return ($ApiKey -eq 'new-key') }
    function Test-CpaInteractive { return $script:fakeInteractive }
    function Read-CpaSecret { param([string]$Prompt) $null = $Prompt; return 'new-key' }

    $script:fakeInteractive = $false
    $script:Opt.AskKey = $true; $script:Opt.Yes = $true
    $message = ''
    try { $null = Resolve-CpaKey } catch { $message = $_.Exception.Message }
    Assert-True '-AskKey with -Yes refuses to run' ($message -match '-AskKey')

    $script:Opt.AskKey = $false; $script:Opt.Yes = $false; $script:Opt.Force = $false
    $message = ''
    try { $null = Resolve-CpaKey } catch { $message = $_.Exception.Message }
    Assert-True 'a rejected stored key points the user to -AskKey' ($message -match '-AskKey')

    $script:fakeInteractive = $true
    $script:CpaKey = ''; $script:CpaKeySource = ''
    $null = Resolve-CpaKey 6>$null
    Assert-Equal 'rejected stored key falls back to a prompt' ($script:CpaKey + '|' + $script:CpaKeySource) 'new-key|interactive'

    # --- configuration writing ---------------------------------------------------
    Remove-Item -LiteralPath (Join-Path $env:LOCALAPPDATA 'Claude-3p') -Recurse -Force
    $script:CpaKey = 'test-key-1'
    $script:Opt.BaseUrl = 'https://cpa.2brain.pro'
    $script:CpaFableOk = $false
    Write-CpaConfig 6>$null
    $support = Join-Path $env:LOCALAPPDATA 'Claude-3p'
    $meta = Get-Content -Raw -LiteralPath (Join-Path $support 'configLibrary\_meta.json') | ConvertFrom-Json
    $profilePath = Join-Path $support ('configLibrary\' + $meta.appliedId + '.json')
    $profileText = Get-Content -Raw -LiteralPath $profilePath
    $profileData = $profileText | ConvertFrom-Json
    $desktop = Get-Content -Raw -LiteralPath (Join-Path $support 'claude_desktop_config.json') | ConvertFrom-Json
    Assert-Equal 'meta entries is a list with one CPA entry' (@($meta.entries).Count) 1
    Assert-True 'meta entries is serialized as a JSON array' ((Get-Content -Raw -LiteralPath (Join-Path $support 'configLibrary\_meta.json')) -match '"entries":\s*\[')
    Assert-Equal 'meta entry name' (@($meta.entries)[0].name) 'CPA'
    Assert-Equal 'profile provider' $profileData.inferenceProvider 'gateway'
    Assert-Equal 'profile base url' $profileData.inferenceGatewayBaseUrl 'https://cpa.2brain.pro'
    Assert-Equal 'profile key' $profileData.inferenceGatewayApiKey 'test-key-1'
    Assert-Equal 'profile auth scheme' $profileData.inferenceGatewayAuthScheme 'x-api-key'
    Assert-Equal 'profile models' ((@($profileData.inferenceModels) | ForEach-Object { $_.name }) -join ',') 'claude-sonnet-5-6,claude-opus-5-6,claude-haiku-5-5'
    Assert-True 'egress hosts is a JSON array' ($profileText -match '"coworkEgressAllowedHosts":\s*\[\s*"\*"\s*\]')
    Assert-Equal 'desktopHome is standard by default' $profileData.desktopHome 'standard'
    Assert-True 'the deprecated chatTabEnabled is not written' (-not $profileData.PSObject.Properties['chatTabEnabled'])
    Assert-Equal 'deploymentMode' $desktop.deploymentMode '3p'
    Assert-Equal 'sidebar mode seeded' $desktop.preferences.sidebarMode 'code'
    $firstBytes = [System.IO.File]::ReadAllBytes($profilePath)
    Assert-True 'profile is written without a BOM' (-not ($firstBytes[0] -eq 0xEF -and $firstBytes[1] -eq 0xBB))

    # Running again reuses the same profile and keeps existing preferences.
    $desktop.preferences.sidebarMode = 'epitaxy'
    Write-TestFile (Join-Path $support 'claude_desktop_config.json') (ConvertTo-Json -InputObject $desktop -Depth 10)
    $script:CpaKey = 'test-key-2'
    Write-CpaConfig 6>$null
    $meta2 = Get-Content -Raw -LiteralPath (Join-Path $support 'configLibrary\_meta.json') | ConvertFrom-Json
    $profile2 = Get-Content -Raw -LiteralPath $profilePath | ConvertFrom-Json
    $desktop2 = Get-Content -Raw -LiteralPath (Join-Path $support 'claude_desktop_config.json') | ConvertFrom-Json
    Assert-Equal 'second run reuses the profile id' $meta2.appliedId $meta.appliedId
    Assert-Equal 'second run keeps one entry' (@($meta2.entries).Count) 1
    Assert-Equal 'second run updates the key' $profile2.inferenceGatewayApiKey 'test-key-2'
    Assert-Equal 'second run keeps the sidebar choice' $desktop2.preferences.sidebarMode 'epitaxy'
    Assert-True 'backups are created' ((Get-ChildItem -LiteralPath (Join-Path $support '.cpa-backups') -Directory).Count -ge 1)

    $state = Get-CpaConfigState
    Assert-Equal 'config state: provider' $state.provider 'gateway'
    Assert-Equal 'config state: base matches' $state.base_matches 'yes'
    Assert-Equal 'config state: key kind' $state.key_kind 'direct'
    Assert-Equal 'config state: deploymentMode' $state.deploymentMode '3p'
    Assert-Equal 'config state: desktop_home' $state.desktop_home 'standard'
    Assert-Equal 'config state: default_effort' $state.default_effort 'high'
    Assert-True 'config state: no deprecated key on a fresh profile' (-not $state.Contains('deprecated_key'))

    # --- Claude Desktop profile settings (mirrors tests/test-config.sh) ----------------
    function Get-TestProfile {
        $m = Get-Content -Raw -LiteralPath (Join-Path $support 'configLibrary\_meta.json') | ConvertFrom-Json
        return (Get-Content -Raw -LiteralPath (Join-Path $support ('configLibrary\' + $m.appliedId + '.json')) | ConvertFrom-Json)
    }
    function Test-FlagSet {
        param($Object, [string[]]$Names)
        foreach ($n in $Names) { if ($Object.$n -ne $true) { return $false } }
        return $true
    }
    $script:CpaKey = 'test-key-1'
    $script:CpaFableOk = $true
    Write-CpaConfig 6>$null
    $p = Get-TestProfile
    Assert-Equal 'default: desktopHome is standard' $p.desktopHome 'standard'
    Assert-True 'default: no chatTabEnabled or coworkTabEnabled' (-not ($p.PSObject.Properties['chatTabEnabled'] -or $p.PSObject.Properties['coworkTabEnabled'] -or $p.PSObject.Properties['chatAdvancedFileAnalysisEnabled']))
    Assert-Equal 'default: model order with Fable' ((@($p.inferenceModels) | ForEach-Object { $_.name }) -join ',') 'claude-sonnet-5-6,claude-opus-5-6,claude-haiku-5-5,claude-fable-5-2'
    $fableEntry = @($p.inferenceModels)[3]
    Assert-Equal 'default: Fable tier' $fableEntry.anthropicFamilyTier 'fable'
    Assert-Equal 'default: Fable label' $fableEntry.labelOverride 'Claude Fable 5.2'
    Assert-Equal 'default: Fable has no 1M context' ([string]$fableEntry.supports1m) 'False'
    Assert-Equal 'default: effort is high' $p.defaultModelEffort 'high'
    Assert-Equal 'default: always start with the default model' ([string]$p.alwaysStartWithDefaultModel) 'True'
    Assert-True 'default: artifacts and project coordinator are on' (Test-FlagSet $p @('artifactsEnabled', 'artifactsDesignEnabled', 'artifactsSlidesEnabled', 'artifactsDesignSystemsEnabled', 'projectCoordinatorEnabled'))
    Assert-True 'default: built-in browser and 1M context are on' (Test-FlagSet $p @('builtinBrowserEnabled', 'modelPrefer1mContext'))
    Assert-True 'default: telemetry is blocked' (Test-FlagSet $p @('disableEssentialTelemetry', 'disableNonessentialTelemetry', 'disableNonessentialServices'))
    Assert-True 'default: extensions and skill scanning are on, like the author profile' (Test-FlagSet $p @('isDesktopExtensionEnabled', 'skillScanningEnabled', 'modelDiscoveryEnabled', 'inferenceGatewayManagedClaudeCode'))
    Assert-Equal 'default: credential kind is static' $p.inferenceCredentialKind 'static'
    Assert-True 'default: auto-updates are never touched' (-not $p.PSObject.Properties['disableAutoUpdates'])
    Assert-Equal 'default: auth scheme' $p.inferenceGatewayAuthScheme 'x-api-key'

    # Keys an older app does not know are not written and are removed from an existing profile.
    & {
        function Get-CpaInstalledApp { return @{ Kind = 'legacy'; Version = [version]'18.0.0'; Path = 'x'; Package = $null } }
        Write-CpaConfig 6>$null
    }
    $q = Get-TestProfile
    Assert-True 'old app: newer keys are not written' (-not ($q.PSObject.Properties['artifactsDesignSystemsEnabled'] -or $q.PSObject.Properties['projectCoordinatorEnabled']))
    Assert-Equal 'old app: the other artifacts keys stay' ([string]$q.artifactsEnabled) 'True'
    & {
        function Get-CpaInstalledApp { return @{ Kind = 'msix'; Version = [version]'19.9903.1.0'; Path = 'x'; Package = $null } }
        Write-CpaConfig 6>$null
    }
    $q = Get-TestProfile
    Assert-True 'current app: newer keys are written' (Test-FlagSet $q @('artifactsDesignSystemsEnabled', 'projectCoordinatorEnabled'))
    $p = Get-TestProfile

    # Replacing the old .exe build: -Yes agrees, no window and no -Yes leaves it alone.
    $script:Opt.Yes = $true
    Assert-True 'replace old app: -Yes agrees' (Confirm-CpaLegacyReplace)
    $script:Opt.Yes = $false
    $noWindow = & {
        function Test-CpaInteractive { return $false }
        Confirm-CpaLegacyReplace
    }
    Assert-True 'replace old app: no window and no -Yes means no' (-not $noWindow)

    # Virtual Machine Platform: turned on only after a person agrees; -Yes and a missing window never do.
    $script:Opt.Yes = $true
    $yesAnswer = & {
        function Test-CpaInteractive { return $true }
        Confirm-CpaVmPlatformEnable
    }
    Assert-True 'vm platform: -Yes does not turn the component on by itself' (-not $yesAnswer)
    $script:Opt.Yes = $false
    $noWindowVm = & {
        function Test-CpaInteractive { return $false }
        Confirm-CpaVmPlatformEnable
    }
    Assert-True 'vm platform: no window means no' (-not $noWindowVm)

    $script:CpaRebootNeeded = $false
    $vmAgreed = (& {
        function Get-CpaVmPlatformState { return 'disabled' }
        function Confirm-CpaVmPlatformEnable { return $true }
        function Enable-CpaVmPlatform { return $true }
        Show-CpaVmPlatformHint
    } 3>&1 6>&1 | Out-String)
    Assert-True 'vm platform: after enabling the person is told to restart' ($script:CpaRebootNeeded -and $vmAgreed.Contains('WARN:'))
    Assert-True 'vm platform: no manual steps after a successful enable' (-not $vmAgreed.Contains('BIOS'))

    $script:CpaRebootNeeded = $false
    $vmFailed = (& {
        function Get-CpaVmPlatformState { return 'disabled' }
        function Confirm-CpaVmPlatformEnable { return $true }
        function Enable-CpaVmPlatform { return $false }
        Show-CpaVmPlatformHint
    } 3>&1 6>&1 | Out-String)
    Assert-True 'vm platform: a failed enable falls back to the manual steps' ((-not $script:CpaRebootNeeded) -and $vmFailed.Contains('BIOS'))

    # --- error 0x80073D28: the package is installed again in an elevated window ---------
    $script:elevCall = $null
    $elevOk = (& {
        function Start-Process {
            [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification = 'Stand-in so no real elevated window opens.')]
            param($FilePath, $ArgumentList, $Verb, [switch]$Wait, [switch]$PassThru, $ErrorAction)
            $null = $Wait, $PassThru, $ErrorAction
            $script:elevCall = @{ Verb = $Verb; File = $FilePath; Args = ($ArgumentList -join ' ') }
            return [pscustomobject]@{ ExitCode = 0 }
        }
        Install-CpaPackageElevated "C:\Temp\it's here\Claude.msix" 3>$null 6>$null
    })
    Assert-True 'elevated install: exit code 0 is success' ($elevOk -eq $true)
    Assert-Equal 'elevated install: asks Windows for administrator rights' $script:elevCall.Verb 'RunAs'
    Assert-True 'elevated install: runs Windows PowerShell 5.1, not the current host' ($script:elevCall.File -like '*\WindowsPowerShell\v1.0\powershell.exe')
    Assert-True 'elevated install: the path is quoted and the apostrophe doubled' ($script:elevCall.Args.Contains("'C:\Temp\it''s here\Claude.msix'"))
    $elevBad = (& {
        function Start-Process {
            [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification = 'Stand-in so no real elevated window opens.')]
            param($FilePath, $ArgumentList, $Verb, [switch]$Wait, [switch]$PassThru, $ErrorAction)
            $null = $FilePath, $ArgumentList, $Verb, $Wait, $PassThru, $ErrorAction
            return [pscustomobject]@{ ExitCode = 1 }
        }
        Install-CpaPackageElevated 'C:\x.msix' 3>$null 6>$null
    })
    Assert-True 'elevated install: a non-zero exit code is a failure' ($elevBad -eq $false)
    $elevDeclined = (& {
        function Start-Process {
            [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification = 'Stand-in so no real elevated window opens.')]
            param($FilePath, $ArgumentList, $Verb, [switch]$Wait, [switch]$PassThru, $ErrorAction)
            $null = $FilePath, $ArgumentList, $Verb, $Wait, $PassThru, $ErrorAction
            throw 'The operation was canceled by the user.'
        }
        Install-CpaPackageElevated 'C:\x.msix' 3>$null 6>$null
    })
    Assert-True 'elevated install: declining the Windows prompt is a failure, not a crash' ($elevDeclined -eq $false)

    $vmDeclined = (& {
        function Get-CpaVmPlatformState { return 'disabled' }
        function Confirm-CpaVmPlatformEnable { return $false }
        function Enable-CpaVmPlatform { throw 'must not run without consent' }
        Show-CpaVmPlatformHint
    } 3>&1 6>&1 | Out-String)
    Assert-True 'vm platform: nothing is enabled without consent' ($vmDeclined.Contains('BIOS'))

    $vmOn = (& {
        function Get-CpaVmPlatformState { return 'enabled' }
        function Confirm-CpaVmPlatformEnable { throw 'must not ask when the component is on' }
        Show-CpaVmPlatformHint
    } 3>&1 6>&1 | Out-String)
    Assert-True 'vm platform: silent when the component is already on' ($vmOn.Trim() -eq '')
    $script:CpaRebootNeeded = $false

    # An old profile with the deprecated key is migrated; a user's own extension choice stays.
    Set-CpaProp $p 'isDesktopExtensionEnabled' $true
    $p | Add-Member -NotePropertyName 'chatTabEnabled' -NotePropertyValue $false
    Write-CpaJsonFile $profilePath $p
    $script:Opt.WithExtensions = $false   # -NoExtensions: the user's own value is left alone
    $state = Get-CpaConfigState
    Assert-True 'old profile: the deprecated key is flagged' ($state.Contains('deprecated_key') -and ([string]$state['deprecated_key']).StartsWith('chatTabEnabled'))
    Write-CpaConfig 6>$null
    $p = Get-TestProfile
    Assert-True 'old profile: chatTabEnabled is removed' (-not $p.PSObject.Properties['chatTabEnabled'])
    Assert-Equal 'old profile: desktopHome is standard' $p.desktopHome 'standard'
    Assert-Equal 'old profile: the extension choice is kept' ([string]$p.isDesktopExtensionEnabled) 'True'

    # -CodeOnly, -WithExtensions, -KeepTelemetry and no Fable, on a fresh profile.
    $script:Opt.CodeOnly = $true; $script:Opt.WithExtensions = $true; $script:Opt.KeepTelemetry = $true
    $script:CpaFableOk = $false
    Remove-Item -LiteralPath $support -Recurse -Force
    Write-CpaConfig 6>$null
    $p = Get-TestProfile
    Assert-Equal '-CodeOnly: desktopHome is off' $p.desktopHome 'off'
    Assert-Equal '-WithExtensions: extensions are on' ([string]$p.isDesktopExtensionEnabled) 'True'
    Assert-True 'no Fable when the key cannot use it' (-not (@($p.inferenceModels) | Where-Object { $_.name -eq 'claude-fable-5-2' }))
    Assert-True '-KeepTelemetry: no telemetry keys' (-not ($p.PSObject.Properties['disableEssentialTelemetry'] -or $p.PSObject.Properties['disableNonessentialTelemetry'] -or $p.PSObject.Properties['disableNonessentialServices']))
    Assert-True '-CodeOnly: no artifacts keys' (-not ($p.PSObject.Properties['artifactsEnabled'] -or $p.PSObject.Properties['projectCoordinatorEnabled']))
    Assert-Equal '-CodeOnly: effort is still high' $p.defaultModelEffort 'high'

    # Back to the defaults for the tests below (the profile was recreated: find it again).
    $script:Opt.CodeOnly = $false; $script:Opt.WithExtensions = $true; $script:Opt.KeepTelemetry = $false
    $meta = Get-Content -Raw -LiteralPath (Join-Path $support 'configLibrary\_meta.json') | ConvertFrom-Json
    $profilePath = Join-Path $support ('configLibrary\' + $meta.appliedId + '.json')

    # --- key input ---------------------------------------------------------------------
    # This file is ASCII only: build the lookalike with a character code.
    $esc = [string][char]27
    Assert-Equal 'clean key strips paste markers, control characters and spaces' (ConvertTo-CpaCleanKey ($esc + '[200~  sk-abc-123 ' + [char]9 + $esc + '[201~' + [char]13)) 'sk-abc-123'
    Assert-Equal 'clean key trims a leading blank line' (ConvertTo-CpaCleanKey ([string][char]10 + '  sk-abc-123' + [char]10)) 'sk-abc-123'
    Assert-Equal 'clean key keeps the inside of a key' (ConvertTo-CpaCleanKey 'sk-ab c') 'sk-ab c'
    Assert-Equal 'clean key of nothing is empty' (ConvertTo-CpaCleanKey $null) ''

    $diag = (& { Write-CpaKeyDiagnostic 'sk-clb-abc' } 6>&1 | Out-String)
    Assert-True 'diagnostic reports length and fingerprint' ($diag -match ': 10, [^:]+: [0-9a-f]{8}\.')
    Assert-True 'diagnostic never prints the key' (-not $diag.Contains('sk-clb-abc'))
    Assert-True 'a plain key gets no extra hint' ((([regex]::Matches($diag, 'WARN')).Count -eq 1))
    $lookalike = 'sk-' + [char]0x0441 + 'lb-abc'
    $diag = (& { Write-CpaKeyDiagnostic $lookalike } 6>&1 | Out-String)
    Assert-True 'diagnostic flags a Cyrillic lookalike' (($diag -match '\u043d\u0435\u0432\u0438\u0434\u0438\u043c\u044b\u0435') -and -not ($diag -match '\u043f\u0440\u043e\u0431\u0435\u043b'))
    Assert-Equal 'a lookalike key counts its UTF-8 bytes' ([regex]::Match($diag, ': (\d+),').Groups[1].Value) '11'
    $diag = (& { Write-CpaKeyDiagnostic 'sk-clb abc' } 6>&1 | Out-String)
    Assert-True 'diagnostic mentions a space inside the key' (($diag -match '\u043f\u0440\u043e\u0431\u0435\u043b') -and -not ($diag -match '\u043d\u0435\u0432\u0438\u0434\u0438\u043c\u044b\u0435'))

    # --- models --------------------------------------------------------------------
    Assert-True 'main models are on by default' ([bool]$script:Opt.MainModels)
    $modelFile = Get-CpaModelFile
    Assert-Equal 'models file lives under %LOCALAPPDATA%' $modelFile (Join-Path $env:LOCALAPPDATA 'claude-desktop-cpa\models.json')

    # Parity with install.sh: the same main models and the same vendor filter.
    $sh = [System.IO.File]::ReadAllText((Join-Path $repo 'install.sh'), [System.Text.Encoding]::UTF8)
    $specBlock = ($sh -split 'MAIN_MODEL_SPECS=\(')[1].Split(')')[0]
    $shSpecs = @([regex]::Matches($specBlock, "'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
    $psSpecs = @($script:CpaConst.MainModels | ForEach-Object { '{0}={1}={2}' -f $_.name, $_.label, $_.behavesAs })
    Assert-True 'install.sh lists main models' ($shSpecs.Count -ge 1)
    Assert-Equal 'main models match install.sh' ($psSpecs -join '|') ($shSpecs -join '|')
    $regexBlock = ($sh -split 'NON_ANTHROPIC = re\.compile\(')[1].Split([string[]]@('re.I,'), [StringSplitOptions]::None)[0]
    $shPattern = -join @([regex]::Matches($regexBlock, 'r"([^"]*)"') | ForEach-Object { $_.Groups[1].Value })
    Assert-Equal 'vendor-name filter matches install.sh' $script:CpaConst.NonAnthropicRegex.ToString() $shPattern

    # Claude Desktop drops names with another vendor's keyword, so they are rejected.
    $message = ''
    try { Update-CpaModelFile -Mode add -Spec 'opencode-go/deepseek-v4-pro=DeepSeek V4 Pro' } catch { $message = $_.Exception.Message }
    Assert-True 'a non-Anthropic model ID is rejected' ($message -match 'deepseek')
    Assert-True 'a rejected model is not written' (-not (Test-Path -LiteralPath $modelFile))

    Update-CpaModelFile -Mode add -Spec 'claude-opus-4-8=Opus 4.8', 'acme-sonnet-cpa=Acme Sonnet', 'opencode-go/claude-sonnet-4-5-cpa=DeepSeek V4 Pro=claude-sonnet-5' 6>$null
    $saved = @(Read-CpaModelFile)
    Assert-Equal 'saved model count' $saved.Count 3
    Assert-Equal 'tier from the model ID' $saved[0]['anthropicFamilyTier'] 'opus'
    Assert-Equal 'label is kept' $saved[0]['labelOverride'] 'Opus 4.8'
    Assert-Equal 'tier from a family name inside the ID' $saved[1]['anthropicFamilyTier'] 'sonnet'
    Assert-Equal 'behavesAs is saved' $saved[2]['behavesAs'] 'claude-sonnet-5'
    Assert-Equal 'tier follows behavesAs' $saved[2]['anthropicFamilyTier'] 'sonnet'
    Assert-True 'models.json is a JSON array' ((Get-Content -Raw -LiteralPath $modelFile).TrimStart().StartsWith('['))

    Update-CpaModelFile -Mode add -Spec 'claude-opus-4-8=Opus 4.8 (CPA)' 6>$null
    $saved = @(Read-CpaModelFile)
    Assert-Equal 'the same ID is updated in place' $saved.Count 3
    Assert-Equal 'updated label' $saved[0]['labelOverride'] 'Opus 4.8 (CPA)'

    # The config writer keeps the built-in models first and appends extras.
    $script:CpaKey = 'test-key-3'
    Write-CpaConfig 6>$null
    $profileData = Get-Content -Raw -LiteralPath $profilePath | ConvertFrom-Json
    Assert-Equal 'extras follow the three built-ins' ((@($profileData.inferenceModels) | ForEach-Object { $_.name }) -join ',') 'claude-sonnet-5-6,claude-opus-5-6,claude-haiku-5-5,claude-opus-4-8,acme-sonnet-cpa,opencode-go/claude-sonnet-4-5-cpa'

    # A hand-edited models.json cannot inject unknown keys, duplicates or nameless entries.
    Write-TestFile $modelFile '[{"name":"claude-haiku-x","evil":"1","anthropicFamilyTier":"bogus"},{"name":"claude-sonnet-5-6"},{"nope":1},"text"]'
    Write-CpaConfig 6>$null
    $profileData = Get-Content -Raw -LiteralPath $profilePath | ConvertFrom-Json
    $custom = @($profileData.inferenceModels) | Where-Object { $_.name -eq 'claude-haiku-x' }
    Assert-Equal 'only one valid extra model is written' (@($profileData.inferenceModels).Count) 4
    Assert-True 'unknown keys are dropped' (-not $custom.PSObject.Properties['evil'])
    Assert-Equal 'an invalid tier is recomputed' $custom.anthropicFamilyTier 'haiku'

    Remove-Item -LiteralPath $modelFile -Force
    Update-CpaModelFile -Mode add -Spec 'a-sonnet=A', 'b-opus=B' 6>$null
    Update-CpaModelFile -Mode remove -Spec 'a-sonnet' 6>$null
    Assert-Equal 'remove keeps the other models' ((@(Read-CpaModelFile) | ForEach-Object { $_['name'] }) -join ',') 'b-opus'
    Update-CpaModelFile -Mode remove -Spec 'b-opus' 6>$null
    # Windows PowerShell 5.1 puts line breaks inside the empty array, so ignore whitespace.
    Assert-Equal 'removing everything leaves an empty JSON array' ((Get-Content -Raw -LiteralPath $modelFile) -replace '\s', '') '[]'

    # Old default aliases that were deleted on the server are removed; other models stay.
    Remove-Item -LiteralPath $modelFile -Force -ErrorAction SilentlyContinue
    Update-CpaModelFile -Mode add -Spec 'opus-6-2-astra-cpa=GPT 6.2 Astra=claude-opus-5-6', 'sonnet-6-2-sol-cpa=GPT 6.2 Sol=claude-sonnet-5', 'haiku-6-luna-cpa=GPT-6 Luna=claude-haiku-5-5', 'sonnet-4-argon-cpa=Gemini 4 Argon=claude-sonnet-5', 'sonnet-4-5-cpa=DeepSeek V4 Pro=claude-sonnet-5', 'claude-opus-4-8=Opus 4.8' 6>$null
    $said = (& { Remove-CpaLegacyModel } 6>&1 | Out-String)
    Assert-True 'legacy cleanup says what it did' ($said.Trim().Length -gt 0)
    Assert-Equal 'legacy cleanup keeps current models' ((@(Read-CpaModelFile) | ForEach-Object { $_['name'] }) -join ',') 'sonnet-4-5-cpa,claude-opus-4-8'
    $said = (& { Remove-CpaLegacyModel } 6>&1 | Out-String)
    Assert-Equal 'legacy cleanup is silent when there is nothing to remove' $said.Trim() ''

    # Main models and -ListModels, with the HTTP layer stubbed.
    $script:stubStatus = @{}
    function Invoke-CpaHttp {
        param([string]$Method = 'GET', [string]$Url, [hashtable]$Headers = @{}, [string]$Body = $null, [int]$TimeoutSec = 25)
        $null = $Method, $Headers, $TimeoutSec
        if ($Url.EndsWith('/v1/models')) {
            return @{ Status = 200; Body = '{"data":[{"id":"claude-sonnet-5-6"},{"id":"Claude-Opus-4-8"},{"id":"gpt-x"}]}' }
        }
        $model = ''
        if ($Body) { $model = [string](($Body | ConvertFrom-Json).model) }
        $code = 401
        if ($script:stubStatus.ContainsKey($model)) { $code = $script:stubStatus[$model] }
        $reply = '{"type":"error"}'
        if ($code -eq 200) { $reply = '{"type":"message"}' }
        return @{ Status = $code; Body = $reply }
    }
    $script:CpaKey = 'new-key'
    Remove-Item -LiteralPath $modelFile -Force
    $script:stubStatus = @{ 'opus-astra-6-3-claude-code' = 200; 'opus-astra-6-2-claude-code' = 200; 'sonnet-sol-6-2-claude-code' = 429; 'sonnet-terra-6-1-claude-code' = 503; 'haiku-luna-6-claude-code' = 401 }
    Add-CpaMainModel 6>$null
    $added = @(Read-CpaModelFile)
    Assert-Equal 'only reachable main models are added (429 and 5xx count as reachable)' (($added | ForEach-Object { $_['name'] }) -join ',') 'opus-astra-6-3-claude-code,opus-astra-6-2-claude-code,sonnet-sol-6-2-claude-code,sonnet-terra-6-1-claude-code'
    $script:stubStatus = @{ 'probe-503' = 503; 'probe-429' = 429 }
    Assert-True 'probe: a server error does not prove access in strict mode' (-not (Test-CpaModelAccess 'probe-503' -Strict))
    Assert-True 'probe: a server error stays acceptable in the lenient mode' (Test-CpaModelAccess 'probe-503')
    Assert-True 'probe: 429 means the key has access, even in strict mode' (Test-CpaModelAccess 'probe-429' -Strict)
    $script:stubStatus = @{ 'm-401' = 401; 'm-404' = 404; 'm-503' = 503; 'm-200' = 200 }
    Assert-True 'deny-only probe: 401 removes a model' (-not (Test-CpaModelAccess 'm-401' -DenyOnly))
    Assert-True 'deny-only probe: 404 removes a model' (-not (Test-CpaModelAccess 'm-404' -DenyOnly))
    Assert-True 'deny-only probe: a server error keeps a model' (Test-CpaModelAccess 'm-503' -DenyOnly)
    Assert-True 'deny-only probe: 200 keeps a model' (Test-CpaModelAccess 'm-200' -DenyOnly)
    # A key without Opus: the Claude model probe drops only Opus.
    $script:stubStatus = @{ 'claude-sonnet-5-6' = 200; 'claude-opus-5-6' = 401; 'claude-haiku-5-5' = 200 }
    Resolve-CpaClaudeModel 3>$null 6>$null
    Assert-True 'key without Opus: only Opus is dropped' ($script:CpaClaudeOk['claude-sonnet-5-6'] -and -not $script:CpaClaudeOk['claude-opus-5-6'] -and $script:CpaClaudeOk['claude-haiku-5-5'])
    $script:stubStatus = @{ 'claude-sonnet-5-6' = 401; 'claude-opus-5-6' = 401; 'claude-haiku-5-5' = 401 }
    Resolve-CpaClaudeModel 3>$null 6>$null
    Assert-True 'every Claude model refused: the list stays whole' ($script:CpaClaudeOk['claude-sonnet-5-6'] -and $script:CpaClaudeOk['claude-opus-5-6'] -and $script:CpaClaudeOk['claude-haiku-5-5'])
    $script:CpaClaudeOk = @{ 'claude-sonnet-5-6' = $true; 'claude-opus-5-6' = $true; 'claude-haiku-5-5' = $true }
    # Key check pings a model the key holds, not always Haiku.
    Assert-Equal 'ping: Haiku first' (Select-CpaPingModel -Ids @('claude-opus-5-6', 'claude-haiku-5-5')) 'claude-haiku-5-5'
    Assert-Equal 'ping: Sonnet when no Haiku' (Select-CpaPingModel -Ids @('gpt-6-luna', 'claude-sonnet-5-6')) 'claude-sonnet-5-6'
    Assert-Equal 'ping: GPT alias only' (Select-CpaPingModel -Ids @('gpt-6-luna', 'haiku-luna-6-claude-code')) 'haiku-luna-6-claude-code'
    Assert-Equal 'ping: first model otherwise' (Select-CpaPingModel -Ids @('gpt-6-luna')) 'gpt-6-luna'
    Assert-True 'ping: empty list gives nothing' ($null -eq (Select-CpaPingModel -Ids @()))
    Assert-Equal 'main model label' $added[0]['labelOverride'] 'GPT 6.3 Astra'
    Assert-Equal 'main model behavesAs' $added[0]['behavesAs'] 'claude-opus-5-6'
    Assert-Equal 'main model tier follows behavesAs' $added[0]['anthropicFamilyTier'] 'opus'

    Remove-Item -LiteralPath $modelFile -Force
    $script:stubStatus = @{}
    Add-CpaMainModel 6>$null
    Assert-True 'nothing is written when no main model is reachable' (-not (Test-Path -LiteralPath $modelFile))

    $env:CPA_API_KEY = 'new-key'
    $script:Opt.Key = ''
    $listing = (Show-CpaModelList 6>&1 | Out-String)
    $env:CPA_API_KEY = $null
    Assert-True '-ListModels shows Claude models' ($listing.Contains('claude-sonnet-5-6') -and $listing.Contains('Claude-Opus-4-8'))
    # This file has no BOM, so it must stay ASCII (Windows PowerShell 5.1 reads it as ANSI).
    Assert-True '-ListModels counts the other models' ($listing -match ': 1\. ')

    # --- Fable 5.2 probe (the HTTP layer is stubbed above) -------------------------------
    $script:stubStatus = @{ 'claude-fable-5-2' = 200 }
    Resolve-CpaFable 6>$null
    Assert-True 'Fable probe: a working alias is accepted' $script:CpaFableOk
    $script:stubStatus = @{ 'claude-fable-5-2' = 429 }
    Resolve-CpaFable 6>$null
    Assert-True 'Fable probe: a rate limit still counts as access' $script:CpaFableOk
    $script:stubStatus = @{}
    $said = (& { Resolve-CpaFable } 6>&1 | Out-String)
    Assert-True 'Fable probe: no access means no Fable' (-not $script:CpaFableOk)
    Assert-True 'Fable probe: the user is told' ($said.Contains('WARN') -and $said.Contains('claude-fable-5-2'))

    # --- Claude Code settings (%USERPROFILE%\.claude\settings.json) ------------------------
    $ccDir = Join-Path $env:USERPROFILE '.claude'
    $ccPath = Join-Path $ccDir 'settings.json'
    $ccKey = 'cpa-test-key-0123456789'
    function Get-TestBackupCount {
        return @(Get-ChildItem -LiteralPath $ccDir -File -Filter 'settings.json.bak-cpa-*').Count
    }
    function Get-TestSetting {
        return (Get-Content -Raw -LiteralPath $ccPath | ConvertFrom-Json)
    }
    # Earlier tests left their own files here.
    Get-ChildItem -LiteralPath $ccDir -Force | Remove-Item -Recurse -Force
    $script:CpaKey = $ccKey
    $script:Opt.BaseUrl = 'https://cpa.example.test'
    $script:CpaFableOk = $true

    # 1. A fresh machine gets the full setup.
    $said = (& { Write-CpaClaudeCodeConfig } 6>&1 | Out-String)
    $s = Get-TestSetting
    Assert-Equal 'claude code: base url' $s.env.ANTHROPIC_BASE_URL 'https://cpa.example.test'
    Assert-Equal 'claude code: token is the CPA key' $s.env.ANTHROPIC_AUTH_TOKEN $ccKey
    Assert-Equal 'claude code: sonnet model' $s.env.ANTHROPIC_DEFAULT_SONNET_MODEL 'claude-sonnet-5-6'
    Assert-Equal 'claude code: opus model' $s.env.ANTHROPIC_DEFAULT_OPUS_MODEL 'claude-opus-5-6'
    Assert-Equal 'claude code: haiku model' $s.env.ANTHROPIC_DEFAULT_HAIKU_MODEL 'claude-haiku-5-5'
    Assert-Equal 'claude code: small fast model' $s.env.ANTHROPIC_SMALL_FAST_MODEL 'claude-haiku-5-5'
    Assert-Equal 'claude code: Fable model' $s.env.ANTHROPIC_DEFAULT_FABLE_MODEL 'claude-fable-5-2'
    Assert-Equal 'claude code: default model' $s.model 'sonnet'
    Assert-Equal 'claude code: fallback models' (@($s.fallbackModel) -join ',') 'claude-opus-5-6,claude-fable-5-2'
    Assert-Equal 'claude code: opus effort' ($s.modelSettings.'claude-opus-5-6'.effortLevel) 'xhigh'
    Assert-Equal 'claude code: sonnet effort' ($s.modelSettings.'claude-sonnet-5-6'.effortLevel) 'high'
    Assert-Equal 'claude code: Fable effort' ($s.modelSettings.'claude-fable-5-2'.effortLevel) 'xhigh'
    Assert-Equal 'claude code: telemetry off' $s.env.DISABLE_TELEMETRY '1'
    Assert-Equal 'claude code: timeout' $s.env.API_TIMEOUT_MS '600000'
    Assert-Equal 'claude code: web fetch preflight skipped' ([string]$s.skipWebFetchPreflight) 'True'
    Assert-Equal 'claude code: thinking on' ([string]$s.alwaysThinkingEnabled) 'True'
    Assert-Equal 'claude code: thinking summaries on' ([string]$s.showThinkingSummaries) 'True'
    Assert-True 'claude code: no status line on Windows' (-not $s.PSObject.Properties['statusLine'])
    Assert-True 'claude code: fallbackModel is a JSON array' ((Get-Content -Raw -LiteralPath $ccPath) -match '"fallbackModel":\s*\[')
    $ccBytes = [System.IO.File]::ReadAllBytes($ccPath)
    Assert-True 'claude code: settings.json has no BOM' (-not ($ccBytes[0] -eq 0xEF -and $ccBytes[1] -eq 0xBB))
    Assert-True 'claude code: a fresh file needs no backup' ((Get-TestBackupCount) -eq 0)
    Assert-True 'claude code: the key is never printed' (-not $said.Contains($ccKey))

    # 2. A second run changes nothing but leaves a backup copy.
    $before = Get-Content -Raw -LiteralPath $ccPath
    Write-CpaClaudeCodeConfig 6>$null
    Assert-True 'claude code: a second run does not change settings.json' ((Get-Content -Raw -LiteralPath $ccPath) -eq $before)
    Assert-True 'claude code: a backup copy is created' ((Get-TestBackupCount) -ge 1)

    # 3. The user's own choices survive; the CPA address, key and models are rewritten.
    Write-TestFile $ccPath ('{"model":"opus","theme":"dark",' +
        '"env":{"ANTHROPIC_BASE_URL":"https://api.anthropic.com","ANTHROPIC_AUTH_TOKEN":"old-token",' +
        '"ANTHROPIC_API_KEY":"sk-ant-direct-key-must-not-reach-cpa","MY_VAR":"keep"},' +
        '"modelSettings":{"claude-sonnet-5-6":{"effortLevel":"low"}},' +
        '"statusLine":{"type":"command","command":"C:/tools/mine.cmd"}}')
    $said = (& { Write-CpaClaudeCodeConfig } 6>&1 | Out-String)
    $s = Get-TestSetting
    Assert-Equal 'claude code: the user model stays' $s.model 'opus'
    Assert-Equal 'claude code: unknown settings stay' $s.theme 'dark'
    Assert-Equal 'claude code: unknown env values stay' $s.env.MY_VAR 'keep'
    Assert-Equal 'claude code: the user effort stays' ($s.modelSettings.'claude-sonnet-5-6'.effortLevel) 'low'
    Assert-Equal 'claude code: effort is still added where missing' ($s.modelSettings.'claude-opus-5-6'.effortLevel) 'xhigh'
    Assert-Equal 'claude code: the user status line stays' $s.statusLine.command 'C:/tools/mine.cmd'
    Assert-Equal 'claude code: base url is rewritten to CPA' $s.env.ANTHROPIC_BASE_URL 'https://cpa.example.test'
    Assert-Equal 'claude code: token is rewritten to the CPA key' $s.env.ANTHROPIC_AUTH_TOKEN $ccKey
    Assert-True 'claude code: a key for another service is removed' (-not $s.env.PSObject.Properties['ANTHROPIC_API_KEY'])
    Assert-True 'claude code: the removal is mentioned' ($said.Contains('ANTHROPIC_API_KEY'))
    Assert-True 'claude code: the removed key is not printed' (-not $said.Contains('sk-ant-direct-key-must-not-reach-cpa'))
    $inBackup = @(Get-ChildItem -LiteralPath $ccDir -File -Filter 'settings.json.bak-cpa-*' | Where-Object { (Get-Content -Raw -LiteralPath $_.FullName).Contains('sk-ant-direct-key-must-not-reach-cpa') })
    Assert-True 'claude code: the removed key stays in a backup copy' ($inBackup.Count -ge 1)

    # A key that equals the CPA key is not "another service": it stays.
    Write-TestFile $ccPath ('{"env":{"ANTHROPIC_API_KEY":"' + $ccKey + '"}}')
    Write-CpaClaudeCodeConfig 6>$null
    $s = Get-TestSetting
    Assert-Equal 'claude code: ANTHROPIC_API_KEY equal to the CPA key stays' $s.env.ANTHROPIC_API_KEY $ccKey

    # 4. A broken settings.json (or one that is not a JSON object) is never touched.
    foreach ($broken in @('{ not json', '[1, 2]', '"text"', 'null')) {
        Write-TestFile $ccPath $broken
        $backupsBefore = Get-TestBackupCount
        $message = ''
        try { Write-CpaClaudeCodeConfig 6>$null } catch { $message = $_.Exception.Message }
        Assert-True ("claude code: refuses a broken file ($broken)") ($message.Contains('settings.json'))
        Assert-Equal ("claude code: the broken file stays untouched ($broken)") ([System.IO.File]::ReadAllText($ccPath)) $broken
        Assert-True ("claude code: no backup for a refused file ($broken)") ((Get-TestBackupCount) -eq $backupsBefore)
    }

    # 4a. An empty settings.json counts as an empty object.
    Write-TestFile $ccPath ''
    Write-CpaClaudeCodeConfig 6>$null
    $s = Get-TestSetting
    Assert-Equal 'claude code: an empty settings.json is accepted' $s.env.ANTHROPIC_BASE_URL 'https://cpa.example.test'

    # 5. At most three backup copies are kept (the newest ones).
    Get-ChildItem -LiteralPath $ccDir -File -Filter 'settings.json.bak-cpa-*' | Remove-Item -Force
    Write-TestFile $ccPath '{}'
    foreach ($i in 1..5) { Write-TestFile (Join-Path $ccDir ('settings.json.bak-cpa-20200101-00000' + $i)) '{}' }
    Write-CpaClaudeCodeConfig 6>$null
    Assert-Equal 'claude code: three backup copies are kept' (Get-TestBackupCount) 3
    Assert-True 'claude code: the oldest copies are removed' (-not (Test-Path -LiteralPath (Join-Path $ccDir 'settings.json.bak-cpa-20200101-000001')))
    Assert-True 'claude code: the newest old copy is kept' (Test-Path -LiteralPath (Join-Path $ccDir 'settings.json.bak-cpa-20200101-000005'))

    # 6. Options: no Fable, -KeepTelemetry.
    Remove-Item -LiteralPath $ccPath -Force
    $script:CpaFableOk = $false
    $script:Opt.KeepTelemetry = $true
    Write-CpaClaudeCodeConfig 6>$null
    $s = Get-TestSetting
    Assert-True 'claude code: no Fable model without access' (-not $s.env.PSObject.Properties['ANTHROPIC_DEFAULT_FABLE_MODEL'] -and -not $s.modelSettings.PSObject.Properties['claude-fable-5-2'])
    Assert-True 'claude code: a single fallback is still a JSON array' ((Get-Content -Raw -LiteralPath $ccPath) -match '"fallbackModel":\s*\[\s*"claude-opus-5-6"\s*\]')
    Assert-True 'claude code: -KeepTelemetry leaves DISABLE_TELEMETRY unset' (-not $s.env.PSObject.Properties['DISABLE_TELEMETRY'])
    $script:Opt.KeepTelemetry = $false

    # 6b. A key that lost Fable access: the installer's own Fable entries go away.
    Remove-Item -LiteralPath $ccPath -Force
    $script:CpaFableOk = $true
    Write-CpaClaudeCodeConfig 6>$null
    $script:CpaFableOk = $false
    Write-CpaClaudeCodeConfig 6>$null
    $s = Get-TestSetting
    Assert-True 'claude code: stale Fable entries are removed when access is lost' (-not $s.env.PSObject.Properties['ANTHROPIC_DEFAULT_FABLE_MODEL'] -and -not $s.modelSettings.PSObject.Properties['claude-fable-5-2'] -and -not ((Get-Content -Raw -LiteralPath $ccPath) -match 'claude-fable-5-2'))

    # 6c. Main CPA models (GPT, Gemini, DeepSeek): only the ones the key can use; the user's own picker rows stay.
    $script:CpaMainProbedOk = @{}
    & {
        function Test-CpaModelAccess {
            param([string]$Model, [switch]$Strict, [switch]$DenyOnly)
            $null = $Strict, $DenyOnly
            return ($Model -ne 'opus-astra-6-2-claude-code' -and $Model -ne 'sonnet-neon-4-claude-code')
        }
        Resolve-CpaGoogleModel 6>$null
    }
    Assert-Equal 'picker: the models the key can use are listed' ($script:CpaGoogleAdded -join ',') 'GPT 6.3 Astra,GPT 6.2 Sol,GPT 6.1 Terra,GPT-6 Luna,Gemini 4 Carbon,Gemini 4 Helium,DeepSeek V4.1 Flash'
    Assert-Equal 'picker: refused models are reported' ($script:CpaGoogleSkipped -join ',') 'GPT 6.2 Astra,Gemini 4 Neon'
    Write-TestFile $ccPath '{"modelPicker":{"options":[{"model":"my-own","label":"Mine"},{"model":"opus-hydrogen-4-claude-code","label":"Old"}],"replaceBuiltInOptions":true}}'
    Write-CpaClaudeCodeConfig 6>$null
    Write-CpaClaudeCodeConfig 6>$null
    $s = Get-TestSetting
    Assert-Equal 'picker: own rows stay, legacy goes, ours are added once' (@($s.modelPicker.options | ForEach-Object { $_.model }) -join ',') 'my-own,opus-astra-6-3-claude-code,sonnet-sol-6-2-claude-code,sonnet-terra-6-1-claude-code,haiku-luna-6-claude-code,sonnet-carbon-4-claude-code,haiku-helium-4-claude-code,haiku-flash-4-1-claude-code'
    Assert-True 'picker: replaceBuiltInOptions of the user stays' ($s.modelPicker.replaceBuiltInOptions -eq $true)
    $script:CpaGoogleOk = @{}
    foreach ($gm in (Get-CpaGoogleModel)) { $script:CpaGoogleOk[$gm.name] = $false }
    Write-CpaClaudeCodeConfig 6>$null
    $s = Get-TestSetting
    Assert-Equal 'picker: rows the key lost are removed, own rows stay' (@($s.modelPicker.options | ForEach-Object { $_.model }) -join ',') 'my-own'
    Write-TestFile $ccPath '{}'
    Write-CpaClaudeCodeConfig 6>$null
    $s = Get-TestSetting
    Assert-True 'picker: no modelPicker when the key has no main model' (-not $s.PSObject.Properties['modelPicker'])
    Write-TestFile $ccPath '{"modelPicker":"odd"}'
    Write-CpaClaudeCodeConfig 6>$null
    $s = Get-TestSetting
    Assert-Equal 'picker: an unexpected modelPicker is left alone' $s.modelPicker 'odd'
    $script:CpaGoogleOk = @{}

    # The key never appears in what the installer prints.
    $script:CpaFableOk = $true
    $said = (& { Write-CpaClaudeCodeConfig; Write-CpaConfig } 6>&1 | Out-String)
    Assert-True 'the key is never printed by the config writers' (-not $said.Contains($ccKey))

    # --- -Check: new profile lines, the deprecated key and the Claude Code section ----------
    function Get-CpaInstalledApp { return @{ Kind = 'msix'; Version = [version]'1.2.3'; Path = 'C:\fake'; Package = $null } }
    function Get-CpaLatestArtifact { return @{ Version = $null; Url = 'https://example.test/Claude.msix'; Sha256 = $null; Source = 'test' } }
    function Get-CpaVmPlatformState { return 'enabled' }
    function Get-CpaAppProcess { return @() }
    $script:Opt.BaseUrl = 'https://cpa.2brain.pro'
    $script:Opt.Key = ''
    $script:Opt.Check = $true
    $script:CpaKey = 'new-key'
    Write-CpaConfig 6>$null
    Write-CpaClaudeCodeConfig 6>$null
    $script:checkRc = $null
    $checkText = (& { $script:checkRc = Invoke-CpaCheck } 6>&1 | Out-String)
    Assert-Equal 'check: a healthy setup passes' $script:checkRc 0
    Assert-True 'check: prints desktop_home' ($checkText -match 'desktop_home: standard')
    Assert-True 'check: prints default_effort' ($checkText -match 'default_effort: high')
    Assert-True 'check: no chat_tab_enabled line any more' (-not $checkText.Contains('chat_tab_enabled'))
    Assert-True 'check: no deprecated_key line on a clean profile' (-not $checkText.Contains('deprecated_key'))
    Assert-True 'check: shows the Claude Code section' ($checkText.Contains('== Claude Code'))
    Assert-True 'check: shows Claude Code CLI line' ($checkText.Contains('cli: '))
    Assert-True 'check: Claude Code base url matches' ($checkText -match 'base_url_matches: yes')
    Assert-True 'check: Claude Code token is present' ($checkText -match 'token_present: yes')
    Assert-True 'check: Claude Code model is shown' ($checkText -match 'model: sonnet')
    Assert-True 'check: the key is never printed' (-not $checkText.Contains('new-key'))

    $p = Get-TestProfile
    $p | Add-Member -NotePropertyName 'chatTabEnabled' -NotePropertyValue $false
    Write-CpaJsonFile $profilePath $p
    $checkText = (& { $script:checkRc = Invoke-CpaCheck } 6>&1 | Out-String)
    Assert-True 'check: flags the deprecated key' ($checkText -match 'deprecated_key: chatTabEnabled')
    Assert-Equal 'check: fails while the deprecated key is in the profile' $script:checkRc 1
    $script:Opt.Check = $false

    # --- README: the Windows key check command ----------------------------------------
    # Run the command exactly as printed in README, with Read-Host and Invoke-WebRequest
    # replaced by stand-ins. Defined last, so they cannot affect the tests above.
    $readmeText = [System.IO.File]::ReadAllText((Join-Path $repo 'README.md'), [System.Text.Encoding]::UTF8)
    $found = [regex]::Match($readmeText, '(?s)```powershell\r?\n(\$s = Read-Host.*?)\r?\n```')
    Assert-True 'README has the Windows key check command' $found.Success
    function Read-Host {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification = 'Stand-in so the README command can run without a person typing.')]
        param($Prompt, [switch]$AsSecureString)
        $null = $Prompt, $AsSecureString
        $secure = New-Object System.Security.SecureString
        foreach ($ch in 'abc-test-key'.ToCharArray()) { $secure.AppendChar($ch) }
        return $secure
    }
    $script:sentKey = $null
    function Invoke-WebRequest {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification = 'Stand-in so the README command never reaches the network.')]
        param($Uri, $Headers, [switch]$UseBasicParsing)
        $null = $Uri, $UseBasicParsing
        $script:sentKey = $Headers['x-api-key']
        return [pscustomobject]@{ StatusCode = 200 }
    }
    $checkOut = (Invoke-Expression $found.Groups[1].Value | Out-String)
    Assert-True 'key check prints the number of characters' ($checkOut -match ': 12\s')
    Assert-True 'key check prints the fingerprint' ($checkOut.Contains((Get-CpaFingerprint 'abc-test-key')))
    Assert-True 'key check prints the server answer' ($checkOut -match 'HTTP 200')
    Assert-True 'key check never prints the key' (-not $checkOut.Contains('abc-test-key'))
    Assert-Equal 'key check sends the key in the x-api-key header' $script:sentKey 'abc-test-key'

    # --- model list auto-sync -----------------------------------------------------
    Assert-True 'parameter -SyncModels exists' ($paramNames -contains 'SyncModels')
    Assert-True 'parameter -NoAutoSync exists' ($paramNames -contains 'NoAutoSync')
    $usage = (& { Show-CpaUsage } 6>&1 | Out-String)
    Assert-True 'help describes -NoAutoSync and -SyncModels' ($usage.Contains('-NoAutoSync') -and $usage.Contains('-SyncModels'))
    Assert-Equal 'derived label for an unknown alias' (Get-CpaDerivedModelSpec 'haiku-lumen-7-claude-code') 'haiku-lumen-7-claude-code=Lumen 7=claude-haiku-5-5'
    Assert-Equal 'derived label with a dotted version' (Get-CpaDerivedModelSpec 'sonnet-big-model-2-5-claude-code') 'sonnet-big-model-2-5-claude-code=Big Model 2.5=claude-sonnet-5'

    $syncSupport = Join-Path $env:LOCALAPPDATA 'Claude-3p'
    Remove-Item -LiteralPath $syncSupport -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath (Join-Path $env:USERPROFILE '.claude\settings.json') -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath (Join-Path $env:USERPROFILE '.codex\config.toml') -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath (Join-Path $env:LOCALAPPDATA 'claude-desktop-cpa') -Recurse -Force -ErrorAction SilentlyContinue
    $syncModelFile = Get-CpaModelFile
    $script:Opt.BaseUrl = 'https://cpa.2brain.pro'
    $script:Opt.MainModels = $true
    $script:Opt.AutoSync = $true
    $script:CpaFableOk = $false
    $script:CpaClaudeOk = @{ 'claude-sonnet-5-6' = $true; 'claude-opus-5-6' = $true; 'claude-haiku-5-5' = $true }
    $script:CpaKey = 'sync-key'
    Update-CpaModelFile -Mode add -Spec 'opus-astra-6-2-claude-code=GPT 6.2 Astra=claude-opus-5-6', 'sonnet-gone-1-claude-code=Gone One=claude-sonnet-5', 'extra-keep=Extra Keep=claude-sonnet-5' 6>$null
    Write-CpaConfig 6>$null

    function Get-CpaInstalledApp { return @{ Kind = 'msix'; Version = [version]'1.2.3'; Path = 'C:\fake'; Package = $null } }
    function Get-CpaAppProcess { return @() }
    $script:syncStatus = 200
    $script:syncBody = '{"data":[{"id":"claude-sonnet-5-6"},{"id":"opus-astra-6-3-claude-code"},{"id":"opus-astra-6-2-claude-code"},{"id":"haiku-lumen-7-claude-code"},{"id":"gpt-6.3-astra"}]}'
    $script:syncSeenKey = ''
    $script:syncSeenUrl = ''
    function Invoke-CpaHttp {
        param([string]$Method = 'GET', [string]$Url, [hashtable]$Headers = @{}, [string]$Body = $null, [int]$TimeoutSec = 25)
        $null = $Method, $Body, $TimeoutSec
        $script:syncSeenKey = [string]$Headers['x-api-key']
        $script:syncSeenUrl = $Url
        return @{ Status = $script:syncStatus; Body = $script:syncBody }
    }
    function Get-SyncProfileNameList {
        $ctx = Get-CpaSyncProfile
        return ((@((Read-CpaJson $ctx.Path).inferenceModels) | ForEach-Object { $_.name }) -join ',')
    }
    function Get-SyncModelFileNameList { return ((@(Read-CpaModelFile) | ForEach-Object { $_['name'] }) -join ',') }

    $syncCtx = Get-CpaSyncProfile
    $profileBefore = Read-CpaJson $syncCtx.Path
    $rc = Invoke-CpaModelSync 6>$null
    Assert-Equal 'sync returns 0' $rc 0
    Assert-Equal 'sync updates models.json: new aliases added, vanished alias removed, other entries kept' (Get-SyncModelFileNameList) 'opus-astra-6-2-claude-code,extra-keep,haiku-lumen-7-claude-code,opus-astra-6-3-claude-code'
    Assert-Equal 'sync updates the profile list' (Get-SyncProfileNameList) 'claude-sonnet-5-6,claude-opus-5-6,claude-haiku-5-5,opus-astra-6-2-claude-code,extra-keep,haiku-lumen-7-claude-code,opus-astra-6-3-claude-code'
    Assert-Equal 'sync asks the address from the profile' $script:syncSeenUrl 'https://cpa.2brain.pro/v1/models'
    Assert-Equal 'sync sends the profile key' $script:syncSeenKey 'sync-key'
    $profileAfter = Read-CpaJson $syncCtx.Path
    $lumen = @($profileAfter.inferenceModels) | Where-Object { $_.name -eq 'haiku-lumen-7-claude-code' } | Select-Object -First 1
    Assert-Equal 'sync gives an unknown alias a derived label' $lumen.labelOverride 'Lumen 7'
    Assert-Equal 'sync gives an unknown alias the tier behaviour' $lumen.behavesAs 'claude-haiku-5-5'
    $astra = @($profileAfter.inferenceModels) | Where-Object { $_.name -eq 'opus-astra-6-3-claude-code' } | Select-Object -First 1
    Assert-Equal 'sync uses the known label for a known alias' $astra.labelOverride 'GPT 6.3 Astra'
    Assert-Equal 'sync keeps the key' $profileAfter.inferenceGatewayApiKey $profileBefore.inferenceGatewayApiKey
    Assert-Equal 'sync keeps the other profile settings' ($profileAfter.desktopHome + '|' + $profileAfter.inferenceGatewayBaseUrl) ($profileBefore.desktopHome + '|' + $profileBefore.inferenceGatewayBaseUrl)
    Assert-True 'sync saves a backup of the profile' (Test-Path -LiteralPath (Join-Path $syncSupport ('.cpa-backups\sync-' + (Split-Path -Leaf $syncCtx.Path))))
    Assert-True 'sync writes a log line' ((Get-Content -Raw -LiteralPath (Get-CpaSyncLog)).Contains('haiku-lumen-7-claude-code'))

    $hashBefore = (Get-FileHash -LiteralPath $syncCtx.Path -Algorithm SHA256).Hash
    $logBefore = (Get-Content -LiteralPath (Get-CpaSyncLog)).Count
    $said = (& { $null = Invoke-CpaModelSync } 6>&1 | Out-String)
    Assert-Equal 'a second sync changes nothing' (Get-FileHash -LiteralPath $syncCtx.Path -Algorithm SHA256).Hash $hashBefore
    Assert-Equal 'a second sync adds no log line' (Get-Content -LiteralPath (Get-CpaSyncLog)).Count $logBefore
    $null = $said

    # Claude is running: nothing changes.
    $script:syncBody = '{"data":[{"id":"claude-sonnet-5-6"},{"id":"opus-astra-6-3-claude-code"},{"id":"opus-astra-6-2-claude-code"},{"id":"haiku-lumen-7-claude-code"},{"id":"sonnet-new-2-claude-code"}]}'
    function Get-CpaAppProcess { return @('running') }
    $null = Invoke-CpaModelSync 6>$null
    Assert-True 'no change while Claude is running' (-not ((Get-SyncModelFileNameList).Contains('sonnet-new-2')))
    function Get-CpaAppProcess { return @() }
    $null = Invoke-CpaModelSync 6>$null
    Assert-True 'the new alias is added once Claude is closed' ((Get-SyncModelFileNameList).Contains('sonnet-new-2-claude-code'))

    # A refused key, an unreachable CPA or an empty answer never removes anything.
    $namesBefore = Get-SyncModelFileNameList
    $script:syncStatus = 401
    $script:syncBody = '{"error":"no"}'
    $null = Invoke-CpaModelSync 6>$null
    Assert-Equal 'a refused key changes nothing' (Get-SyncModelFileNameList) $namesBefore
    $script:syncStatus = 0
    $script:syncBody = ''
    $null = Invoke-CpaModelSync 6>$null
    Assert-Equal 'an unreachable CPA changes nothing' (Get-SyncModelFileNameList) $namesBefore
    $script:syncStatus = 200
    $script:syncBody = '{"data":[]}'
    $null = Invoke-CpaModelSync 6>$null
    Assert-Equal 'an empty answer changes nothing' (Get-SyncModelFileNameList) $namesBefore
    $script:syncBody = 'not json'
    $null = Invoke-CpaModelSync 6>$null
    Assert-Equal 'a broken answer changes nothing' (Get-SyncModelFileNameList) $namesBefore

    # An alias with another vendor's name is refused without failing the run.
    $script:syncBody = '{"data":[{"id":"opus-astra-6-3-claude-code"},{"id":"opus-astra-6-2-claude-code"},{"id":"haiku-lumen-7-claude-code"},{"id":"sonnet-new-2-claude-code"},{"id":"sonnet-gpt-9-claude-code"}]}'
    $rc = Invoke-CpaModelSync 6>$null
    Assert-Equal 'a refused alias does not fail the sync' $rc 0
    Assert-True 'the refused alias is not added' (-not ((Get-SyncModelFileNameList).Contains('gpt-9')))

    # -ClaudeOnly: nothing is added, but vanished aliases are still removed.
    $script:Opt.MainModels = $false
    $script:syncBody = '{"data":[{"id":"opus-astra-6-3-claude-code"},{"id":"haiku-lumen-7-claude-code"},{"id":"sonnet-fresh-3-claude-code"}]}'
    $null = Invoke-CpaModelSync 6>$null
    Assert-Equal '-ClaudeOnly adds nothing and removes what vanished' (Get-SyncModelFileNameList) 'extra-keep,haiku-lumen-7-claude-code,opus-astra-6-3-claude-code'
    $script:Opt.MainModels = $true

    # The app encrypts the key in the profile: the key of Claude Code for the same address is used.
    $syncCtx = Get-CpaSyncProfile
    $pd = Read-CpaJson $syncCtx.Path
    Set-CpaProp $pd 'inferenceGatewayApiKey' ('x' * 150)
    Write-CpaJsonFile $syncCtx.Path $pd
    $script:syncBody = '{"data":[{"id":"opus-astra-6-3-claude-code"},{"id":"haiku-lumen-7-claude-code"}]}'
    $script:syncSeenKey = ''
    $null = Invoke-CpaModelSync 6>$null
    Assert-Equal 'no usable key: nothing is sent' $script:syncSeenKey ''
    Write-TestFile (Join-Path $env:USERPROFILE '.claude\settings.json') '{"env":{"ANTHROPIC_BASE_URL":"https://cpa.2brain.pro","ANTHROPIC_AUTH_TOKEN":"cc-key"},"modelPicker":{"options":[{"model":"my-own","label":"Mine"},{"model":"opus-hydrogen-4-claude-code","label":"Legacy"}]}}'
    $null = Invoke-CpaModelSync 6>$null
    Assert-Equal 'the Claude Code key is used when the profile key is encrypted' $script:syncSeenKey 'cc-key'
    $syncedCc = Get-Content -Raw -LiteralPath (Join-Path $env:USERPROFILE '.claude\settings.json') | ConvertFrom-Json
    Assert-Equal 'sync also updates modelPicker in Claude Code settings.json' (@($syncedCc.modelPicker.options | ForEach-Object { $_.model }) -join ',') 'my-own,opus-astra-6-3-claude-code,haiku-lumen-7-claude-code'
    $ccHashBefore = (Get-FileHash -LiteralPath (Join-Path $env:USERPROFILE '.claude\settings.json') -Algorithm SHA256).Hash
    $null = Invoke-CpaModelSync 6>$null
    Assert-Equal 'a second sync leaves Claude Code settings.json untouched' (Get-FileHash -LiteralPath (Join-Path $env:USERPROFILE '.claude\settings.json') -Algorithm SHA256).Hash $ccHashBefore
    Write-TestFile (Join-Path $env:USERPROFILE '.claude\settings.json') '{"env":{"ANTHROPIC_BASE_URL":"https://other.example.test","ANTHROPIC_AUTH_TOKEN":"other-key"},"modelPicker":{"options":[{"model":"sonnet-gone-9-claude-code","label":"Keep"}]}}'
    $otherHashBefore = (Get-FileHash -LiteralPath (Join-Path $env:USERPROFILE '.claude\settings.json') -Algorithm SHA256).Hash
    $script:syncSeenKey = ''
    $null = Invoke-CpaModelSync 6>$null
    Assert-Equal 'a key saved for another address is never sent' $script:syncSeenKey ''
    Assert-Equal 'settings.json of another gateway is never touched by sync' (Get-FileHash -LiteralPath (Join-Path $env:USERPROFILE '.claude\settings.json') -Algorithm SHA256).Hash $otherHashBefore

    # --- runner copy and scheduled task (the scheduler cmdlets are stubbed) ---------
    $script:schedCalls = @{}
    $script:schedTask = $null
    function New-ScheduledTaskAction {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification = 'Stand-in so the test never touches the real Task Scheduler.')]
        param($Execute, $Argument)
        $script:schedCalls['Action'] = ([string]$Execute + ' ' + [string]$Argument)
        return 'action'
    }
    function New-ScheduledTaskTrigger {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification = 'Stand-in so the test never touches the real Task Scheduler.')]
        param([switch]$AtLogOn, [switch]$Once, $User, $At, $RepetitionInterval, $RepetitionDuration)
        $null = $User, $At, $RepetitionInterval, $RepetitionDuration, $Once
        if ($AtLogOn) { return 'logon' }
        return 'hourly'
    }
    function New-ScheduledTaskSettingsSet {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification = 'Stand-in so the test never touches the real Task Scheduler.')]
        param([switch]$StartWhenAvailable, [switch]$AllowStartIfOnBatteries, [switch]$DontStopIfGoingOnBatteries, $MultipleInstances, $ExecutionTimeLimit)
        $null = $StartWhenAvailable, $AllowStartIfOnBatteries, $DontStopIfGoingOnBatteries, $MultipleInstances, $ExecutionTimeLimit
        return 'settings'
    }
    function New-ScheduledTaskPrincipal {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification = 'Stand-in so the test never touches the real Task Scheduler.')]
        param($UserId, $LogonType, $RunLevel)
        $null = $UserId, $LogonType, $RunLevel
        return 'principal'
    }
    function Register-ScheduledTask {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification = 'Stand-in so the test never touches the real Task Scheduler.')]
        param($TaskName, $Action, $Trigger, $Settings, $Principal, $Description, [switch]$Force)
        $null = $Action, $Settings, $Principal, $Description, $Force
        $script:schedCalls['Name'] = $TaskName
        $script:schedCalls['Triggers'] = (@($Trigger) -join ',')
        $script:schedTask = 'registered'
    }
    function Get-ScheduledTask {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification = 'Stand-in so the test never touches the real Task Scheduler.')]
        [CmdletBinding()]
        param($TaskName)
        $null = $TaskName
        return $script:schedTask
    }
    function Unregister-ScheduledTask {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification = 'Stand-in so the test never touches the real Task Scheduler.')]
        [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'None')]
        param($TaskName)
        if ($PSCmdlet.ShouldProcess([string]$TaskName)) { $script:schedTask = $null }
    }

    Remove-Item -LiteralPath (Get-CpaSyncDir) -Recurse -Force -ErrorAction SilentlyContinue
    Install-CpaSyncRunner -SourcePath $installer
    Assert-Equal 'the runner is a copy of the installer' ([System.IO.File]::ReadAllText((Get-CpaSyncRunner), [System.Text.Encoding]::UTF8)) $text
    $runnerBytes = [System.IO.File]::ReadAllBytes((Get-CpaSyncRunner))
    Assert-True 'the runner has no BOM' (-not ($runnerBytes[0] -eq 0xEF -and $runnerBytes[1] -eq 0xBB))

    # Without a file (irm | iex) the release copy is downloaded and its checksum is checked.
    $script:sumsWrong = $false
    function Invoke-WebRequest {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification = 'Stand-in so the test never reaches the network.')]
        param($Uri, $OutFile, [switch]$UseBasicParsing)
        $null = $UseBasicParsing
        if ($Uri.EndsWith('/install.ps1')) { Copy-Item -LiteralPath $installer -Destination $OutFile -Force; return }
        $hash = (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($script:sumsWrong) { $hash = ('0' * 64) }
        Write-TestFile $OutFile ($hash + '  install.ps1' + "`n")
    }
    Remove-Item -LiteralPath (Get-CpaSyncDir) -Recurse -Force
    Install-CpaSyncRunner -SourcePath ''
    Assert-Equal 'the downloaded runner matches the release' ([System.IO.File]::ReadAllText((Get-CpaSyncRunner), [System.Text.Encoding]::UTF8)) $text
    Remove-Item -LiteralPath (Get-CpaSyncDir) -Recurse -Force
    $script:sumsWrong = $true
    $failed = $false
    try { Install-CpaSyncRunner -SourcePath '' } catch { $failed = $true }
    Assert-True 'a download with a wrong checksum is refused' $failed
    Assert-True 'a refused download leaves no runner' (-not (Test-Path -LiteralPath (Get-CpaSyncRunner)))
    $script:sumsWrong = $false

    $script:Opt.MainModels = $true
    Enable-CpaAutoSync 6>$null
    Assert-True 'auto-sync is on after enabling' (Test-CpaAutoSyncOn)
    Assert-Equal 'the task has the expected name' $script:schedCalls['Name'] 'claude-cpa-model-sync'
    Assert-Equal 'the task has a logon trigger and an hourly trigger' $script:schedCalls['Triggers'] 'logon,hourly'
    Assert-True 'the task runs the runner with -SyncModels' ($script:schedCalls['Action'].Contains('-SyncModels') -and $script:schedCalls['Action'].Contains((Get-CpaSyncRunner)) -and $script:schedCalls['Action'].StartsWith('powershell.exe'))
    Assert-True 'the task does not carry -ClaudeOnly by default' (-not $script:schedCalls['Action'].Contains('-ClaudeOnly'))
    $script:Opt.MainModels = $false
    Enable-CpaAutoSync 6>$null
    Assert-True 'the task remembers -ClaudeOnly' ($script:schedCalls['Action'].Contains('-ClaudeOnly'))
    $script:Opt.MainModels = $true
    $script:Opt.AutoSync = $false
    $said = (& { Enable-CpaAutoSync } 6>&1 | Out-String)
    Assert-True 'auto-sync is off after -NoAutoSync' (-not (Test-CpaAutoSyncOn))
    Assert-True '-NoAutoSync removes the runner folder' (-not (Test-Path -LiteralPath (Get-CpaSyncDir)))
    Assert-True '-NoAutoSync says what it did' ($said.Trim().Length -gt 0)
    $said = (& { Enable-CpaAutoSync } 6>&1 | Out-String)
    Assert-Equal '-NoAutoSync is silent when nothing was enabled' $said.Trim() ''
    $script:Opt.AutoSync = $true

    # Not configured for CPA: quiet, and nothing is written.
    Remove-Item -LiteralPath $syncSupport -Recurse -Force
    Remove-Item -LiteralPath $syncModelFile -Force -ErrorAction SilentlyContinue
    $rc = Invoke-CpaModelSync 6>$null
    Assert-Equal 'sync without a profile returns 0' $rc 0
    Assert-True 'sync without a profile writes nothing' (-not (Test-Path -LiteralPath $syncModelFile))
} finally {
    $env:USERPROFILE = $realProfile
    $env:LOCALAPPDATA = $realLocal
    $env:CPA_INSTALL_SOURCE_ONLY = $null
    Remove-Item -LiteralPath $fake -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures -gt 0) {
    Write-Host ("{0} test(s) failed" -f $failures) -ForegroundColor Red
    exit 1
}
Write-Host 'windows tests OK'
